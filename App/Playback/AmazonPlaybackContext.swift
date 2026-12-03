import Foundation
import Security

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
            let media = try AmazonVODResources.parse(issued.resources)
            let fairPlay = FairPlayConfiguration(
                certificate: media.certificate,
                contentIdentifier: { [keys = media.keyIdentifiers, map = issued.contentIdentifier] uri in
                    guard keys.contains(uri) else { throw PlaybackInputError.invalidKeyIdentifier }
                    return try map(uri)
                },
                licenseTransport: issued.licenseTransport
            )
            // Let AVFoundation make the first request for a potentially single-use URL.
            return PlaybackContext(manifestURL: media.url, fairPlay: fairPlay)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let failure = (error as? AmazonContextError) ?? .sourceRejected
            throw PlaybackPreparationError(stage: failure.stage, cause: failure)
        }
    }
}

private struct AmazonVODResources: Sendable {
    let url: URL
    let certificate: Data
    let keyIdentifiers: Set<String>

    // Decode the media subset of either the nested VOD reference or the
    // observed legacy device-resource response. The caller must still supply
    // a matching authorized license transport.
    private struct Response: Decodable {
        let error: RejectedResource?
        let vodPlaybackUrls: ResultField<VOD>?
        let playbackUrls: LegacyURLs?
        let fairPlayApplicationCertificate: CertificateResource?
    }

    private struct ResultField<Value: Decodable>: Decodable {
        let result: Value?
        let error: RejectedResource?
    }

    private struct RejectedResource: Decodable {
        init(from decoder: Decoder) throws {
            throw AmazonContextError.resourceRejected
        }
    }

    private struct VOD: Decodable {
        let playbackUrls: URLs
    }

    private struct Certificate: Decodable {
        let encodedApplicationCertificate: String?
    }

    private struct CertificateResource: Decodable {
        let encodedApplicationCertificate: String?
        let result: Certificate?
        let error: RejectedResource?

        func encoded() throws -> String? {
            // Do not choose an arbitrary certificate if both schemas appear.
            if encodedApplicationCertificate != nil && result != nil {
                throw AmazonContextError.invalidCertificate
            }
            return encodedApplicationCertificate ?? result?.encodedApplicationCertificate
        }
    }

    private struct URLs: Decodable {
        let defaultUrlSetId: String?
        let urlSets: [URLSet]
    }

    private struct URLSet: Decodable {
        let urlSetId: String?
        let url: String?
        let fairplayKeyIds: [String]?
    }

    // Measured DE GetPlaybackResources response. The default set is selected
    // by its dictionary key, and the FairPlay IDs live on its manifest object.
    private struct LegacyURLs: Decodable {
        let defaultUrlSetId: String?
        let urlSets: [String: LegacyURLSet]
    }

    private struct LegacyURLSet: Decodable {
        let urls: LegacyURLCollection?
    }

    private struct LegacyURLCollection: Decodable {
        let manifest: LegacyManifest?
    }

    private struct LegacyManifest: Decodable {
        let url: String?
        let fairplayKeyIds: [String]?
    }

    private struct MediaSelection {
        let url: String?
        let keyIDs: [String]?
    }

    private static func selectMedia(_ response: Response) throws -> MediaSelection {
        // Never combine a media URL with keys from a different response form.
        if response.vodPlaybackUrls != nil && response.playbackUrls != nil {
            throw AmazonContextError.invalidResponse
        }
        if let urls = response.vodPlaybackUrls?.result?.playbackUrls {
            guard !urls.urlSets.isEmpty else { throw AmazonContextError.missingFairPlayVOD }
            let candidates = urls.defaultUrlSetId.map { id in urls.urlSets.filter { $0.urlSetId == id } } ?? urls.urlSets
            guard candidates.count == 1, let selected = candidates.first else { throw AmazonContextError.ambiguousURLSet }
            return MediaSelection(url: selected.url, keyIDs: selected.fairplayKeyIds)
        }
        if let legacy = response.playbackUrls {
            guard !legacy.urlSets.isEmpty else { throw AmazonContextError.missingFairPlayVOD }
            let selected: LegacyURLSet?
            if let defaultID = legacy.defaultUrlSetId {
                selected = legacy.urlSets[defaultID]
            } else {
                selected = legacy.urlSets.count == 1 ? legacy.urlSets.values.first : nil
            }
            guard let selected else { throw AmazonContextError.ambiguousURLSet }
            return MediaSelection(url: selected.urls?.manifest?.url,
                                  keyIDs: selected.urls?.manifest?.fairplayKeyIds)
        }
        throw AmazonContextError.missingFairPlayVOD
    }

    static func parse(_ data: Data) throws -> Self {
        let response: Response
        do {
            response = try JSONDecoder().decode(Response.self, from: data)
        } catch let error as AmazonContextError {
            throw error
        } catch {
            throw AmazonContextError.invalidResponse
        }
        let media = try selectMedia(response)
        guard let rawURL = media.url, let url = URL(string: rawURL, encodingInvalidCharacters: false),
              PlaybackHTTP.isHTTPS(url), url.fragment == nil, url.pathExtension.lowercased() == "m3u8"
        else { throw AmazonContextError.invalidHLSURL }
        guard let encoded = try response.fairPlayApplicationCertificate?.encoded(),
              encoded.utf8.count <= 90_000, let der = Data(base64Encoded: encoded),
              SecCertificateCreateWithData(nil, der as CFData) != nil
        else { throw AmazonContextError.invalidCertificate }
        guard let keys = media.keyIDs, !keys.isEmpty,
              keys.allSatisfy({ (try? FairPlayKeyHandler.keyURI(from: $0)) != nil })
        else { throw AmazonContextError.missingKeyIdentifiers }
        return Self(url: url, certificate: der, keyIdentifiers: Set(keys))
    }
}
