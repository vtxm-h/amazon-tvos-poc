import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A bounded resource request using the existing registered device session.
/// Request fields and URL shapes follow ScriptGod 01d93d5's
/// AmazonApiService.getPlaybackInfo / extractManifestUrl and PlaybackQuality.HD.
/// See Tools/PrimeDeviceLogin/SCRIPTGOD_LICENSE.txt.
/// This request selects the reference DASH/CENC profile. Its result is diagnostic,
/// not an AVFoundation context or evidence of a successful FairPlay license.
struct PrimeDevicePlayback: Sendable {
    enum Material: String, Hashable, Sendable {
        // PlayerActivity's default is Feature for films and episodes alike.
        case feature = "Feature", trailer = "Trailer"
    }

    enum Failure: String, Error, Equatable, Sendable {
        case invalidSelection = "invalid_playback_selection"
        case invalidResponse = "invalid_playback_response"
    }

    struct Report: Equatable, Sendable {
        enum Outcome: String, Equatable, Sendable {
            case resourcesReturned = "resources_returned"
            case noRights = "no_rights"
            case serviceError = "service_error"
            case httpError = "http_error"
            case unrecognizedResponse = "unrecognized_response"
        }

        enum ManifestFormat: String, Equatable, Sendable {
            case dash, hls, other, none
        }

        let material: Material
        let httpStatus: Int
        let outcome: Outcome
        let manifestFormat: ManifestFormat
        let hasFairPlayCertificate: Bool
        let hasFairPlayKeyIDs: Bool
        let hasSessionHandoff: Bool

        /// Fixed vocabulary only: never includes server strings, URLs or token values.
        var diagnostic: String {
            "prime_playback material=\(material.rawValue) http=\(httpStatus) result=\(outcome.rawValue)"
                + " manifest=\(manifestFormat.rawValue) fairplay_certificate=\(hasFairPlayCertificate)"
                + " fairplay_keys=\(hasFairPlayKeyIDs) session_handoff=\(hasSessionHandoff)"
        }
    }

    static let endpoint = URL(string: "https://atv-ps-eu.amazon.de/cdp/catalog/GetPlaybackResources")!

    func probe(
        for title: LibraryTitle,
        material: Material,
        deviceID: String,
        send: @Sendable (URLRequest) async throws -> PrimeDeviceHTTPResponse
    ) async throws -> Report {
        try Task.checkCancellation()
        guard let itemID = title.amazonCatalogID, !itemID.isEmpty, itemID.utf8.count <= 2_048,
              !itemID.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              deviceID.utf8.count == 32,
              deviceID.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              material != .feature || title.kind == .movie || title.kind == .episode,
              material != .trailer || title.kind == .movie || title.kind == .season
        else { throw Failure.invalidSelection }

        let fields = [
            "asin": itemID, "deviceTypeID": PrimeDeviceProfile.deviceType,
            "firmware": "1", "deviceID": deviceID, "marketplaceID": PrimeDeviceProfile.marketplaceDE,
            "format": "json", "version": "2", "gascEnabled": "true",
            "resourceUsage": "ImmediateConsumption", "consumptionType": "Streaming",
            "deviceDrmOverride": "CENC", "deviceStreamingTechnologyOverride": "DASH",
            "deviceProtocolOverride": "Https", "deviceBitrateAdaptationsOverride": "CVBR,CBR",
            "audioTrackId": "all", "languageFeature": "MLFv2", "videoMaterialType": material.rawValue,
            "desiredResources": "PlaybackUrls,SubtitleUrls,ForcedNarratives,TransitionTimecodes,TrickplayUrls",
            "supportedDRMKeyScheme": "DUAL_KEY", "deviceVideoCodecOverride": "H264",
            "deviceHdrFormatsOverride": "None", "deviceVideoQualityOverride": "HD"
        ]
        var components = URLComponents(url: Self.endpoint, resolvingAgainstBaseURL: false)!
        components.percentEncodedQuery = String(data: PrimeDeviceProfile.formBody(fields), encoding: .utf8)
        guard let url = components.url else { throw Failure.invalidSelection }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = Data()
        for (key, value) in PrimeDeviceProfile.baseHeaders { request.setValue(value, forHTTPHeaderField: key) }
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let response = try await send(request)
        try Task.checkCancellation()
        _ = try PrimeDeviceProfile.checkedURL(response.url, hosts: ["atv-ps-eu.amazon.de"])
        guard response.url.path == Self.endpoint.path, response.url.fragment == nil,
              response.data.count <= 4 * 1_024 * 1_024,
              (100...599).contains(response.status) else { throw Failure.invalidResponse }
        return Self.report(response, material: material)
    }

