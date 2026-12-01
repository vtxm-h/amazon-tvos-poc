import Foundation

enum LWAOperation: String, Sendable {
    case deviceAuthorization = "device_authorization"
    case deviceToken = "device_token"
    case profile

    var url: URL {
        let path: String
        switch self {
        case .deviceAuthorization: path = "/auth/o2/create/codepair"
        case .deviceToken: path = "/auth/o2/token"
        case .profile: path = "/user/profile"
        }
        return URL(string: "https://api.amazon.com" + path)!
    }
}

enum LWAResult: String, Codable, Error, Sendable {
    case codeIssued = "code_issued"
    case tokenIssued = "token_issued"
    case accountSpecific = "account_specific"
    case authorizationPending = "authorization_pending"
    case slowDown = "slow_down"
    case accessDenied = "access_denied"
    case expiredToken = "expired_token"
    case invalidRequest = "invalid_request"
    case invalidClient = "invalid_client"
    case unauthorizedClient = "unauthorized_client"
    case invalidScope = "invalid_scope"
    case invalidGrant = "invalid_grant"
    case invalidToken = "invalid_token"
    case insufficientScope = "insufficient_scope"
    case unsupportedGrantType = "unsupported_grant_type"
    case unsupportedResponseType = "unsupported_response_type"
    case serverError = "server_error"
    case unclassifiedHTTP = "unclassified_http"
    case malformedResponse = "malformed_response"
    case transportFailed = "transport_failed"
    case grantExpired = "grant_expired"
    case accessTokenExpired = "access_token_expired"
    case displayUnavailable = "display_unavailable"
    case missingClient = "missing_device_client_id"
    case cancelled

    static func serverError(in data: Data) -> Self? {
        struct ErrorBody: Decodable { let error: String }
        guard let code = try? JSONDecoder().decode(ErrorBody.self, from: data).error,
              let result = Self(rawValue: code)
        else { return nil }
        switch result {
        case .authorizationPending, .slowDown, .accessDenied, .expiredToken,
             .invalidRequest, .invalidClient, .unauthorizedClient, .invalidScope,
             .invalidGrant, .invalidToken, .insufficientScope, .unsupportedGrantType,
             .unsupportedResponseType, .serverError:
            return result
        default:
            return nil
        }
    }
}

struct LWADiagnostic: Sendable {
    let operation: LWAOperation
    let status: Int?
    let result: LWAResult

    var line: String {
        "service=api.amazon.com operation=\(operation.rawValue) http=\(status.map(String.init) ?? "none") result=\(result.rawValue)"
    }
}

struct LWAConsentPrompt: Equatable, Sendable {
    let verificationURI: URL
    let userCode: String
}

struct LWAPollWindow {
    let expiresAfter: Duration
    private(set) var interval: Duration

    init(expiresIn: Int, interval: Int) {
        expiresAfter = .seconds(expiresIn)
        self.interval = .seconds(interval)
    }

    mutating func slowDown() { interval += .seconds(5) }

    func nextDelay(elapsed: Duration) throws -> Duration {
        guard expiresAfter - elapsed > interval else { throw LWAResult.grantExpired }
        return interval
    }
}

struct LWAAccountSession: Sendable {
    let customerID: String
    let refreshToken: String?
    let expiresAt: Date
    let reportedScope: String?
}

struct LoginWithAmazon: Sendable {
    typealias Send = @Sendable (URLRequest) async throws -> (Data, Int)
    let send: Send
    let report: @Sendable (LWADiagnostic) -> Void
    static let scope = "profile:user_id"

    static func validClientID(_ value: String) -> Bool {
        (1...512).contains(value.utf8.count) && value.utf8.allSatisfy { (33...126).contains($0) }
    }

    static func live() -> Self {
        let session = LWAHTTPSession.create()
        return Self(send: { request in
            let (body, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw LWAResult.transportFailed }
            return (body, http.statusCode)
        }, report: { _ in })
    }

