import Foundation
#if os(tvOS) && !targetEnvironment(simulator)
import AVFoundation
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A bounded resource request using the existing registered device session.
/// Request fields and URL shapes follow ScriptGod 01d93d5's
/// AmazonApiService.getPlaybackInfo / extractManifestUrl and PlaybackQuality.HD.
/// See Tools/PrimeDeviceLogin/SCRIPTGOD_LICENSE.txt.
/// The reference profile is DASH/CENC. The HLS/FAIRPLAY override is an explicit
/// experiment with the same registered device, not a recovered Apple request.
/// Resource diagnostics are not evidence of a FairPlay license.
/// A separate preview-only path can hand an explicitly identified trailer to AVFoundation.
struct PrimeDevicePlayback: Sendable {
    enum Material: String, Hashable, Sendable {
        // PlayerActivity's default is Feature for films and episodes alike.
        case feature = "Feature", trailer = "Trailer"
    }

    enum Failure: String, Error, Equatable, Sendable {
        case invalidSelection = "invalid_playback_selection"
        case invalidResponse = "invalid_playback_response"
        case invalidTrailer = "invalid_trailer_response"
        case protectedTrailer = "protected_trailer_requires_fairplay"
    }

    enum Profile: String, Equatable, Sendable {
        case scriptGodDASH = "scriptgod_dash"
        case appleHLSExperiment = "apple_hls_experiment"
        // A single, explicitly marked request variant. The Safari VOD response
        // contains this resource, but the legacy CDP endpoint may reject it.
        case appleHLSCertificateExperiment = "apple_hls_certificate_experiment"

        var streamingTechnology: String { self == .scriptGodDASH ? "DASH" : "HLS" }
        var drm: String { self == .scriptGodDASH ? "CENC" : "FAIRPLAY" }
        var desiredResources: String {
            let baseline = "PlaybackUrls,SubtitleUrls,ForcedNarratives,TransitionTimecodes,TrickplayUrls"
            return self == .appleHLSCertificateExperiment
                ? baseline + ",FairPlayApplicationCertificate"
                : baseline
        }
    }

    // A diagnostic result only. No SPC, content key, or license is returned.
    enum SPCStatus: String, Equatable, Sendable {
        case generated
        case resourcesNotConfirmed = "resources_not_confirmed"
        case unavailable
        case identifierMismatch = "identifier_mismatch"
        case keyRequestTimedOut = "key_request_timed_out"
        case generationTimedOut = "generation_timed_out"
        case generationFailed = "generation_failed"

        var label: String {
            switch self {
            case .generated: return "erzeugt"
            case .resourcesNotConfirmed: return "Ressourcenkontext nicht bestätigt"
            case .unavailable: return "nur auf physischem Apple TV verfügbar"
            case .identifierMismatch: return "Schlüsselkennung stimmt nicht überein"
            case .keyRequestTimedOut: return "keine Schlüsselanforderung erhalten"
            case .generationTimedOut: return "Zeitlimit bei der Erzeugung"
            case .generationFailed: return "Erzeugung fehlgeschlagen"
            }
        }
    }

    struct SPCInput: Equatable, Sendable {
        let certificate: Data
        let keyIdentifier: String
    }

    typealias SPCCheck = @Sendable (SPCInput) async throws -> SPCStatus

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
        let requestedProfile: Profile
        let httpStatus: Int
        let outcome: Outcome
        let manifestFormat: ManifestFormat
        let hasFairPlayCertificate: Bool
        let hasFairPlayKeyIDs: Bool
        let hasSessionHandoff: Bool
        // Structural DER decoding only, not a certificate trust or license check.
        var certificateDERReadable: Bool? = nil
        var spcStatus: SPCStatus? = nil
        var responseShape = AmazonResourceResponse.Shape.unrecognized
        var renditionMatches = false
        var renditionEntitlement = "unconfirmed"

        /// Fixed vocabulary only: never includes server strings, URLs or token values.
        var diagnostic: String {
            "prime_playback material=\(material.rawValue) http=\(httpStatus) result=\(outcome.rawValue)"
                + " requested_profile=\(requestedProfile.rawValue)"
                + " manifest=\(manifestFormat.rawValue) fairplay_certificate=\(hasFairPlayCertificate)"
                + " fairplay_keys=\(hasFairPlayKeyIDs) session_handoff=\(hasSessionHandoff)"
                + " certificate_der=\(certificateDERReadable.map { $0 ? "readable" : "invalid" } ?? "not_checked")"
                + " response_shape=\(responseShape.rawValue) rendition_matches=\(renditionMatches) rendition_entitlement=\(renditionEntitlement)"
                + " spc=\(spcStatus?.rawValue ?? "not_checked")"
        }

