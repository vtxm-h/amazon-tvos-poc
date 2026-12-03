import Foundation
import Security

/// Media metadata only. Authorization and title/session binding come from the issuing provider.
struct AmazonResourceResponse {
    enum Failure: Error {
        case malformed, missingMedia, ambiguousSet, noRights, rejected
    }

    let failure: Failure?
    let url: URL?
    let keys: [String]
    let hasCertificate: Bool
    enum CertificateSource { case direct, wrapped }
    let certificateSource: CertificateSource?
    let certificate: Data?
    let hasSessionHandoff: Bool
    enum Shape: String { case legacy, vod, avList, unrecognized }
    let shape: Shape
    let rendition: Rendition?

    /// Returned resource metadata. An observed category does not authorize a license.
    struct Rendition {
        let asin: String?
        let titleID: String?
        let material: String?
        let entitlement: String

        init(_ value: [String: Any]) {
            asin = value["asin"] as? String
            titleID = value["titleId"] as? String
            material = value["videoMaterialType"] as? String
            let selected = value["selectedEntitlement"] as? [String: Any]
            let raw = selected?["entitlementType"]
            switch raw as? String {
            case let text? where ["PURCHASE", "RENTAL", "PRIME_SUBSCRIPTION", "FREE"].contains(text):
                entitlement = text
            default:
                entitlement = raw == nil || raw is NSNull ? "absent" : "unclassified"
            }
        }

        func conflicts(knownASIN: String?, knownTitleID: String?) -> Bool {
            if let asin, let knownASIN, asin != knownASIN { return true }
            if let titleID, let knownTitleID, titleID != knownTitleID { return true }
            return false
        }
    }

    init(_ data: Data) throws {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw Failure.malformed
        }
        rendition = (root["returnedTitleRendition"] as? Object).map(Rendition.init)
        let resourceError = Self.resourceError(root)
        let manifest: Object?
        do {
            let selection = try Self.selectManifest(root)
            manifest = selection.manifest
            shape = selection.shape
            failure = resourceError
        } catch {
            manifest = nil
            shape = .unrecognized
            failure = resourceError ?? (error as? Failure) ?? .malformed
        }
        if let raw = manifest?["url"] as? String, let parsed = URL(string: raw, encodingInvalidCharacters: false),
           parsed.scheme?.lowercased() == "https", parsed.host != nil, parsed.user == nil,
           parsed.password == nil, parsed.fragment == nil {
            url = parsed
        } else { url = nil }

        let ids = manifest?["fairplayKeyIds"] as? [String] ?? []
        keys = ids.allSatisfy {
            $0.prefix(6).lowercased() == "skd://" && $0.utf8.count > 6
                && !$0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        } ? ids : []

        let selected = Self.encodedCertificate(root["fairPlayApplicationCertificate"] as? Object)
        certificateSource = selected?.source
        let encoded = selected?.value
        hasCertificate = encoded.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
        if let encoded, encoded.utf8.count <= 90_000, let der = Data(base64Encoded: encoded),
           SecCertificateCreateWithData(nil, der as CFData) != nil {
            certificate = der
        } else { certificate = nil }
        let session = root["sessionization"] as? [String: Any]
        let handoff = session?["sessionHandoffToken"] as? String
        hasSessionHandoff = handoff.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
    }

    private typealias Object = [String: Any]

    private static func resourceError(_ root: Object) -> Failure? {
        let vod = root["vodPlaybackUrls"] as? [String: Any]
        let cert = root["fairPlayApplicationCertificate"] as? [String: Any]
        let byResource = root["errorsByResource"] as? [String: Any]
        let errors = [root["error"], vod?["error"], cert?["error"], byResource?["PlaybackUrls"],
                      byResource?["playbackUrls"], byResource?["VodPlaybackUrls"], byResource?["vodPlaybackUrls"],
                      byResource?["AudioVideoUrls"], byResource?["audioVideoUrls"], byResource?["fairPlayApplicationCertificate"],
                      byResource?["FairPlayApplicationCertificate"]].compactMap { $0 }.filter { !($0 is NSNull) }
        if errors.contains(where: { ($0 as? [String: Any])?["errorCode"] as? String == "PRS.NoRights" }) {
            return .noRights
        }
        guard errors.isEmpty else { return .rejected }
        if let field = root["errorsByResource"], !(field is NSNull), byResource == nil { return .malformed }
        return nil
    }

    private static func selectManifest(_ root: Object) throws -> (manifest: Object?, shape: Shape) {
        let hasVOD = root["vodPlaybackUrls"].map { !($0 is NSNull) } ?? false
        let hasLegacy = root["playbackUrls"].map { !($0 is NSNull) } ?? false
        guard !(hasVOD && hasLegacy) else { throw Failure.malformed }
        if hasVOD {
            guard let vod = root["vodPlaybackUrls"] as? Object, let result = vod["result"] as? [String: Any],
                  let urls = result["playbackUrls"] as? [String: Any],
                  let sets = urls["urlSets"] as? [[String: Any]] else { throw Failure.malformed }
            guard !sets.isEmpty else { throw Failure.missingMedia }
            let defaultID = try Self.defaultID(urls)
            let candidates = defaultID.map { id in sets.filter { $0["urlSetId"] as? String == id } } ?? sets
            guard candidates.count == 1 else { throw Failure.ambiguousSet }
            return (candidates[0], .vod)
        } else if hasLegacy {
            guard let urls = root["playbackUrls"] as? [String: Any],
                  let sets = urls["urlSets"] as? [String: [String: Any]] else { throw Failure.malformed }
            guard !sets.isEmpty else { throw Failure.missingMedia }
            let set: [String: Any]?
            if let id = try Self.defaultID(urls) { set = sets[id] }
            else { set = sets.count == 1 ? sets.values.first : nil }
            guard let set else { throw Failure.ambiguousSet }
            return ((set["urls"] as? Object)?["manifest"] as? Object, .legacy)
        } else {
            // The older ScriptGod AV list is reported for diagnostics only.
            let av = root["audioVideoUrls"] as? [String: Any]
            let sets = av?["avCdnUrlSets"] as? [[String: Any]]
            guard let avInfo = sets?.first?["avUrlInfoList"] as? [[String: Any]],
                  let first = avInfo.first else { throw Failure.missingMedia }
            return (first, .avList)
        }
    }

    private static func encodedCertificate(_ cert: Object?) -> (source: CertificateSource, value: String)? {
        let result = cert?["result"]
        guard result == nil || result is NSNull || result is Object else { return nil }
        let wrapped = (result as? Object)?["encodedApplicationCertificate"]
        if let direct = cert?["encodedApplicationCertificate"], !(direct is NSNull) {
            guard wrapped == nil || wrapped is NSNull, let encoded = direct as? String else { return nil }
            return (.direct, encoded)
        }
        guard let encoded = wrapped as? String else { return nil }
        return (.wrapped, encoded)
    }

    private static func defaultID(_ urls: [String: Any]) throws -> String? {
        guard let value = urls["defaultUrlSetId"], !(value is NSNull) else { return nil }
        guard let id = value as? String else { throw Failure.malformed }
        return id
    }
}