    func signIn(
        clientID: String, continuePolling: () async throws -> Void = {},
        present: (LWAConsentPrompt) async throws -> Void
    ) async throws -> LWAAccountSession {
        guard Self.validClientID(clientID) else { throw LWAResult.missingClient }
        let clock = ContinuousClock()
        let authorizationStarted = clock.now
        let codeResponse = try await request(.deviceAuthorization, form: [
            ("response_type", "device_code"), ("client_id", clientID), ("scope", Self.scope)
        ])
        try codeResponse.requireSuccess(report: report)
        guard let grant = try? JSONDecoder().decode(Grant.self, from: codeResponse.body),
              let prompt = grant.safePrompt, (1...86_400).contains(grant.expiresIn),
              (1...86_400).contains(grant.interval ?? 5)
        else { throw codeResponse.malformed(report: report) }
        codeResponse.emit(.codeIssued, report: report)
        try Task.checkCancellation()
        try await present(prompt)

        var window = LWAPollWindow(expiresIn: grant.expiresIn, interval: grant.interval ?? 5)
        while true {
            try await Task.sleep(for: window.nextDelay(elapsed: authorizationStarted.duration(to: clock.now)))
            guard authorizationStarted.duration(to: clock.now) < window.expiresAfter else {
                throw LWAResult.grantExpired
            }
            try await continuePolling()
            let tokenStarted = Date.now
            let response = try await request(.deviceToken, form: [
                ("grant_type", "device_code"), ("device_code", grant.deviceCode), ("user_code", grant.userCode)
            ])
            switch response.classifiedError {
            case .authorizationPending:
                response.emit(.authorizationPending, report: report)
                continue
            case .slowDown:
                response.emit(.slowDown, report: report)
                window.slowDown()
                continue
            default:
                try response.requireSuccess(report: report)
            }
            guard authorizationStarted.duration(to: clock.now) < window.expiresAfter else {
                throw LWAResult.grantExpired
            }
            return try await account(from: response, started: tokenStarted)
        }
    }

    func refresh(clientID: String, refreshToken: String) async throws -> LWAAccountSession {
        guard Self.validClientID(clientID) else { throw LWAResult.missingClient }
        guard Self.validToken(refreshToken, maximum: 8_192) else { throw LWAResult.malformedResponse }
        let started = Date.now
        let reply = try await request(.deviceToken, form: [
            ("grant_type", "refresh_token"), ("client_id", clientID), ("refresh_token", refreshToken)
        ])
        try reply.requireSuccess(report: report)
        return try await account(from: reply, started: started, previousRefresh: refreshToken)
    }

    private func account(
        from reply: Reply, started: Date, previousRefresh: String? = nil
    ) async throws -> LWAAccountSession {
        guard let token = try? JSONDecoder().decode(Token.self, from: reply.body),
              token.tokenType.lowercased() == "bearer", Self.validToken(token.accessToken, maximum: 2_048),
              token.refreshToken.map({ Self.validToken($0, maximum: 8_192) }) ?? true
        else { throw reply.malformed(report: report) }
        guard token.scope == nil || token.scope == Self.scope else {
            reply.emit(.invalidScope, report: report)
            throw LWAResult.invalidScope
        }
        guard (1...604_800).contains(token.expiresIn) else {
            reply.emit(.accessTokenExpired, report: report)
            throw LWAResult.accessTokenExpired
        }
        let expiry = started.addingTimeInterval(TimeInterval(token.expiresIn))
        guard expiry > .now else {
            reply.emit(.accessTokenExpired, report: report)
            throw LWAResult.accessTokenExpired
        }
        reply.emit(.tokenIssued, report: report)
        let identity = try await checkProfile(bearer: token.accessToken)
        guard expiry > .now else { throw LWAResult.accessTokenExpired }
        return LWAAccountSession(
            customerID: identity, refreshToken: token.refreshToken ?? previousRefresh,
            expiresAt: expiry, reportedScope: token.scope
        )
    }

    private static func validToken(_ token: String, maximum: Int) -> Bool {
        (1...maximum).contains(token.utf8.count) && token.utf8.allSatisfy { (33...126).contains($0) }
    }