        var summary: String {
            let material = self.material == .trailer ? "Trailer" : "Film"
            switch outcome {
            case .resourcesReturned:
                switch manifestFormat {
                case .hls:
                    if self.material == .feature, let spcStatus {
                        return "Amazon liefert HLS für diesen Film. SPC: \(spcStatus.label). Kein Lizenzabruf."
                    }
                    return "Amazon liefert HLS für diesen \(material). Der FairPlay-Lizenzanschluss ist noch offen."
                case .dash:
                    return requestedProfile != .scriptGodDASH
                        ? "Amazon liefert trotz HLS-Anfrage einen DASH-Stream für diesen \(material)."
                        : "Amazon liefert DASH-Ressourcen für diesen \(material)."
                case .other, .none:
                    return "Amazon liefert für diesen \(material) kein erkanntes HLS-Format."
                }
            case .noRights:
                return "Amazon meldet für diese \(material)-Anfrage keine Wiedergabeberechtigung."
            case .httpError:
                return "Die Amazon-Anfrage ist fehlgeschlagen (HTTP \(httpStatus))."
            case .serviceError:
                return "Amazon konnte die \(material)-Ressourcen nicht bereitstellen."
            case .unrecognizedResponse:
                return "Die Amazon-Antwort enthält keinen erkannten \(material)-Stream."
            }
        }

