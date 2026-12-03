import Foundation

enum AmazonTitleIdentifier: Equatable, Sendable {
    case gti(String)
    case asin(String)
}

struct AmazonPlaybackSelection: Equatable, Sendable {
    let title: AmazonTitleIdentifier
    let marketplaceID: String
    let profileID: String?

    var isComplete: Bool {
        let id: String
        switch title {
        case .gti(let value), .asin(let value): id = value
        }
        return !id.isEmpty && !marketplaceID.isEmpty && profileID != ""
    }
}

// The authorized source binds these values to its own account and client session.
// The resource response alone does not establish purchase entitlement or provenance.
struct AmazonIssuedVOD: Sendable {
    enum Entitlement: Sendable {
        case purchased, includedWithPrime, rented, other, unknown
    }

    let selection: AmazonPlaybackSelection
    let entitlement: Entitlement
    let isFeature: Bool
    let expiresAt: Date?
    let resources: Data
    let contentIdentifier: @Sendable (String) throws -> Data
    let licenseTransport: any LicenseTransport
}

enum AmazonContextError: Int, CustomNSError {
    case authorizationRequired = 1
    case purchaseNotConfirmed
    case sourceRejected
    case selectionMismatch
    case expired
    case invalidResponse
    case resourceRejected
    case missingFairPlayVOD
    case ambiguousURLSet
    case invalidHLSURL
    case invalidCertificate
    case missingKeyIdentifiers
    case featureNotConfirmed

    static let errorDomain = "org.playbacklab.amazon.context"
    var errorCode: Int { rawValue }

    var stage: PlaybackStage {
        switch self {
        case .authorizationRequired: return .amazonAccount
        case .purchaseNotConfirmed: return .amazonPurchase
        case .invalidHLSURL: return .manifest
        case .invalidCertificate: return .certificate
        case .missingKeyIdentifiers: return .keyIdentifier
        default: return .context
        }
    }
}

struct AmazonPlaybackContextProvider: PlaybackContextProvider {
    let selection: AmazonPlaybackSelection
    private let allowsPrimeOffers: Bool
    let acquire: @Sendable (AmazonPlaybackSelection) async throws -> AmazonIssuedVOD

    init(selection: AmazonPlaybackSelection, allowsPrimeOffers: Bool = false,
         acquire: @escaping @Sendable (AmazonPlaybackSelection) async throws -> AmazonIssuedVOD) {
        self.selection = selection
        self.allowsPrimeOffers = allowsPrimeOffers
        self.acquire = acquire
    }

    func playbackContext() async throws -> PlaybackContext {
        do {
            guard selection.isComplete else { throw AmazonContextError.selectionMismatch }
            let issued = try await acquire(selection)
            try Task.checkCancellation()
            guard issued.selection == selection else { throw AmazonContextError.selectionMismatch }
            let eligibleOffer = allowsPrimeOffers && (issued.entitlement == .includedWithPrime || issued.entitlement == .rented)
            guard issued.entitlement == .purchased || eligibleOffer else { throw AmazonContextError.purchaseNotConfirmed }
            guard issued.isFeature else { throw AmazonContextError.featureNotConfirmed }
            if let expiry = issued.expiresAt, expiry <= Date.now { throw AmazonContextError.expired }
            let media = try AmazonVODResources.parse(issued.resources, for: selection.title)
            let identifiers = try Dictionary(uniqueKeysWithValues: media.keyIdentifiers.map { uri in
                let identifier = try issued.contentIdentifier(uri)
                guard !identifier.isEmpty else { throw AmazonContextError.missingKeyIdentifiers }
                return (uri, identifier)
            })
            let fairPlay = FairPlayConfiguration(
                certificate: media.certificate,
                contentIdentifier: { uri in
                    guard let identifier = identifiers[uri] else { throw PlaybackInputError.invalidKeyIdentifier }
                    return identifier
                },
                licenseTransport: CheckedLicenseTransport(
                    underlying: issued.licenseTransport, allowedIdentifiers: Set(identifiers.values)
                )
            )
            // Let AVFoundation make the first request for a potentially single-use URL.
            return PlaybackContext(manifestURL: media.url, fairPlay: fairPlay, validateForPlayback: {
                if let expiry = issued.expiresAt, expiry <= Date.now {
                    throw AmazonContextError.expired
                }
            })
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let failure = (error as? AmazonContextError) ?? .sourceRejected
            throw PlaybackPreparationError(stage: failure.stage, cause: failure)
        }
    }

    private struct CheckedLicenseTransport: LicenseTransport {
        let underlying: any LicenseTransport
        let allowedIdentifiers: Set<Data>

        func license(for spc: Data, contentIdentifier: Data) async throws -> LicenseResponse {
            guard allowedIdentifiers.contains(contentIdentifier) else { throw PlaybackInputError.invalidKeyIdentifier }
            let response = try await underlying.license(for: spc, contentIdentifier: contentIdentifier)
            if let status = response.httpStatus, !(200..<300).contains(status) {
                throw PlaybackInputError.httpStatus(status)
            }
            guard !response.ckc.isEmpty else { throw PlaybackInputError.emptyLicense }
            return response
        }
    }
}

private struct AmazonVODResources: Sendable {
    let url: URL
    let certificate: Data
    let keyIdentifiers: Set<String>

    static func parse(_ data: Data, for title: AmazonTitleIdentifier) throws -> Self {
        let response: AmazonResourceResponse
        do {
            response = try AmazonResourceResponse(data)
            if let failure = response.failure { throw failure }
        } catch AmazonResourceResponse.Failure.noRights, AmazonResourceResponse.Failure.rejected {
            throw AmazonContextError.resourceRejected
        } catch AmazonResourceResponse.Failure.ambiguousSet {
            throw AmazonContextError.ambiguousURLSet
        } catch AmazonResourceResponse.Failure.missingMedia {
            throw AmazonContextError.missingFairPlayVOD
        } catch {
            throw AmazonContextError.invalidResponse
        }
        guard response.shape != .avList else { throw AmazonContextError.missingFairPlayVOD }
        if let rendition = response.rendition {
            if let material = rendition.material, material != "Feature" { throw AmazonContextError.featureNotConfirmed }
            switch title {
            case .asin(let value) where rendition.conflicts(knownASIN: value, knownTitleID: nil):
                throw AmazonContextError.selectionMismatch
            case .gti(let value) where rendition.titleID?.hasPrefix("amzn1.dv.gti.") == true && rendition.titleID != value:
                throw AmazonContextError.selectionMismatch
            default: break
            }
        }
        guard let url = response.url, url.pathExtension.lowercased() == "m3u8" else {
            throw AmazonContextError.invalidHLSURL
        }
        guard let certificate = response.certificate else { throw AmazonContextError.invalidCertificate }
        guard !response.keys.isEmpty else { throw AmazonContextError.missingKeyIdentifiers }
        return Self(url: url, certificate: certificate, keyIdentifiers: Set(response.keys))
    }
}