    func publicChecks() async throws {
        // Deliberately omit the client ID and the bearer, using documented LWA endpoints only.
        let response = try await request(.deviceAuthorization, form: [
            ("response_type", "device_code"), ("scope", Self.scope)
        ])
        response.emit(response.classifiedError ?? .unclassifiedHTTP, report: report)
        let profile = try await request(.profile)
        profile.emit(profile.classifiedError ?? .unclassifiedHTTP, report: report)
    }

    private func checkProfile(bearer: String) async throws -> String {
        let response = try await request(.profile, bearer: bearer)
        try response.requireSuccess(report: report)
        guard let profile = try? JSONDecoder().decode(Profile.self, from: response.body),
              !profile.userID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw response.malformed(report: report) }
        response.emit(.accountSpecific, report: report)
        return profile.userID
    }

    private func request(
        _ operation: LWAOperation, form: [(String, String)]? = nil, bearer: String? = nil
    ) async throws -> Reply {
        try Task.checkCancellation()
        var request = URLRequest(url: operation.url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let form {
            let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            let encoded = form.map { name, value in
                name + "=" + (value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? "")
            }.joined(separator: "&")
            request.httpBody = Data(encoded.utf8)
        }
        if let bearer { request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization") }
        do {
            let (body, status) = try await send(request)
            try Task.checkCancellation()
            return Reply(operation: operation, body: body, status: status)
        } catch {
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            report(LWADiagnostic(operation: operation, status: nil, result: .transportFailed))
            throw LWAResult.transportFailed
        }
    }

    private struct Reply {
        let operation: LWAOperation
        let body: Data
        let status: Int

        var classifiedError: LWAResult? { LWAResult.serverError(in: body) }

        func requireSuccess(report: (LWADiagnostic) -> Void) throws {
            if let error = classifiedError {
                emit(error, report: report)
                throw error
            }
            guard (200..<300).contains(status) else {
                emit(.unclassifiedHTTP, report: report)
                throw LWAResult.unclassifiedHTTP
            }
        }

        func malformed(report: (LWADiagnostic) -> Void) -> LWAResult {
            emit(.malformedResponse, report: report)
            return .malformedResponse
        }

        func emit(_ result: LWAResult, report: (LWADiagnostic) -> Void) {
            report(LWADiagnostic(operation: operation, status: status, result: result))
        }
    }

    private struct Grant: Decodable {
        let userCode: String
        let deviceCode: String
        let verificationURI: String
        let expiresIn: Int
        let interval: Int?

        enum CodingKeys: String, CodingKey {
            case userCode = "user_code", deviceCode = "device_code", verificationURI = "verification_uri"
            case expiresIn = "expires_in", interval
        }

        var safePrompt: LWAConsentPrompt? {
            guard !deviceCode.isEmpty, !userCode.isEmpty, userCode.utf8.count <= 32,
                  userCode.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                                             (97...122).contains($0) || $0 == 45 }),
                  let parts = URLComponents(string: verificationURI), parts.scheme == "https",
                  let host = parts.host, ["amazon.com", "www.amazon.com", "amazon.de", "www.amazon.de"].contains(host),
                  parts.user == nil, parts.password == nil, parts.port == nil,
                  parts.query == nil, parts.fragment == nil, let url = parts.url else { return nil }
            return LWAConsentPrompt(verificationURI: url, userCode: userCode)
        }
    }

    private struct Token: Decodable {
        let accessToken: String
        let tokenType: String
        let refreshToken: String?
        let expiresIn: Int
        let scope: String?
        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token", tokenType = "token_type", refreshToken = "refresh_token"
            case expiresIn = "expires_in", scope
        }
    }

    private struct Profile: Decodable {
        let userID: String
        enum CodingKeys: String, CodingKey { case userID = "user_id" }
    }
}

final class LWAHTTPSession: NSObject, URLSessionTaskDelegate, Sendable {
    static func create() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 18
        return URLSession(configuration: config, delegate: LWAHTTPSession(), delegateQueue: nil)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