    private static func report(_ response: PrimeDeviceHTTPResponse, material: Material) -> Report {
        let root = (try? JSONSerialization.jsonObject(with: response.data)) as? [String: Any] ?? [:]
        let playback = root["playbackUrls"] as? [String: Any]
        let sets = playback?["urlSets"] as? [String: [String: Any]]
        let defaultSet = (playback?["defaultUrlSetId"] as? String).flatMap { sets?[$0] }
        let urls = defaultSet?["urls"] as? [String: Any]
        let manifest = urls?["manifest"] as? [String: Any]
        let legacy = root["audioVideoUrls"] as? [String: Any]
        let legacySets = legacy?["avCdnUrlSets"] as? [[String: Any]]
        let legacyURLs = legacySets?.first?["avUrlInfoList"] as? [[String: Any]]

        // The separate FairPlay VOD shape is observed in the existing Apple player path.
        // Presence is reported only; it is not sufficient to issue a playback context.
        let vod = (root["vodPlaybackUrls"] as? [String: Any])?["result"] as? [String: Any]
        let appleURLs = vod?["playbackUrls"] as? [String: Any]
        let appleSets = appleURLs?["urlSets"] as? [[String: Any]] ?? []
        let appleCandidates: [[String: Any]]
        if let defaultID = appleURLs?["defaultUrlSetId"] as? String {
            appleCandidates = appleSets.filter { $0["urlSetId"] as? String == defaultID }
        } else { appleCandidates = appleSets }
        let appleSet = appleCandidates.count == 1 ? appleCandidates.first : nil
        let rawURL = nonempty(manifest?["url"]) ?? nonempty(legacyURLs?.first?["url"]) ?? nonempty(appleSet?["url"])
        let format: Report.ManifestFormat
        if let rawURL, let url = URL(string: rawURL, encodingInvalidCharacters: false),
           url.scheme?.lowercased() == "https", url.host != nil, url.user == nil, url.password == nil,
           url.fragment == nil {
            switch url.pathExtension.lowercased() {
            case "mpd": format = .dash
            case "m3u8": format = .hls
            default: format = .other
            }
        } else { format = .none }

        let resourceErrors = root["errorsByResource"] as? [String: Any] ?? [:]
        let errors = [root["error"], resourceErrors["PlaybackUrls"], resourceErrors["AudioVideoUrls"],
                      (root["vodPlaybackUrls"] as? [String: Any])?["error"]].compactMap { $0 }.filter { !($0 is NSNull) }
        let noRights = errors.contains { error in
            (error as? [String: Any])?["errorCode"] as? String == "PRS.NoRights"
        }
        let outcome: Report.Outcome
        if !(200..<300).contains(response.status) { outcome = .httpError }
        else if noRights { outcome = .noRights }
        else if !errors.isEmpty { outcome = .serviceError }
        else if format != .none { outcome = .resourcesReturned }
        else { outcome = .unrecognizedResponse }

        let certificate = (root["fairPlayApplicationCertificate"] as? [String: Any])?["result"] as? [String: Any]
        let keyIDs = appleSet?["fairplayKeyIds"] as? [String] ?? []
        let session = root["sessionization"] as? [String: Any]
        return Report(material: material, httpStatus: response.status, outcome: outcome, manifestFormat: format,
            hasFairPlayCertificate: nonempty(certificate?["encodedApplicationCertificate"]) != nil,
            hasFairPlayKeyIDs: keyIDs.contains { nonempty($0) != nil },
            hasSessionHandoff: nonempty(session?["sessionHandoffToken"]) != nil)
    }

    private static func nonempty(_ value: Any?) -> String? {
        guard let value = value as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return value
    }
}
