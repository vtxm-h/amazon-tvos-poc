import Foundation

enum LWAAudienceEvidence: String {
    case notTested = "NOT_TESTED"
    case confirmed = "CONFIRMED"
    case mismatch = "MISMATCH"
    case missing = "MISSING"
    case malformed = "MALFORMED"

    /// Classifies the documented LWA tokeninfo response. The CLI does not fetch
    /// it because the documented transport puts the bearer in the request URL.
    static func assess(tokenInfo: Data?, expectedClientID: String) -> Self {
        struct TokenInfo: Decodable { let aud: String? }
        guard let tokenInfo else { return .notTested }
        guard let reply = try? JSONDecoder().decode(TokenInfo.self, from: tokenInfo) else { return .malformed }
        guard let audience = reply.aud, !audience.isEmpty else { return .missing }
        return audience.utf8.elementsEqual(expectedClientID.utf8) ? .confirmed : .mismatch
    }
}

struct LWAIdentityEvidence {
    enum Scope: String {
        case confirmed = "CONFIRMED"
        case notReported = "NOT_REPORTED"

        static func assess(_ reportedScope: String?, expected: String) throws -> Self {
            guard let reportedScope else { return .notReported }
            guard reportedScope == expected else { throw LWAResult.invalidScope }
            return .confirmed
        }
    }

    let audience: LWAAudienceEvidence
    let scope: Scope

    var line: String {
        "lwa_identity=CONFIRMED lwa_audience=\(audience.rawValue) lwa_scope=\(scope.rawValue) " +
        "lwa_token_type=BEARER lwa_expiration=VALID_AT_TOKEN_CHECK"
    }
}

struct PrimeServiceGate {
    enum Blocker: String {
        case noVerifiedOperation = "no_verified_prime_video_read_operation"
        case missingAuthorizationContract = "missing_authorization_contract"
        case missingClientPermission = "missing_required_client_permission"
        case userAuthorizationRequired = "user_authorization_required"
    }

    enum AccountEvidence {
        case guestOrPublic
        case accountBinding
        case unexpected
    }

    enum ReadObservation: Equatable {
        enum FixtureResult: String {
            case guestOrPublic = "GUEST_OR_PUBLIC"
            case accountSpecific = "ACCOUNT_SPECIFIC"
            case httpFailure = "HTTP_FAILURE"
            case transportFailure = "TRANSPORT_FAILURE"
            case unexpectedResponse = "UNEXPECTED_RESPONSE"
        }

        case notTested
        case fixture(FixtureResult)

        // No Prime schema or live evidence path has been established. A fixture
        // can exercise classifications without representing a live service PASS.
        static func classifyFixture(httpStatus: Int?, account: AccountEvidence) -> Self {
            guard let httpStatus else { return .fixture(.transportFailure) }
            guard (200..<300).contains(httpStatus) else { return .fixture(.httpFailure) }
            switch account {
            case .guestOrPublic: return .fixture(.guestOrPublic)
            case .accountBinding: return .fixture(.accountSpecific)
            case .unexpected: return .fixture(.unexpectedResponse)
            }
        }

        var diagnostic: String {
            switch self {
            case .notTested: return "operation=NOT_TESTED"
            case let .fixture(result): return "operation=OFFLINE_FIXTURE fixture_result=\(result.rawValue)"
            }
        }
    }

    let blocker: Blocker
    let observation: ReadObservation

    static let current = Self(blocker: .noVerifiedOperation, observation: .notTested)

    var line: String {
        "gate_1b=BLOCKED reason=\(blocker.rawValue) \(observation.diagnostic) prime_service_authorization=UNKNOWN"
    }
}
