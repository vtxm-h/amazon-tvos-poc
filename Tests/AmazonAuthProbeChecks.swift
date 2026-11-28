import Foundation

@main
struct AmazonAuthProbeChecks {
    private static let client = "fixture-own-client"
    private static let marker = "fixture-sensitive"
    private static let codePath = "/auth/o2/create/codepair"
    private static let tokenPath = "/auth/o2/token"
    private static let profilePath = "/user/profile"

    static func main() async {
        do {
            try await confirmedProfile()
            try await cancellationsAndFailures()
            try pollingWindow()
            try await expiredAccessToken()
            try await publicChecks()
            print("PASS 11 LWA-Probeprüfungen mit isolierten Testdaten")
        } catch {
            print("FAIL LWA-Probeprüfung \((error as? Failure)?.code ?? 0)")
            exit(1)
        }
    }

    private static func confirmedProfile() async throws {
        let replies = Replay([
            (codePath, 200, grant()), (tokenPath, 400, problem("authorization_pending")),
            (tokenPath, 200, token()), (profilePath, 200, #"{"user_id":"fixture-sensitive"}"#)
        ])
        let report = Report()
        let probe = probe(replies, report)
        try await probe.run(clientID: client) { prompt in
            guard prompt.userCode == "A1-B2", prompt.verificationURI.host == "www.amazon.de" else {
                throw Failure(code: 1)
            }
        }
        let requests = await replies.requests
        let form = requests.first?.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        guard requests.count == 4, form.contains("client_id=\(client)"),
              form.contains("scope=profile%3Auser_id"),
              requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer \(marker)",
              requests.allSatisfy({ $0.url?.host == "api.amazon.com" && $0.url?.query == nil }),
              report.codes == [.codeIssued, .authorizationPending, .tokenIssued, .accountSpecific],
              !report.lines.contains(where: { $0.contains(marker) || $0.contains("A1-B2") })
        else { throw Failure(code: 2) }
    }

    private static func cancellationsAndFailures() async throws {
        try await rejects([], clientID: "", result: .missingClient, count: 0, code: 3)
        try await rejects([(codePath, 401, problem("unauthorized_client"))],
                          result: .unauthorizedClient, count: 1, code: 4)
        try await rejects([(codePath, 200, grant(host: "www.amazon.de.evil.invalid"))],
                          result: .malformedResponse, count: 1, code: 5)
        try await rejects([(codePath, 200, grant(expiresIn: 1))],
                          result: .grantExpired, count: 1, code: 6)
        try await rejects([(codePath, 200, grant()), (tokenPath, 400, problem("access_denied"))],
                          result: .accessDenied, count: 2, code: 7)

        let replay = Replay([(codePath, 200, grant())])
        do {
            try await probe(replay, Report()).run(clientID: client) { _ in throw CancellationError() }
            throw Failure(code: 8)
        } catch is CancellationError {
            guard await replay.requests.count == 1 else { throw Failure(code: 8) }
        }
    }

    private static func pollingWindow() throws {
        var window = LWAPollWindow(expiresIn: 30, interval: 5)
        guard try window.nextDelay(elapsed: .seconds(0)) == .seconds(5) else { throw Failure(code: 9) }
        window.slowDown()
        guard try window.nextDelay(elapsed: .seconds(5)) == .seconds(10),
              (try? window.nextDelay(elapsed: .seconds(20))) == nil else { throw Failure(code: 9) }
    }

    private static func expiredAccessToken() async throws {
        try await rejects([(codePath, 200, grant()), (tokenPath, 200, token(expiresIn: 0))],
                          result: .accessTokenExpired, count: 2, code: 10)
        try await rejects([(codePath, 200, grant()), (tokenPath, 200, token(scope: "profile postal_code"))],
                          result: .invalidScope, count: 2, code: 11)
    }

    private static func publicChecks() async throws {
        let replies = Replay([(codePath, 400, problem(marker)), (profilePath, 400, problem("invalid_request"))])
        let report = Report()
        try await probe(replies, report).publicChecks()
        let requests = await replies.requests
        let form = requests.first?.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        guard requests.count == 2, !form.contains("client_id"),
              requests.last?.value(forHTTPHeaderField: "Authorization") == nil,
              report.codes == [.unclassifiedHTTP, .invalidRequest],
              !report.lines.contains(where: { $0.contains(marker) })
        else { throw Failure(code: 12) }
    }

    private static func rejects(
        _ fixtures: [(String, Int, String)], clientID: String = client, result: LWAResult, count: Int, code: Int
    ) async throws {
        let replay = Replay(fixtures)
        let report = Report()
        do {
            try await probe(replay, report).run(clientID: clientID) { _ in }
            throw Failure(code: code)
        } catch let error as LWAResult where error == result {
            guard await replay.requests.count == count, !report.lines.contains(where: { $0.contains(marker) })
            else { throw Failure(code: code) }
        }
    }

    private static func probe(_ replay: Replay, _ report: Report) -> LWADeviceProbe {
        LWADeviceProbe(send: { try await replay.send($0) }, report: { report.add($0) })
    }

    private static func grant(host: String = "www.amazon.de", expiresIn: Int = 20) -> String {
        #"{"device_code":"fixture-sensitive","user_code":"A1-B2","verification_uri":"https://\#(host)/code","expires_in":\#(expiresIn),"interval":1}"#
    }

    private static func token(expiresIn: Int = 20, scope: String? = nil) -> String {
        let scopeField = scope.map { #","scope":"\#($0)""# } ?? ""
        return #"{"access_token":"fixture-sensitive","refresh_token":"fixture-sensitive","token_type":"bearer","expires_in":\#(expiresIn)\#(scopeField)}"#
    }

    private static func problem(_ code: String) -> String {
        #"{"error":"\#(code)","error_description":"fixture-sensitive"}"#
    }

    private actor Replay {
        var fixtures: [(String, Int, String)]
        private(set) var requests: [URLRequest] = []

        init(_ fixtures: [(String, Int, String)]) { self.fixtures = fixtures }

        func send(_ request: URLRequest) throws -> (Data, Int) {
            requests.append(request)
            guard let next = fixtures.first, request.url?.path == next.0 else { throw Failure(code: 13) }
            fixtures.removeFirst()
            return (Data(next.2.utf8), next.1)
        }
    }

    private final class Report: @unchecked Sendable {
        private let lock = NSLock()
        private var events: [LWADiagnostic] = []

        func add(_ event: LWADiagnostic) { lock.withLock { events.append(event) } }
        var codes: [LWAResult] { lock.withLock { events.map(\.result) } }
        var lines: [String] { lock.withLock { events.map(\.line) } }
    }

    private struct Failure: Error { let code: Int }
}