        var details: String {
            let certificateStatus = hasFairPlayCertificate
                ? (certificateDERReadable == true ? "ja (DER)" : certificateDERReadable == false ? "ja (DER-Fehler)" : "ja")
                : "nein"
            return "HTTP \(httpStatus) · Format: \(manifestFormat.rawValue.uppercased())"
                + " · Zertifikat angefordert: \(requestedProfile == .appleHLSCertificateExperiment ? "ja" : "nein")"
                + " · FairPlay-Zertifikat: \(certificateStatus)"
                + " · Schlüsselkennungen: \(hasFairPlayKeyIDs ? "ja" : "nein")"
                + " · Rendition-Angebot: \(renditionEntitlement)"
                + " · Sitzungshandoff: \(hasSessionHandoff ? "ja" : "nein")"
        }
    }

    static let endpoint = URL(string: "https://atv-ps-eu.amazon.de/cdp/catalog/GetPlaybackResources")!

    func probe(
        for title: LibraryTitle,
        material: Material,
        deviceID: String,
        profile: Profile = .scriptGodDASH,
        checkSPC: SPCCheck? = nil,
        send: @Sendable (URLRequest) async throws -> PrimeDeviceHTTPResponse
    ) async throws -> Report {
        let response = try await requestResources(for: title, material: material, deviceID: deviceID,
                                                  profile: profile, send: send)
        let resource = try? AmazonResourceResponse(response.data)
        var report = Self.report(response, resource: resource, title: title, material: material, profile: profile)
        if let checkSPC, material == .feature, profile == .appleHLSCertificateExperiment {
            if let input = Self.spcInput(response, resource: resource, title: title, report: report) {
                try Task.checkCancellation()
                report.spcStatus = try await checkSPC(input)
                try Task.checkCancellation()
            } else {
                report.spcStatus = .resourcesNotConfirmed
            }
        }
        return report
    }

    // Only the measured direct legacy certificate and the exact selected
    // Feature rendition of a customer-library title are eligible. No media
    // URL or credentials are passed into the local SPC diagnostic.
    private static func spcInput(
        _ response: PrimeDeviceHTTPResponse, resource: AmazonResourceResponse?, title: LibraryTitle, report: Report
    ) -> SPCInput? {
        guard title.inCustomerLibrary == true, report.outcome == .resourcesReturned,
              report.manifestFormat == .hls, report.certificateDERReadable == true,
              report.hasFairPlayKeyIDs, report.renditionMatches,
              let root = (try? JSONSerialization.jsonObject(with: response.data)) as? [String: Any],
              root["vodPlaybackUrls"] == nil, root["audioVideoUrls"] == nil,
              let playback = root["playbackUrls"] as? [String: Any],
              let sets = playback["urlSets"] as? [String: [String: Any]],
              let selectedID = playback["defaultUrlSetId"] as? String,
              let urls = sets[selectedID]?["urls"] as? [String: Any],
              let manifest = urls["manifest"] as? [String: Any],
              let rawURL = nonempty(manifest["url"]),
              let url = URL(string: rawURL, encodingInvalidCharacters: false),
              isHLSMediaURL(url),
              let keys = manifest["fairplayKeyIds"] as? [String], keys.count == 1,
              let key = keys.first, key.prefix(6).lowercased() == "skd://",
              (7...200).contains(key.utf8.count),
              !key.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              resource?.certificateSource == .direct, let der = resource?.certificate
        else { return nil }
        if let errors = root["errorsByResource"], !(errors is NSNull) {
            guard let entries = errors as? [String: Any],
                  entries.values.allSatisfy({ $0 is NSNull }) else { return nil }
        }
        return SPCInput(certificate: der, keyIdentifier: key)
    }

    // A manual AVContentKeySession request, with no asset recipient and no
    // LicenseTransport. The native framework's SPC is discarded immediately.
    // The local diagnostic intentionally completes the key request with an
    // error; it never produces or submits a CKC.
    @MainActor
    static func nativeSPCCheck(_ input: SPCInput) async throws -> SPCStatus {
        try Task.checkCancellation()
        #if os(tvOS) && !targetEnvironment(simulator)
        let delegate = PrimeSPCProbeDelegate(input: input)
        let session = AVContentKeySession(keySystem: .fairPlayStreaming)
        session.setDelegate(delegate, queue: delegate.queue)
        defer {
            delegate.close()
            session.setDelegate(nil, queue: nil)
            session.expire()
        }
        session.processContentKeyRequest(withIdentifier: input.keyIdentifier, initializationData: nil, options: nil)
        for _ in 0..<120 {
            try Task.checkCancellation()
            if let result = delegate.observation().status { return result }
            try await Task.sleep(for: .milliseconds(100))
        }
        try Task.checkCancellation()
        let final = delegate.observation()
        return final.status ?? (final.received ? .generationTimedOut : .keyRequestTimedOut)
        #else
        return .unavailable
        #endif
    }

    /// Preview only: no feature request, license exchange, DRM fallback or key
    /// handling. AVFoundation enforces any protection in the returned playlist.
    func trailerURL(
        for title: LibraryTitle, deviceID: String,
        send: @Sendable (URLRequest) async throws -> PrimeDeviceHTTPResponse
    ) async throws -> URL {
        let response = try await requestResources(for: title, material: .trailer, deviceID: deviceID,
                                                  profile: .appleHLSExperiment, send: send)
        let resource = try? AmazonResourceResponse(response.data)
        let report = Self.report(response, resource: resource, title: title, material: .trailer, profile: .appleHLSExperiment)
        guard report.outcome == .resourcesReturned, report.manifestFormat == .hls,
              let root = (try? JSONSerialization.jsonObject(with: response.data)) as? [String: Any],
              report.renditionMatches,
              let playback = root["playbackUrls"] as? [String: Any],
              let sets = playback["urlSets"] as? [String: [String: Any]],
              let selectedID = playback["defaultUrlSetId"] as? String,
              let urls = sets[selectedID]?["urls"] as? [String: Any],
              let manifest = urls["manifest"] as? [String: Any],
              let rawURL = Self.nonempty(manifest["url"]),
              let url = URL(string: rawURL, encodingInvalidCharacters: false),
              Self.isHLSMediaURL(url) else { throw Failure.invalidTrailer }
        // The absence of this field is not a guarantee of unencrypted media.
        // Never install a preview as a clear context if FairPlay IDs are supplied.
        if let keys = manifest["fairplayKeyIds"], !(keys is NSNull) {
            guard let list = keys as? [String], list.isEmpty else { throw Failure.protectedTrailer }
        }
        guard !report.hasFairPlayKeyIDs else { throw Failure.protectedTrailer }
        try Task.checkCancellation()
        return url
    }

    private static func isHLSMediaURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.fragment == nil, url.port == nil || url.port == 443,
              url.absoluteString.utf8.count <= 16_384, url.pathExtension.lowercased() == "m3u8",
              let host = url.host?.lowercased() else { return false }
        let domains = ["pv-cdn.net", "akamaized.net", "akamaihd.net", "fastly-edge.com",
                       "aiv-cdn.net", "cloudfront.net", "amazonvideo.com"]
        return domains.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    private func requestResources(
        for title: LibraryTitle, material: Material, deviceID: String, profile: Profile,
        send: @Sendable (URLRequest) async throws -> PrimeDeviceHTTPResponse
    ) async throws -> PrimeDeviceHTTPResponse {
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
            "deviceDrmOverride": profile.drm, "deviceStreamingTechnologyOverride": profile.streamingTechnology,
            "deviceProtocolOverride": "Https", "deviceBitrateAdaptationsOverride": "CVBR,CBR",
            "audioTrackId": "all", "languageFeature": "MLFv2", "videoMaterialType": material.rawValue,
            "desiredResources": profile.desiredResources,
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
        return response
    }

    private static func report(_ response: PrimeDeviceHTTPResponse, resource: AmazonResourceResponse?,
                               title: LibraryTitle, material: Material, profile: Profile) -> Report {
        let outcome: Report.Outcome
        switch resource?.failure {
        case .noRights: outcome = .noRights
        case .rejected: outcome = .serviceError
        case nil: outcome = resource?.url == nil ? .unrecognizedResponse : .resourcesReturned
        default: outcome = .unrecognizedResponse
        }
        let format: Report.ManifestFormat
        switch resource?.url?.pathExtension.lowercased() {
        case "m3u8": format = .hls
        case "mpd": format = .dash
        case nil: format = .none
        default: format = .other
        }
        let present = resource?.hasCertificate == true
        let rendition = resource?.rendition
        let identity = title.detailIdentity
        let matches = rendition.map { candidate in
            guard let requested = identity.catalogID, candidate.material == material.rawValue,
                  candidate.asin == requested || candidate.titleID == requested else { return false }
            var expectedTitleID = identity.knownTitleID(for: candidate.titleID)
            if let returned = candidate.titleID, returned.hasPrefix("amzn1.dv.gti.") {
                // A short ASIN echo cannot establish a second, unverified full title identity.
                let catalogGTI = identity.identifiers["id"].flatMap { $0.hasPrefix("amzn1.dv.gti.") ? $0 : nil }
                if let catalogGTI, catalogGTI != returned { return false }
                expectedTitleID = expectedTitleID ?? catalogGTI
            }
            return !candidate.conflicts(knownASIN: identity.identifiers["asin"], knownTitleID: expectedTitleID ?? requested)
        } ?? false
        return Report(material: material, requestedProfile: profile, httpStatus: response.status,
                      outcome: (200..<300).contains(response.status) ? outcome : .httpError,
                      manifestFormat: format, hasFairPlayCertificate: present,
                      hasFairPlayKeyIDs: resource?.keys.isEmpty == false,
                      hasSessionHandoff: resource?.hasSessionHandoff == true,
                      certificateDERReadable: present ? resource?.certificate != nil : nil,
                      responseShape: resource?.shape ?? .unrecognized, renditionMatches: matches, renditionEntitlement: matches && outcome == .resourcesReturned
                          && (200..<300).contains(response.status) ? rendition?.entitlement ?? "absent" : "unconfirmed")
    }

    private static func nonempty(_ value: Any?) -> String? {
        guard let value = value as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return value
    }
}

