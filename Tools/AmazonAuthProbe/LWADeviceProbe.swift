import Foundation

struct LWADeviceProbe {
    typealias Send = LoginWithAmazon.Send
    let send: Send
    let report: @Sendable (LWADiagnostic) -> Void
    static let scope = LoginWithAmazon.scope

    @discardableResult
    func run(clientID: String, present: (LWAConsentPrompt) throws -> Void) async throws -> LWAIdentityEvidence {
        let account = try await LoginWithAmazon(send: send, report: report).signIn(clientID: clientID) {
            try present($0)
        }
        return LWAIdentityEvidence(
            audience: .assess(tokenInfo: nil, expectedClientID: clientID),
            scope: try .assess(account.reportedScope, expected: Self.scope)
        )
    }

    func publicChecks() async throws {
        try await LoginWithAmazon(send: send, report: report).publicChecks()
    }
}
