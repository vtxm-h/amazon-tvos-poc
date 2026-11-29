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
            let audienceCount = try audienceEvidence()
            let scopeCount = try scopeEvidence()
            let primeCount = try primeServiceEvidence()
            try await reportedGrant()
            let failureCount = try await classificationAndHygiene()
            print("PASS \(audienceCount + scopeCount + primeCount + 1 + failureCount) Gate-1B-Offlineprüfungen")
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
        let evidence = try await probe.run(clientID: client) { prompt in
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
              evidence.audience == .notTested, evidence.scope == .notReported,
              !evidence.line.contains(client),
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

    private static func audienceEvidence() throws -> Int {
        let cases: [(String?, LWAAudienceEvidence)] = [
            (#"{"aud":"fixture-own-client","user_id":"fixture-sensitive"}"#, .confirmed),
            (#"{"aud":"fixture-other-client"}"#, .mismatch),
            (#"{"aud":"Fixture-own-client"}"#, .mismatch),
            (#"{"user_id":"fixture-sensitive"}"#, .missing),
            (#"{"aud":""}"#, .missing),
            (#"{"aud":["fixture-own-client"]}"#, .malformed),
            ("invalid JSON fixture-sensitive", .malformed),
            (nil, .notTested)
        ]
        for (index, (body, expected)) in cases.enumerated() {
            let data = body.map { Data($0.utf8) }
            guard LWAAudienceEvidence.assess(tokenInfo: data, expectedClientID: client) == expected else {
                throw Failure(code: 20 + index)
            }
        }
        return cases.count
    }

    private static func scopeEvidence() throws -> Int {
        let assess = LWAIdentityEvidence.Scope.assess
        guard try assess(LWADeviceProbe.scope, LWADeviceProbe.scope) == .confirmed else {
            throw Failure(code: 28)
        }
        guard try assess(nil, LWADeviceProbe.scope) == .notReported else { throw Failure(code: 29) }
        do {
            _ = try assess("profile:user_id postal_code", LWADeviceProbe.scope)
            throw Failure(code: 30)
        } catch LWAResult.invalidScope {
            return 3
        }
    }

    private static func primeServiceEvidence() throws -> Int {
        typealias Gate = PrimeServiceGate
        guard Gate.current.blocker == .noVerifiedOperation, Gate.current.observation == .notTested,
              Gate.current.line == "gate_1b=BLOCKED reason=no_verified_prime_video_read_operation operation=NOT_TESTED prime_service_authorization=UNKNOWN"
        else { throw Failure(code: 31) }

        let blockers: [Gate.Blocker] = [.missingAuthorizationContract, .missingClientPermission, .userAuthorizationRequired]
        let lines = blockers.map { Gate(blocker: $0, observation: .notTested).line }
        guard Set(lines).count == blockers.count,
              lines.allSatisfy({ $0.contains("operation=NOT_TESTED") }) else { throw Failure(code: 32) }

        let cases: [(Int?, Gate.AccountEvidence, Gate.ReadObservation.FixtureResult)] = [
            (200, .guestOrPublic, .guestOrPublic),
            (200, .accountBinding, .accountSpecific),
            (200, .unexpected, .unexpectedResponse),
            (401, .accountBinding, .httpFailure),
            (403, .guestOrPublic, .httpFailure),
            (nil, .accountBinding, .transportFailure)
        ]
        for (index, (status, account, expected)) in cases.enumerated() {
            let observation = Gate.ReadObservation.classifyFixture(httpStatus: status, account: account)
            let line = Gate(blocker: .missingAuthorizationContract, observation: observation).line
            guard observation == .fixture(expected), line.contains("gate_1b=BLOCKED"),
                  line.contains("operation=OFFLINE_FIXTURE fixture_result=\(expected.rawValue)"),
                  !line.contains("PASS") else { throw Failure(code: 33 + index) }
        }
        return 2 + cases.count
    }

    private static func reportedGrant() async throws {
        let replies = Replay([
            (codePath, 200, grant()), (tokenPath, 200, token(scope: "profile:user_id")),
            (profilePath, 200, #"{"user_id":"fixture-sensitive"}"#)
        ])
        let evidence = try await probe(replies, Report()).run(clientID: client) { _ in }
        let requests = await replies.requests
        guard requests.map({ $0.url?.path }) == [codePath, tokenPath, profilePath],
              requests.allSatisfy({ $0.url?.query == nil }),
              evidence.line == "lwa_identity=CONFIRMED lwa_audience=NOT_TESTED lwa_scope=CONFIRMED lwa_token_type=BEARER lwa_expiration=VALID_AT_TOKEN_CHECK"
        else { throw Failure(code: 39) }
    }

    private static func classificationAndHygiene() async throws -> Int {
        try await rejects([(codePath, 403, problem(marker))], result: .unclassifiedHTTP, count: 1, code: 40)
        try await rejects([(codePath, 403, problem("insufficient_scope"))], result: .insufficientScope, count: 1, code: 41)
        try await rejects([
            (codePath, 200, grant()), (tokenPath, 200, token()), (profilePath, 200, #"{"guest":true}"#)
        ], result: .malformedResponse, count: 3, code: 42)

        let report = Report()
        let failed = LWADeviceProbe(send: { _ in
            throw NSError(domain: marker, code: -1, userInfo: [NSLocalizedDescriptionKey: marker])
        }, report: { report.add($0) })
        do {
            try await failed.run(clientID: client) { _ in throw Failure(code: 43) }
            throw Failure(code: 43)
        } catch LWAResult.transportFailed {
            guard report.lines == ["service=api.amazon.com operation=device_authorization http=none result=transport_failed"]
            else { throw Failure(code: 43) }
        }

        let cancelledReport = Report()
        let cancelled = LWADeviceProbe(send: { _ in throw CancellationError() },
                                       report: { cancelledReport.add($0) })
        do {
            try await cancelled.run(clientID: client) { _ in throw Failure(code: 44) }
            throw Failure(code: 44)
        } catch is CancellationError {
            guard cancelledReport.lines.isEmpty else { throw Failure(code: 44) }
        }
        return 5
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
