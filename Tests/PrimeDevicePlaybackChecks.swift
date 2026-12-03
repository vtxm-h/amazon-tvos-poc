import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum PrimeDevicePlaybackChecks {
    private struct CheckFailure: Error { let message: String }
    private static let deviceID = String(repeating: "a", count: 32)

    static func run() async throws {
        try await referenceRequestSeparatesTrailerAndFeature()
        try await appleOverrideRetainsDeviceAndReportsActualFormat()
        try await certificateResourceRequestChangesOnlyDesiredResources()
        try await legacyAndAppleShapesRemainDiagnostic()
        try await legacyManifestKeysUseSelectedURLSetOnly()
        try await directCertificateResourceIsRecognizedAndDecoded()
        try await spcDiagnosticAcceptsOnlyTheBoundFeatureContext()
        try await renditionObservations()
        try await resourceErrorsAndHTTPStatus()
        try await missingIdentityAndWrongKindMakeNoRequest()
        try await rejectsChangedDestinationAndAmbiguousAppleSet()
        try await trailerContextRequiresBoundPreview()
        print("PASS 12 native Prime playback-resource checks with synthetic responses")
    }

    private static func appleOverrideRetainsDeviceAndReportsActualFormat() async throws {
        let wire = try Wire(dashBody())
        let reference = try await PrimeDevicePlayback().probe(for: title(), material: .feature, deviceID: deviceID) {
            try await wire.send($0)
        }
        let apple = try await PrimeDevicePlayback().probe(
            for: title(), material: .feature, deviceID: deviceID, profile: .appleHLSExperiment
        ) { try await wire.send($0) }
        let requests = await wire.requests
        let queries = requests.map { request in
            Dictionary(uniqueKeysWithValues: URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
                .queryItems!.map { ($0.name, $0.value ?? "") })
        }
        let changed = Set(queries[0].keys.filter { queries[0][$0] != queries[1][$0] })
        try require(changed == ["deviceDrmOverride", "deviceStreamingTechnologyOverride"],
                    "the experiment must retain the actual registered device, title and resource selection")
        try require(queries[1]["deviceDrmOverride"] == "FAIRPLAY"
                    && queries[1]["deviceStreamingTechnologyOverride"] == "HLS", "explicit experimental format override")
        try require(reference.requestedProfile == .scriptGodDASH && apple.requestedProfile == .appleHLSExperiment,
                    "requested profile is retained independently from the answer")
        try require(apple.manifestFormat == .dash && apple.summary.contains("trotz HLS-Anfrage einen DASH-Stream")
                    && apple.diagnostic.contains("requested_profile=apple_hls_experiment"),
                    "a successful HTTP answer must not pretend the requested format was delivered")
        try require(!apple.details.contains("private") && !apple.details.contains("https"),
                    "on-screen diagnostics cannot expose media addresses or tokens")

        let rejected = try Wire(["error": ["errorCode": "synthetic-invalid-override"]], status: 400)
        let report = try await PrimeDevicePlayback().probe(
            for: title(), material: .trailer, deviceID: deviceID, profile: .appleHLSExperiment
        ) { try await rejected.send($0) }
        let attempts = await rejected.requests
        try require(report.outcome == .httpError && report.summary.contains("HTTP 400") && attempts.count == 1,
                    "an experimental rejection is reported without automatic profile guessing or fallback requests")
    }

    private static func certificateResourceRequestChangesOnlyDesiredResources() async throws {
        // A measured Safari VOD response contains FairPlayApplicationCertificate.
        // This is a *single* experiment against the existing device endpoint,
        // not proof that the legacy service supports the requested resource.
        let wire = try Wire([
            "playbackUrls": ["defaultUrlSetId": "selected", "urlSets": [
                "selected": ["urls": ["manifest": [
                    "url": "https://media.example.invalid/feature.m3u8?secret=keep-private",
                    "fairplayKeyIds": ["skd://synthetic-feature"]
                ]]]
            ]]
        ])
        let standard = try await PrimeDevicePlayback().probe(
            for: title(), material: .feature, deviceID: deviceID, profile: .appleHLSExperiment
        ) { try await wire.send($0) }
        let certificate = try await PrimeDevicePlayback().probe(
            for: title(), material: .feature, deviceID: deviceID, profile: .appleHLSCertificateExperiment
        ) { try await wire.send($0) }
        let requests = await wire.requests
        try require(requests.count == 2, "one request for each explicitly selected profile")
        let queries = requests.map { request in
            Dictionary(uniqueKeysWithValues: URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
                .queryItems!.map { ($0.name, $0.value ?? "") })
        }
        let changed = Set(queries[0].keys.filter { queries[0][$0] != queries[1][$0] })
        try require(changed == ["desiredResources"],
                    "the certificate experiment cannot change device, title, region or DRM profile")
        try require(queries[1]["desiredResources"] == queries[0]["desiredResources"]! + ",FairPlayApplicationCertificate",
                    "the known Safari certificate resource is requested exactly once")
        try require(certificate.outcome == .resourcesReturned && certificate.hasFairPlayKeyIDs
                    && !certificate.hasFairPlayCertificate && certificate.manifestFormat == .hls,
                    "an HTTP 200 without an actual certificate is still not a licensed playback context")
        try require(certificate.details.contains("Zertifikat angefordert: ja")
                    && standard.details.contains("Zertifikat angefordert: nein")
                    && certificate.diagnostic.contains("requested_profile=apple_hls_certificate_experiment")
                    && !certificate.details.contains("keep-private") && !certificate.diagnostic.contains("skd://"),
                    "status is transparent without exposing resources or keys")
        let error = try Wire(["errorsByResource": [
            "FairPlayApplicationCertificate": ["errorCode": "synthetic-unsupported-resource"]
        ]])
        let failed = try await PrimeDevicePlayback().probe(
            for: title(), material: .feature, deviceID: deviceID, profile: .appleHLSCertificateExperiment
        ) { try await error.send($0) }
        try require(failed.outcome == .serviceError, "a rejected certificate resource is not a successful playback request")
        try require((await error.requests).count == 1, "failed resource requests cannot trigger profile probing")
    }

    private static func referenceRequestSeparatesTrailerAndFeature() async throws {
        let title = title()
        let wire = try Wire(dashBody())
        for material in [PrimeDevicePlayback.Material.feature, .trailer] {
            let report = try await PrimeDevicePlayback().probe(for: title, material: material, deviceID: deviceID) {
                try await wire.send($0)
            }
            try require(report.material == material && report.outcome == .resourcesReturned,
                        "request material is retained in its own report")
            try require(report.manifestFormat == .dash && !report.hasFairPlayCertificate && !report.hasFairPlayKeyIDs,
                        "DASH resources must not be presented as FairPlay")
        }
        let requests = await wire.requests
        try require(requests.count == 2, "one bounded request per selected material")
        for (request, material) in zip(requests, ["Feature", "Trailer"]) {
            let query = Dictionary(uniqueKeysWithValues: URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
                .queryItems!.map { ($0.name, $0.value ?? "") })
            try require(request.httpMethod == "POST" && request.httpBody == Data()
                        && request.url?.path == "/cdp/catalog/GetPlaybackResources", "reference empty-body POST")
            try require(query["asin"] == title.amazonCatalogID && query["videoMaterialType"] == material,
                        "trailer uses the exact selected title ID with a distinct material")
            try require(query["deviceID"] == deviceID && query["deviceTypeID"] == PrimeDeviceProfile.deviceType
                        && query["marketplaceID"] == PrimeDeviceProfile.marketplaceDE, "registered DE device binding")
            try require(query["deviceDrmOverride"] == "CENC" && query["deviceStreamingTechnologyOverride"] == "DASH"
                        && query["deviceVideoQualityOverride"] == "HD", "unmodified reference playback profile")
            try require(query["desiredResources"]?.contains("License") == false
                        && request.value(forHTTPHeaderField: "Authorization") == nil,
                        "no license request and bearer remains owned by client")
            try require(request.url!.absoluteString.contains("%2B"), "opaque title IDs encoded once")
        }
        _ = try await PrimeDevicePlayback().probe(for: Self.title(kind: .episode), material: .feature, deviceID: deviceID) {
            try await wire.send($0)
        }
        let episodeRequest = await wire.requests.last!
        let episodeMaterial = URLComponents(url: episodeRequest.url!, resolvingAgainstBaseURL: false)!
            .queryItems!.first { $0.name == "videoMaterialType" }?.value
        try require(episodeMaterial == "Feature", "episodes retain the reference PlayerActivity material")
    }

    private static func legacyAndAppleShapesRemainDiagnostic() async throws {
        let legacy = try Wire(["audioVideoUrls": ["avCdnUrlSets": [["avUrlInfoList": [
            ["url": "https://media.example.invalid/legacy.mpd?private=secret-legacy"]
        ]]]]])
        let legacyReport = try await PrimeDevicePlayback().probe(for: title(), material: .trailer, deviceID: deviceID) {
            try await legacy.send($0)
        }
        try require(legacyReport.manifestFormat == .dash, "legacy URL layout recognized")
        let apple = try Wire([
            "vodPlaybackUrls": ["result": ["playbackUrls": [
                "defaultUrlSetId": "selected", "urlSets": [
                    ["urlSetId": "other", "url": "https://media.example.invalid/other.mpd"],
                    ["urlSetId": "selected", "url": "https://media.example.invalid/stream.m3u8?secret=private-url",
                     "fairplayKeyIds": ["skd://private-key-id"]]
                ]
            ]]],
            "fairPlayApplicationCertificate": ["result": ["encodedApplicationCertificate": "private-certificate"]],
            "sessionization": ["sessionHandoffToken": "private-handoff"],
            "globalParameters": ["playbackEnvelope": "private-envelope"]
        ])
        let report = try await PrimeDevicePlayback().probe(for: title(), material: .trailer, deviceID: deviceID) {
            try await apple.send($0)
        }
        try require(report.manifestFormat == .hls && report.hasFairPlayCertificate
                    && report.hasFairPlayKeyIDs && report.hasSessionHandoff, "Apple fields report presence only")
        try require(!report.diagnostic.contains("private") && !report.diagnostic.contains("https")
                    && !report.diagnostic.contains("skd"), "diagnostic must not disclose resource/session data")
    }

    private static func legacyManifestKeysUseSelectedURLSetOnly() async throws {
        // Shape of the measured DE HLS response: URL sets are a dictionary,
        // and the FairPlay identifiers belong to the selected manifest.
        func payload(selectedKeys: [String]?) -> [String: Any] {
            var selectedManifest: [String: Any] = [
                "url": "https://media.example.invalid/feature.m3u8?private=selected",
                "drm": "FAIRPLAY", "streamingTechnology": "HLS"
            ]
            if let selectedKeys { selectedManifest["fairplayKeyIds"] = selectedKeys }
            return ["playbackUrls": ["defaultUrlSetId": "selected", "urlSets": [
                "alternate": ["urls": ["manifest": [
                    "url": "https://media.example.invalid/alternate.m3u8?private=alternate",
                    "fairplayKeyIds": ["skd://private-alternate"]
                ]]],
                "selected": ["urls": ["manifest": selectedManifest]]
            ]]]
        }
        let feature = try Wire(payload(selectedKeys: ["skd://private-feature-key"]))
        let featureReport = try await PrimeDevicePlayback().probe(
            for: title(), material: .feature, deviceID: deviceID, profile: .appleHLSExperiment
        ) { try await feature.send($0) }
        try require(featureReport.outcome == .resourcesReturned && featureReport.manifestFormat == .hls
                    && featureReport.hasFairPlayKeyIDs && !featureReport.hasFairPlayCertificate
                    && !featureReport.hasSessionHandoff,
                    "live legacy schema contains selected FairPlay IDs without inventing a certificate or handoff")
        try require(featureReport.details.contains("Schlüsselkennungen: ja")
                    && !featureReport.diagnostic.contains("private") && !featureReport.details.contains("skd://"),
                    "only sanitized presence reaches the UI and logs")

        let trailer = try Wire(payload(selectedKeys: nil))
        let trailerReport = try await PrimeDevicePlayback().probe(
            for: title(), material: .trailer, deviceID: deviceID, profile: .appleHLSExperiment
        ) { try await trailer.send($0) }
        try require(trailerReport.outcome == .resourcesReturned && trailerReport.manifestFormat == .hls
                    && !trailerReport.hasFairPlayKeyIDs,
                    "another CDN's key must not be attributed to an unprotected trailer")

        let malformed = try Wire(payload(selectedKeys: ["ordinary-title-identifier"]))
        let malformedReport = try await PrimeDevicePlayback().probe(
            for: title(), material: .feature, deviceID: deviceID, profile: .appleHLSExperiment
        ) { try await malformed.send($0) }
        try require(!malformedReport.hasFairPlayKeyIDs, "non-SKD identifiers do not count as FairPlay keys")
    }

    private static func directCertificateResourceIsRecognizedAndDecoded() async throws {
        // Public self-signed fixture shared in form with AmazonContextChecks.
        // DER decoding does not verify a trusted FairPlay server or license.
        let fixture = "MIIBOjCB4AIJAMwtEq1Pap29MAoGCCqGSM49BAMCMCUxIzAhBgNVBAMMGkZhaXJQbGF5UE9DIFBhcnNlciBGaXh0dXJlMB4XDTI2MTEyNzIxMjE1OFoXDTI2MTIwNzIxMjE1OFowJTEjMCEGA1UEAwwaRmFpclBsYXlQT0MgUGFyc2VyIEZpeHR1cmUwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAARFTkys+fb1hUCUWYxPLET/1UvxCnn8B6BASAFcRw8CfwXdO7cKWvtZoGOfcl2VwHTnKlASWQzyj+EaIYHaOcL1MAoGCCqGSM49BAMCA0kAMEYCIQCxuiQy0LSQRPskgkM3kdgokUikRMJx6k41xa8FmiBXFwIhAKGuNrzvbTg6iSlbrC4xoOq6aS7wr+cpBr4V+2+X6Mav"
        let media: [String: Any] = [
            "defaultUrlSetId": "selected",
            "urlSets": ["selected": ["urls": ["manifest": [
                "url": "https://media.example.invalid/feature.m3u8?secret=synthetic",
                "fairplayKeyIds": ["skd://synthetic-feature"]
            ]]]]
        ]
        let cases: [([String: Any], Bool, Bool?)] = [
            (["encodedApplicationCertificate": fixture], true, true),
            (["result": ["encodedApplicationCertificate": fixture]], true, true),
            (["encodedApplicationCertificate": "not-base64"], true, false),
            (["encodedApplicationCertificate": "MAMCAQE="], true, false),
            (["encodedApplicationCertificate": fixture,
              "result": ["encodedApplicationCertificate": fixture]], false, nil),
            ([:], false, nil)
        ]
        for (resource, present, readable) in cases {
            let wire = try Wire(["playbackUrls": media, "fairPlayApplicationCertificate": resource])
            let report = try await PrimeDevicePlayback().probe(
                for: title(), material: .feature, deviceID: deviceID, profile: .appleHLSCertificateExperiment
            ) { try await wire.send($0) }
            try require(report.outcome == .resourcesReturned && report.hasFairPlayKeyIDs
                        && report.hasFairPlayCertificate == present && report.certificateDERReadable == readable,
                        "certificate presence, ambiguity and DER readability are distinct")
            try require(!report.diagnostic.contains(fixture) && !report.details.contains(fixture)
                        && !report.diagnostic.contains("skd://") && !report.hasSessionHandoff,
                        "certificate values, key identifiers and fabricated handoff stay out of diagnostics")
        }
    }

    private static func spcDiagnosticAcceptsOnlyTheBoundFeatureContext() async throws {
        // This is a self-signed parser fixture. Real native SPC generation is
        // only measured on a physical tvOS device, never against these bytes.
        let certificate = "MIIBOjCB4AIJAMwtEq1Pap29MAoGCCqGSM49BAMCMCUxIzAhBgNVBAMMGkZhaXJQbGF5UE9DIFBhcnNlciBGaXh0dXJlMB4XDTI2MTEyNzIxMjE1OFoXDTI2MTIwNzIxMjE1OFowJTEjMCEGA1UEAwwaRmFpclBsYXlQT0MgUGFyc2VyIEZpeHR1cmUwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAARFTkys+fb1hUCUWYxPLET/1UvxCnn8B6BASAFcRw8CfwXdO7cKWvtZoGOfcl2VwHTnKlASWQzyj+EaIYHaOcL1MAoGCCqGSM49BAMCA0kAMEYCIQCxuiQy0LSQRPskgkM3kdgokUikRMJx6k41xa8FmiBXFwIhAKGuNrzvbTg6iSlbrC4xoOq6aS7wr+cpBr4V+2+X6Mav"
        let key = "skd://synthetic-feature"
        let selected = title()
        let requestedID = selected.amazonCatalogID!
        func payload(material: String = "Feature", id: String? = nil,
                     keys: [String]? = nil, cert: String? = nil,
                     mediaURL: String = "https://fixture.pv-cdn.net/feature.m3u8?secret=synthetic") -> [String: Any] {
            [
                "returnedTitleRendition": ["titleId": id ?? requestedID, "videoMaterialType": material],
                "fairPlayApplicationCertificate": ["encodedApplicationCertificate": cert ?? certificate],
                "playbackUrls": ["defaultUrlSetId": "selected", "urlSets": [
                    "selected": ["urls": ["manifest": ["url": mediaURL, "fairplayKeyIds": keys ?? [key]]]],
                    "other": ["urls": ["manifest": ["url": "https://fixture.pv-cdn.net/other.m3u8",
                                                   "fairplayKeyIds": ["skd://not-selected"]]]]
                ]]
            ]
        }
        let spy = SPCSpy()
        let valid = try Wire(payload())
        let result = try await PrimeDevicePlayback().probe(
            for: selected, material: .feature, deviceID: deviceID, profile: .appleHLSCertificateExperiment,
            checkSPC: { input in await spy.check(input) }
        ) { try await valid.send($0) }
        let expected = PrimeDevicePlayback.SPCInput(
            certificate: Data(base64Encoded: certificate)!, keyIdentifier: key)
        let received = await spy.inputs
        let requests = await valid.requests
        try require(received == [expected] && requests.count == 1,
                    "only the selected direct certificate and its exact identifier reach the local check")
        try require(result.spcStatus == .generated && result.summary.contains("SPC: erzeugt")
                    && result.diagnostic.contains("spc=generated") && !result.diagnostic.contains(key)
                    && !result.details.contains(certificate) && result.summary.contains("Kein Lizenzabruf."),
                    "only fixed diagnostic status reaches the report")
        let certificates: [([String: Any], Bool)] = [
            (["encodedApplicationCertificate": certificate, "result": ["unrelated": 1]], true),
            (["encodedApplicationCertificate": certificate, "result": NSNull()], true),
            (["result": ["encodedApplicationCertificate": certificate]], false),
            (["encodedApplicationCertificate": certificate, "result": ["encodedApplicationCertificate": certificate]], false),
            (["encodedApplicationCertificate": certificate, "result": "malformed"], false),
            (["encodedApplicationCertificate": certificate, "error": ["errorCode": "fixture"]], false)
        ]
        for (fields, eligible) in certificates {
            var body = payload()
            body["fairPlayApplicationCertificate"] = fields
            let wire = try Wire(body)
            let control = SPCSpy()
            let report = try await PrimeDevicePlayback().probe(for: selected, material: .feature, deviceID: deviceID,
                profile: .appleHLSCertificateExperiment, checkSPC: { input in await control.check(input) }) { try await wire.send($0) }
            let inputs = await control.inputs
            try require(inputs == (eligible ? [expected] : []) &&
                        report.spcStatus == (eligible ? .generated : .resourcesNotConfirmed),
                        "only the single valid direct certificate reaches the SPC check with its selected key")
        }
        var conflictingAliases = selected
        conflictingAliases.amazonIdentifiers?["asin"] = "expected-ASIN"
        var contradictory = payload()
        contradictory["returnedTitleRendition"] = ["videoMaterialType": "Feature", "titleId": requestedID, "asin": "other-ASIN"]
        var notInLibrary = selected
        notInLibrary.inCustomerLibrary = false
        let invalid: [([String: Any], LibraryTitle)] = [
            (payload(material: "Trailer"), selected),
            (payload(id: "different-title"), selected),
            (payload(keys: [key, "skd://another"]), selected),
            (payload(keys: ["skd://" + String(repeating: "a", count: 201)]), selected),
            (payload(cert: "not-a-certificate"), selected),
            (payload(mediaURL: "https://unrelated.example.invalid/feature.m3u8"), selected),
            (payload(), notInLibrary), (contradictory, conflictingAliases)
        ]
        for (body, selection) in invalid {
            let wire = try Wire(body)
            let report = try await PrimeDevicePlayback().probe(
                for: selection, material: .feature, deviceID: deviceID, profile: .appleHLSCertificateExperiment,
                checkSPC: { input in await spy.check(input) }
            ) { try await wire.send($0) }
            try require(report.spcStatus == .resourcesNotConfirmed,
                        "an unconfirmed feature context cannot trigger a native key request")
        }
        let trailer = try Wire(payload(material: "Trailer"))
        let trailerReport = try await PrimeDevicePlayback().probe(
            for: selected, material: .trailer, deviceID: deviceID, profile: .appleHLSExperiment,
            checkSPC: { input in await spy.check(input) }
        ) { try await trailer.send($0) }
        let finalInputs = await spy.inputs
        try require(trailerReport.spcStatus == nil && finalInputs == [expected],
                    "invalid resources and trailer checks never invoke the SPC diagnostic")
    }

    private actor SPCSpy {
        private(set) var inputs: [PrimeDevicePlayback.SPCInput] = []
        func check(_ input: PrimeDevicePlayback.SPCInput) -> PrimeDevicePlayback.SPCStatus {
            inputs.append(input)
            return .generated
        }
    }

    private static func renditionObservations() async throws {
        var selected = title()
        let id = selected.amazonCatalogID!
        selected.amazonIdentifiers?["asin"] = "catalog-ASIN"
        let base: [String: Any] = ["titleId": id, "asin": "catalog-ASIN", "videoMaterialType": "Feature",
                                   "selectedEntitlement": ["entitlementType": "PURCHASE"]]
        let media: [String: Any] = ["defaultUrlSetId": "one", "urlSets": [
            "one": ["urls": ["manifest": ["url": "https://fixture.pv-cdn.net/feature.m3u8"]]]]]
        let variants: [([String: Any], Bool, String)] = [
            ([:], true, "PURCHASE"),
            (["asin": "other-ASIN"], false, "unconfirmed"),
            (["videoMaterialType": "Trailer"], false, "unconfirmed"),
            (["selectedEntitlement": NSNull()], true, "absent"),
            (["selectedEntitlement": ["result": ["entitlementType": "PURCHASE"]]], true, "absent"),
            (["selectedEntitlement": ["entitlementType": "private-new-label"]], true, "unclassified")
        ]
        for (changes, matches, label) in variants {
            let rendition = base.merging(changes) { _, value in value }
            let wire = try Wire(["playbackUrls": media, "returnedTitleRendition": rendition,
                                 "unknownExtension": ["sessionHandoffToken": "private-marker"]])
            let report = try await PrimeDevicePlayback().probe(for: selected, material: .feature, deviceID: deviceID) {
                try await wire.send($0)
            }
            try require(report.responseShape == .legacy && report.renditionMatches == matches
                        && report.renditionEntitlement == label && !report.hasSessionHandoff
                        && !report.diagnostic.contains("private"), "rendition binding, unknown fields and privacy")
        }
    }

    private static func resourceErrorsAndHTTPStatus() async throws {
        let cases: [([String: Any], Int, PrimeDevicePlayback.Report.Outcome)] = [
            (["error": ["errorCode": "PRS.NoRights", "message": "private-message"]], 200, .noRights),
            (["errorsByResource": ["PlaybackUrls": ["errorCode": "PRS.NoRights"]]], 200, .noRights),
            (["errorsByResource": ["AudioVideoUrls": ["errorCode": "synthetic-error"]]], 200, .serviceError),
            (dashBody(), 503, .httpError),
            (["message": "PRS.NoRights is arbitrary response text"], 200, .unrecognizedResponse),
            (dashBody().merging(["error": NSNull()]) { _, new in new }, 200, .resourcesReturned),
            ([:], 200, .unrecognizedResponse)
        ]
        for (body, status, expected) in cases {
            let wire = try Wire(body, status: status)
            let report = try await PrimeDevicePlayback().probe(for: title(), material: .feature, deviceID: deviceID) {
                try await wire.send($0)
            }
            try require(report.outcome == expected && report.httpStatus == status,
                        "service result is separate from HTTP success and arbitrary strings")
            try require(!report.diagnostic.contains("private-message"), "error text is never echoed")
        }
    }

    private static func missingIdentityAndWrongKindMakeNoRequest() async throws {
        let wire = try Wire(dashBody())
        var missingID = title()
        missingID.amazonCatalogID = nil
        let cases: [(LibraryTitle, PrimeDevicePlayback.Material, String)] = [
            (missingID, .trailer, deviceID), (title(kind: .season), .feature, deviceID),
            (title(kind: .series), .trailer, deviceID), (title(), .feature, "not-a-registered-device")
        ]
        for (selection, material, device) in cases {
            do {
                _ = try await PrimeDevicePlayback().probe(for: selection, material: material, deviceID: device) {
                    try await wire.send($0)
                }
                throw CheckFailure(message: "invalid playback selection was accepted")
            } catch PrimeDevicePlayback.Failure.invalidSelection {}
        }
        let requests = await wire.requests
        try require(requests.isEmpty, "invalid selection must not guess an identifier or material")
    }

    private static func rejectsChangedDestinationAndAmbiguousAppleSet() async throws {
        let wire = try Wire(dashBody(), finalURL: URL(string: "https://atv-ps-eu.amazon.de/other-operation")!)
        do {
            _ = try await PrimeDevicePlayback().probe(for: title(), material: .trailer, deviceID: deviceID) {
                try await wire.send($0)
            }
            throw CheckFailure(message: "changed response endpoint accepted")
        } catch PrimeDevicePlayback.Failure.invalidResponse {}

        let ambiguous = try Wire(["vodPlaybackUrls": ["result": ["playbackUrls": ["urlSets": [
            ["urlSetId": "a", "url": "https://media.example.invalid/a.m3u8"],
            ["urlSetId": "b", "url": "https://media.example.invalid/b.m3u8"]
        ]]]]])
        let report = try await PrimeDevicePlayback().probe(for: title(), material: .trailer, deviceID: deviceID) {
            try await ambiguous.send($0)
        }
        try require(report.outcome == .unrecognizedResponse && report.manifestFormat == .none,
                    "ambiguous Apple resources must not select an arbitrary URL")
    }

    private static func trailerContextRequiresBoundPreview() async throws {
        let selected = title()
        let url = "https://fixture.pv-cdn.net/trailer.m3u8?signature=synthetic"
        func body(material: String = "Trailer", returnedID: String? = nil,
                  keys: Any? = nil, mediaURL: String? = nil,
                  defaultID: String = "selected") -> [String: Any] {
            var manifest: [String: Any] = ["url": mediaURL ?? url]
            if let keys { manifest["fairplayKeyIds"] = keys }
            return [
                "returnedTitleRendition": ["titleId": returnedID ?? selected.amazonCatalogID!,
                                           "videoMaterialType": material],
                "playbackUrls": ["defaultUrlSetId": defaultID, "urlSets": [
                    "selected": ["urls": ["manifest": manifest]],
                    "other": ["urls": ["manifest": ["url": "https://fixture.pv-cdn.net/other.m3u8"]]]
                ]]
            ]
        }
        let wire = try Wire(body())
        let result = try await PrimeDevicePlayback().trailerURL(for: selected, deviceID: deviceID) {
            try await wire.send($0)
        }
        try require(result.absoluteString == url, "the preview retains the selected signed HLS URL verbatim")
        let requests = await wire.requests
        let query = URLComponents(url: requests[0].url!, resolvingAgainstBaseURL: false)?.queryItems
        try require(requests.count == 1 && query?.first(where: { $0.name == "videoMaterialType" })?.value == "Trailer",
                    "preview acquisition sends exactly one Trailer resource request")
        let link = "B000000001"
        let gti = "amzn1.dv.gti.00000000-0000-0000-0000-000000000001"
        var navigationTitle = selected
        navigationTitle.amazonCatalogID = link
        navigationTitle.amazonIdentifiers = ["linkAction.titleId": link, "id": gti, "asin": link]
        for (asin, returned, libraryGTI, hasLink, accepted) in [
            (link, link, gti as String?, true, true), (link, gti, gti, true, true),
            (link, gti + "2", gti, true, false), ("B000000002", gti, gti, true, false),
            (link, gti, nil, true, false), ("B000000002", link, gti, true, false),
            (link, gti, gti, false, true), (link, gti + "2", gti, false, false), (link, gti, nil, false, false),
            (link, "B000000002", nil, false, false)
        ] {
            navigationTitle.amazonIdentifiers?["id"] = libraryGTI
            navigationTitle.amazonIdentifiers?["linkAction.titleId"] = hasLink ? link : nil
            var raw = body()
            raw["returnedTitleRendition"] = ["videoMaterialType": "Trailer", "asin": asin, "titleId": returned]
            let input = try Wire(raw)
            do {
                let preview = try await PrimeDevicePlayback().trailerURL(for: navigationTitle, deviceID: deviceID) {
                    try await input.send($0)
                }
                try require(accepted && preview.absoluteString == url, "ambiguous or contradictory trailer accepted")
            } catch PrimeDevicePlayback.Failure.invalidTrailer {
                try require(!accepted, "known navigation and GTI pairing rejected")
            }
        }
        let cases: [([String: Any], PrimeDevicePlayback.Failure)] = [
            (body(material: "Feature"), .invalidTrailer),
            (body(returnedID: "different-title"), .invalidTrailer),
            (body(keys: ["skd://synthetic-protected"]), .protectedTrailer),
            (body(keys: "malformed-key-list"), .protectedTrailer),
            (body(mediaURL: "https://pv-cdn.net.example.invalid/trailer.m3u8"), .invalidTrailer),
            (body(defaultID: "missing"), .invalidTrailer)
        ]
        for (payload, expected) in cases {
            let wire = try Wire(payload)
            do {
                _ = try await PrimeDevicePlayback().trailerURL(for: selected, deviceID: deviceID) {
                    try await wire.send($0)
                }
                throw CheckFailure(message: "unbound or protected preview accepted")
            } catch let failure as PrimeDevicePlayback.Failure {
                try require(failure == expected, "specific preview rejection")
            }
        }
    }

    private static func dashBody() -> [String: Any] {
        ["playbackUrls": ["defaultUrlSetId": "selected", "urlSets": [
            "selected": ["urls": ["manifest": ["url": "https://media.example.invalid/stream.mpd?private=value"]]]
        ]]]
    }

    private static func title(kind: LibraryTitle.Kind = .movie) -> LibraryTitle {
        LibraryTitle(id: LibraryID("fixture-playback"), kind: kind, title: "Synthetic library title",
            originalTitle: nil, releaseYear: nil, edition: nil, synopsis: nil, durationMinutes: nil,
            poster: nil, providerIDs: nil, parentID: nil, number: nil,
            entitlement: .unknown, playbackAvailability: .unknown, inCustomerLibrary: true,
            amazonCatalogID: "fixture-playback+id/=", amazonIdentifiers: ["catalogId": "fixture-playback+id/="])
    }

    private static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw CheckFailure(message: message) }
    }

    private actor Wire {
        private let data: Data
        private let status: Int
        private let finalURL: URL?
        private(set) var requests: [URLRequest] = []

        init(_ body: [String: Any], status: Int = 200, finalURL: URL? = nil) throws {
            data = try JSONSerialization.data(withJSONObject: body)
            self.status = status
            self.finalURL = finalURL
        }

        func send(_ request: URLRequest) throws -> PrimeDeviceHTTPResponse {
            requests.append(request)
            return PrimeDeviceHTTPResponse(data: data, status: status, url: finalURL ?? request.url!)
        }
    }
}
