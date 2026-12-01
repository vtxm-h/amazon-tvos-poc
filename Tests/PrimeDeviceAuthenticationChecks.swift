import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum PrimeDeviceAuthenticationChecks {
    static func run() async throws {
        try identityAndHTML()
        try await fullMFARegistrationAndRenewal()
        try await rejectedPasswordIsNotRepeated()
        try await credentialsStayOnTheirLoginOrigin()
        try await cancelledMFAStopsBeforeRegistration()
        try await failedRefreshAndInvalidBearer()
        print("PASS 6 native Prime-Geräteauth-Prüfungen mit isolierten Antworten")
    }

    private struct Failure: Error { let code: Int }
    private static let signIn = """
    <form method='post' action='/ap/signin?a=1&amp;b=2' name='signIn'>
    <input value='csrf&amp;x&#x3d;y&#61;&#43;' name='csrf' type='hidden'>
    <input name='email'><input type=password name=password></form>
    """
    private static let mfa = """
    <section class='aok-hidden'><div id='auth-error-message-box'>Unused error</div></section>
    <form id='auth-mfa-form' action='/ap/signin' method=post>
    <input name=csrf value=mfa-csrf type=hidden><input name=otpCode type=tel>
    <input name=rememberDevice type=checkbox value=true></form>
    """
    private static let bearer = """
    {"response":{"success":{"tokens":{"bearer":{
      "access_token":"fixture-access","refresh_token":"fixture-refresh","expires_in":"3600"
    }}}}}
    """

    private static func identityAndHTML() throws {
        let identity = PrimeDeviceIdentity(deviceID: String(repeating: "a", count: 32),
            verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        guard identity.challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM" else { throw Failure(code: 1) }
        let html = """
        <noscript><div id='auth-error-message-box'>This site requires JavaScript.</div></noscript>
        <div class='a-alert-error'>Enter your name. Passwords must be at least 6 characters.</div>
        <script>const text = '<form name="phantom"><input name="password"></form>';</script>
        <!-- <input name='authorization_code' value='not-a-real-code' type=hidden> -->
        \(signIn)
        """
        let page = PrimeDeviceHTMLPage(data: Data(html.utf8))
        guard !page.hasServerError, !page.hasCaptcha, page.authorizationCodes.isEmpty,
              page.forms.count == 1, page.forms[0].attributes["action"] == "/ap/signin?a=1&b=2",
              page.forms[0].values["csrf"] == "csrf&x=y=+", page.forms[0].hasInput("password")
        else { throw Failure(code: 2) }
        let hidden = PrimeDeviceHTMLPage(data: Data("<input value='a&gt;b' name=authorization_code type=hidden>".utf8))
        guard hidden.authorizationCodes == ["a>b"] else { throw Failure(code: 3) }
    }

    private static func fullMFARegistrationAndRenewal() async throws {
        let first = """
        <div id='auth-error-message-box'>Initial client-side validation template</div>
        <form method=post action='/ap/register'><input name=email><input name=password>
        <input name=customerName></form>
        \(signIn)
        """
        let wire = Wire([
            Reply(200, first),
            Reply(302, "", ["Location": "/ap/mfa", "Set-Cookie": "session-id=fixture-cookie; Domain=.amazon.com; Path=/; Secure"]),
            Reply(200, mfa),
            Reply(302, "", ["Location": "https://www.amazon.com/ap/maplanding?openid.oa2.authorization_code=fixture-code%2B1"]),
            Reply(200, bearer),
            Reply(200, #"{"territoryConfig":{"avMarketplace":"A1PA6795UKMFR9"}}"#),
            Reply(200, #"{"access_token":"renewed-access","refresh_token":"rotated-refresh","expires_in":3600}"#)
        ])
        let auth = PrimeDeviceAuthentication(transport: PrimeDeviceHTTPTransport { request in try await wire.send(request) })
        let session = try await auth.signIn(email: "ben@example.test", password: " password-secret ") { _ in " 123456 \n" }
        let loginRequests = await wire.requests
        guard loginRequests.count == 5, session.marketplace == nil, session.signinDomain == "amazon.com",
              session.accessToken == "fixture-access", session.expiresAt > Date() else { throw Failure(code: 4) }
        let query = URLComponents(url: loginRequests[0].url!, resolvingAgainstBaseURL: false)!.queryItems!
        let firstQuery = Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value ?? "") })
        let credentials = decodeForm(loginRequests[1].httpBody)
        let otp = decodeForm(loginRequests[3].httpBody)
        let body = try JSONSerialization.jsonObject(with: loginRequests[4].httpBody!) as! [String: Any]
        let authData = body["auth_data"] as! [String: String]
        let registration = body["registration_data"] as! [String: String]
        let registeredIdentity = PrimeDeviceIdentity(deviceID: session.deviceID, verifier: authData["code_verifier"]!)
        guard credentials["password"] == " password-secret ", credentials["csrf"] == "csrf&x=y=+",
              loginRequests[1].url!.path == "/ap/signin", otp["otpCode"] == "123456", otp["csrf"] == "mfa-csrf",
              authData["authorization_code"] == "fixture-code+1",
              firstQuery["openid.oa2.client_id"] == "device:" + registeredIdentity.clientID,
              firstQuery["openid.oa2.code_challenge"] == registeredIdentity.challenge,
              authData["client_id"] == registeredIdentity.clientID,
              registration["device_serial"] == session.deviceID, registration["device_type"] == "A43PXU4ZN2AL1",
              loginRequests[0].value(forHTTPHeaderField: "Cookie")?.contains("map-md=") == true,
              loginRequests[3].value(forHTTPHeaderField: "Cookie")?.contains("session-id=fixture-cookie") == true
        else { throw Failure(code: 5) }
        let resolved = try await auth.startup(session)
        let renewed = try await auth.refresh(resolved)
        let requests = await wire.requests
        let fields = decodeForm(requests[6].httpBody)
        guard resolved.marketplace == "A1PA6795UKMFR9", resolved.signinDomain == "amazon.de",
              renewed.deviceID == session.deviceID, renewed.refreshToken == "rotated-refresh",
              requests[5].value(forHTTPHeaderField: "Authorization") == "Bearer fixture-access",
              requests[6].url?.host == "api.amazon.de", fields["source_token"] == "fixture-refresh",
              fields["device_serial"] == session.deviceID,
              requests[6].value(forHTTPHeaderField: "X-Requested-With") == nil,
              requests[6].value(forHTTPHeaderField: "x-gasc-enabled") == nil
        else { throw Failure(code: 6) }
    }

    private static func rejectedPasswordIsNotRepeated() async throws {
        let wire = Wire([Reply(200, signIn), Reply(200, "<div id='auth-error-message-box'>Rejected</div>" + signIn)])
        let auth = PrimeDeviceAuthentication(transport: PrimeDeviceHTTPTransport { try await wire.send($0) })
        do {
            _ = try await auth.signIn(email: "email", password: "password") { _ in throw Failure(code: 7) }
            throw Failure(code: 8)
        } catch PrimeDeviceError.loginRejected {}
        let requests = await wire.requests
        guard requests.count == 2, requests.filter({ $0.httpMethod == "POST" }).count == 1 else { throw Failure(code: 9) }
    }

    private static func credentialsStayOnTheirLoginOrigin() async throws {
        let hostile = signIn.replacingOccurrences(of: "/ap/signin?a=1&amp;b=2", with: "https://amazon.com.evil.test/ap/signin")
        for responses in [[Reply(200, hostile)],
                          [Reply(200, signIn), Reply(307, "", ["Location": "https://www.amazon.de/ap/signin"])]] {
            let wire = Wire(responses)
            let auth = PrimeDeviceAuthentication(transport: PrimeDeviceHTTPTransport { try await wire.send($0) })
            do {
                _ = try await auth.signIn(email: "email", password: "password") { _ in throw Failure(code: 10) }
                throw Failure(code: 11)
            } catch PrimeDeviceError.unexpectedDestination {}
            let requests = await wire.requests
            guard requests.count == responses.count else { throw Failure(code: 12) }
        }
    }

    private static func cancelledMFAStopsBeforeRegistration() async throws {
        let wire = Wire([Reply(200, signIn), Reply(200, mfa)])
        let auth = PrimeDeviceAuthentication(transport: PrimeDeviceHTTPTransport { try await wire.send($0) })
        do {
            _ = try await auth.signIn(email: "email", password: "password") { _ in throw CancellationError() }
            throw Failure(code: 13)
        } catch is CancellationError {}
        let requests = await wire.requests
        guard requests.count == 2, !requests.contains(where: { $0.url?.path == "/auth/register" }) else { throw Failure(code: 14) }
    }

    private static func failedRefreshAndInvalidBearer() async throws {
        let session = PrimeDeviceSession(accessToken: "old-access", refreshToken: "old-refresh",
            deviceID: String(repeating: "b", count: 32), expiresAt: Date(timeIntervalSinceNow: -100), signinDomain: "amazon.de")
        let failed = Wire([Reply(400, #"{"error":"invalid_grant"}"#)])
        let auth = PrimeDeviceAuthentication(transport: PrimeDeviceHTTPTransport { try await failed.send($0) })
        do { _ = try await auth.refresh(session); throw Failure(code: 15) }
        catch PrimeDeviceError.sessionExpired {}
        let malformed = Wire([Reply(400, #"{"response":{"error":{"code":"InvalidValue"}}}"#)])
        let recoverable = PrimeDeviceAuthentication(transport: PrimeDeviceHTTPTransport { try await malformed.send($0) })
        do { _ = try await recoverable.refresh(session); throw Failure(code: 19) }
        catch PrimeDeviceError.invalidResponse {}
        let badBearer = bearer.replacingOccurrences(of: "\"expires_in\":\"3600\"", with: "\"expires_in\":true")
        let wire = Wire([Reply(200, "<input type=hidden name=authorization_code value=fixture-code>"), Reply(200, badBearer)])
        let invalid = PrimeDeviceAuthentication(transport: PrimeDeviceHTTPTransport { try await wire.send($0) })
        do {
            _ = try await invalid.signIn(email: "email", password: "password") { _ in throw Failure(code: 16) }
            throw Failure(code: 17)
        } catch PrimeDeviceError.invalidResponse {}
    }

    private static func decodeForm(_ data: Data?) -> [String: String] {
        var components = URLComponents()
        components.percentEncodedQuery = data.flatMap { String(data: $0, encoding: .utf8) }
        return Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }

    private struct Reply: Sendable {
        let status: Int
        let text: String
        let headers: [String: String]
        init(_ status: Int, _ text: String, _ headers: [String: String] = [:]) {
            self.status = status; self.text = text; self.headers = headers
        }
    }

    private actor Wire {
        var replies: [Reply]
        private(set) var requests: [URLRequest] = []
        init(_ replies: [Reply]) { self.replies = replies }
        func send(_ request: URLRequest) throws -> PrimeDeviceHTTPResponse {
            requests.append(request)
            guard !replies.isEmpty, let url = request.url else { throw Failure(code: 18) }
            let reply = replies.removeFirst()
            return PrimeDeviceHTTPResponse(data: Data(reply.text.utf8), status: reply.status, headers: reply.headers, url: url)
        }
    }
}