#if os(tvOS) && !targetEnvironment(simulator)
/// State is confined to the delegate queue. Neither the native SPC nor any
/// content-key response is retained, logged or transferred outside AVFoundation.
private final class PrimeSPCProbeDelegate: NSObject, AVContentKeySessionDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "org.playbacklab.prime-spc-probe")
    private let input: PrimeDevicePlayback.SPCInput
    private var active = true
    private var received = false
    private var pending: AVContentKeyRequest?
    private var result: PrimeDevicePlayback.SPCStatus?

    init(input: PrimeDevicePlayback.SPCInput) { self.input = input }

    private static func stopError() -> NSError {
        NSError(domain: "org.playbacklab.prime-spc-probe", code: 1)
    }

    func observation() -> (status: PrimeDevicePlayback.SPCStatus?, received: Bool) {
        queue.sync { (result, received) }
    }

    func close() {
        queue.sync {
            active = false
            let request = pending
            pending = nil
            request?.processContentKeyResponseError(Self.stopError())
        }
    }

    func contentKeySession(_ session: AVContentKeySession, didProvide keyRequest: AVContentKeyRequest) {
        guard active, !received else {
            keyRequest.processContentKeyResponseError(Self.stopError())
            return
        }
        received = true
        pending = keyRequest
        let identifier = keyRequest.identifier as? String ?? (keyRequest.identifier as? URL)?.absoluteString
        guard identifier == input.keyIdentifier else {
            complete(.identifierMismatch)
            return
        }
        keyRequest.makeStreamingContentKeyRequestData(
            forApp: input.certificate, contentIdentifier: Data(input.keyIdentifier.utf8), options: nil
        ) { [weak self] data, error in
            // Only a fixed result crosses the completion-handler boundary.
            let status: PrimeDevicePlayback.SPCStatus =
                error == nil && data?.isEmpty == false ? .generated : .generationFailed
            self?.queue.async { [weak self] in self?.complete(status) }
        }
    }

    private func complete(_ status: PrimeDevicePlayback.SPCStatus) {
        guard active, result == nil else { return }
        result = status
        let request = pending
        pending = nil
        request?.processContentKeyResponseError(Self.stopError())
    }

    func contentKeySession(
        _ session: AVContentKeySession, contentKeyRequest keyRequest: AVContentKeyRequest, didFailWithError error: Error
    ) {
        guard active, result == nil, pending === keyRequest else { return }
        pending = nil
        result = .generationFailed
    }
}
#endif
