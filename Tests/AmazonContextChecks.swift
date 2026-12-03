import Foundation

enum AmazonContextChecks {
    private static let selection = AmazonPlaybackSelection(
        title: .gti("fixture-title"), marketplaceID: "fixture-market", profileID: "fixture-profile"
    )
    private static let keyURI = "skd://fixture-key:opaque"
    private static let marker = "fixture-sensitive-value"
    private static let url = "https://video.example.invalid/feature.m3u8?proof=\(marker)"
    // Self-signed public fixture. Used only for DER decoding, not for SPC generation.
    private static let certificate =
        "MIIBOjCB4AIJAMwtEq1Pap29MAoGCCqGSM49BAMCMCUxIzAhBgNVBAMMGkZhaXJQbGF5UE9DIFBhcnNlciBGaXh0dXJlMB4XDTI2MTEyNzIxMjE1OFoXDTI2MTIwNzIxMjE1OFowJTEjMCEGA1UEAwwaRmFpclBsYXlQT0MgUGFyc2VyIEZpeHR1cmUwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAARFTkys+fb1hUCUWYxPLET/1UvxCnn8B6BASAFcRw8CfwXdO7cKWvtZoGOfcl2VwHTnKlASWQzyj+EaIYHaOcL1MAoGCCqGSM49BAMCA0kAMEYCIQCxuiQy0LSQRPskgkM3kdgokUikRMJx6k41xa8FmiBXFwIhAKGuNrzvbTg6iSlbrC4xoOq6aS7wr+cpBr4V+2+X6Mav"

    @MainActor
    static func run() async throws -> Int {
        let valid = try fixture()
        let context = try await provider(valid).playbackContext()
        guard let fps = context.fairPlay, context.manifestURL.absoluteString == url,
              !context.probeManifestBeforePlayback, fps.certificate == Data(base64Encoded: certificate),
              try fps.contentIdentifier(keyURI) == Data("fixture-provider-mapping".utf8),
              (try? fps.contentIdentifier("skd://unrelated")) == nil
        else { throw Failure(code: 20) }

        for directCertificate in [true, false] {
            let legacy = try await provider(try legacyFixture(directCertificate: directCertificate)).playbackContext()
            guard legacy.manifestURL.absoluteString == url,
                  let legacyFPS = legacy.fairPlay,
                  legacyFPS.certificate == Data(base64Encoded: certificate),
                  try legacyFPS.contentIdentifier(keyURI) == Data("fixture-provider-mapping".utf8),
                  (try? legacyFPS.contentIdentifier("skd://unrelated")) == nil
            else { throw Failure(code: 19) }
        }

        let parserCases: [(Data, AmazonContextError)] = [
            (Data("invalid json".utf8), .invalidResponse),
            (Data("{}".utf8), .missingFairPlayVOD),
            (try fixture(error: marker), .resourceRejected),
            (try fixture(selectedID: "unknown"), .ambiguousURLSet),
            (try fixture(selectedID: nil), .ambiguousURLSet),
            (try fixture(manifest: "https://video.example.invalid/manifest.mpd"), .invalidHLSURL),
            (try fixture(manifest: "https://user@video.example.invalid/feature.m3u8"), .invalidHLSURL),
            (try fixture(encodedCertificate: "MAMCAQE="), .invalidCertificate),
            (try fixture(key: "plain-catalog-id"), .missingKeyIdentifiers),
            (try legacyFixture(includeCertificate: false), .invalidCertificate),
            (try legacyFixture(encodedCertificate: "MAMCAQE="), .invalidCertificate),
            (try legacyFixture(mixedCertificate: true), .invalidCertificate),
            (try legacyFixture(includeKeys: false), .missingKeyIdentifiers),
            (try legacyFixture(selectedID: nil), .ambiguousURLSet)
        ]
        for (index, (data, expected)) in parserCases.enumerated() {
            try await rejects(provider(data), as: expected, code: 21 + index)
        }

        let wrongKind = AmazonPlaybackSelection(title: .asin("fixture-title"), marketplaceID: selection.marketplaceID,
                                                profileID: selection.profileID)
        let wrongProfile = AmazonPlaybackSelection(title: selection.title, marketplaceID: selection.marketplaceID,
                                                   profileID: nil)
        let wrongMarket = AmazonPlaybackSelection(title: selection.title, marketplaceID: "other-market",
                                                  profileID: selection.profileID)
        let unknownPurchase = provider(valid, entitlement: .unknown)
        let noAuthorization = AmazonPlaybackContextProvider(selection: selection) { _ in
            throw AmazonContextError.authorizationRequired
        }
        let rejectedSource = AmazonPlaybackContextProvider(selection: selection) { _ in
            throw NSError(domain: marker, code: 123, userInfo: [NSLocalizedDescriptionKey: marker])
        }
        let stateCases: [(AmazonPlaybackContextProvider, AmazonContextError)] = [
            (unknownPurchase, .purchaseNotConfirmed),
            (provider(valid, entitlement: .other), .purchaseNotConfirmed),
            (provider(valid, isFeature: false), .featureNotConfirmed),
            (provider(valid, issuedFor: wrongKind), .selectionMismatch),
            (provider(valid, issuedFor: wrongProfile), .selectionMismatch),
            (provider(valid, issuedFor: wrongMarket), .selectionMismatch),
            (provider(valid, expiresAt: Date(timeIntervalSince1970: 0)), .expired),
            (noAuthorization, .authorizationRequired),
            (rejectedSource, .sourceRejected)
        ]
        for (index, (input, expected)) in stateCases.enumerated() {
            try await rejects(input, as: expected, code: 40 + index)
        }

        let engineCases: [(AmazonPlaybackContextProvider, AmazonContextError)] = [
            (noAuthorization, .authorizationRequired),
            (unknownPurchase, .purchaseNotConfirmed),
            (rejectedSource, .sourceRejected),
            (provider(try fixture(error: marker)), .resourceRejected)
        ]
        let engine = NativeVideoPlayer()
        for (input, expected) in engineCases {
            engine.start(using: input, requiresPresentation: true)
            guard await EngineProbe.waitForIssue(engine), engine.issue?.stage == expected.stage,
                  engine.player.currentItem == nil, engine.presentation == nil
            else { throw Failure(code: 60) }
            let logs = engine.diagnostics.snapshot
            guard logs.contains(where: {
                $0.line.hasSuffix("playback_failed stage=\(expected.stage.rawValue) a=5 b=\(expected.rawValue)")
            }), !logs.contains(where: {
                $0.event == .playbackContextAvailable || $0.event == .assetLoading || $0.line.contains(marker)
            }) else { throw Failure(code: 61) }
        }
        let parityCount = try await resourceParserParity()
        return 3 + parserCases.count + stateCases.count + engineCases.count + parityCount
    }

    /// The diagnostic request receives the very same bytes as the authorized-source fixture.
    /// No credentials, manifest fetch, key request or license transport is used.
    private static func resourceParserParity() async throws -> Int {
        let title = LibraryTitle(id: LibraryID("parity"), kind: .movie, title: "Parser fixture",
                                 originalTitle: nil, releaseYear: nil, edition: nil, synopsis: nil,
                                 durationMinutes: nil, poster: nil, providerIDs: nil, parentID: nil,
                                 number: nil, entitlement: .unknown, playbackAvailability: .unknown,
                                 amazonCatalogID: "fixture-title")
        let nested = try fixture()
        let legacy = try legacyFixture()
        func object(_ data: Data) throws -> [String: Any] {
            guard let result = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw Failure(code: 70)
            }
            return result
        }
        let legacyObject = try object(legacy)
        func replace(_ values: [String: Any]) throws -> Data {
            try JSONSerialization.data(withJSONObject: legacyObject.merging(values) { _, value in value })
        }
        func singleSet(keys: [String]) throws -> Data {
            try replace(["playbackUrls": ["urlSets": ["only": ["urls": ["manifest": [
                "url": url, "fairplayKeyIds": keys
            ]]]]]])
        }

        typealias Outcome = PrimeDevicePlayback.Report.Outcome
        // Expected resource outcome, certificate readability, selected-key usability and context rejection.
        let cases: [(Data, Outcome, Bool?, Bool, AmazonContextError?)] = [
            (legacy, .resourcesReturned, true, true, nil),
            (nested, .resourcesReturned, true, true, nil),
            (try singleSet(keys: [keyURI]), .resourcesReturned, true, true, nil),
            (try singleSet(keys: [keyURI, "other"]), .resourcesReturned, true, false, .missingKeyIdentifiers),
            (try legacyFixture(includeKeys: false), .resourcesReturned, true, false, .missingKeyIdentifiers),
            (try legacyFixture(includeCertificate: false), .resourcesReturned, nil, true, .invalidCertificate),
            (try legacyFixture(mixedCertificate: true), .resourcesReturned, nil, true, .invalidCertificate),
            (try fixture(encodedCertificate: "invalid"), .resourcesReturned, false, true, .invalidCertificate),
            (try legacyFixture(selectedID: nil), .unrecognizedResponse, true, false, .ambiguousURLSet),
            (try fixture(selectedID: nil), .unrecognizedResponse, true, false, .ambiguousURLSet),
            (try replace(["vodPlaybackUrls": try object(nested)["vodPlaybackUrls"]!]),
             .unrecognizedResponse, true, false, .invalidResponse),
            (try replace(["errorsByResource": ["playbackUrls": ["errorCode": "PRS.NoRights"]]]),
             .noRights, true, true, .resourceRejected),
            (try replace(["errorsByResource": ["fairPlayApplicationCertificate": ["errorCode": "other"]]]),
             .serviceError, true, true, .resourceRejected),
            (try replace(["fairPlayApplicationCertificate": ["encodedApplicationCertificate": certificate,
                          "result": ["unrelated": "extension"]]]), .resourcesReturned, true, true, nil),
            (try replace(["returnedTitleRendition": ["videoMaterialType": "Trailer"]]),
             .resourcesReturned, true, true, .featureNotConfirmed),
            (try replace(["returnedTitleRendition": ["titleId": "amzn1.dv.gti.wrong"]]),
             .resourcesReturned, true, true, .selectionMismatch),
            (try replace(["errorsByResource": ["PlaybackUrls": ["errorCode": "PRS.NoRights"]]]),
             .noRights, true, true, .resourceRejected),
            (try replace(["fairPlayApplicationCertificate": ["encodedApplicationCertificate": certificate,
                          "error": ["errorCode": "fixture"]]]), .serviceError, true, true, .resourceRejected)
        ]

        for (index, test) in cases.enumerated() {
            let (bytes, outcome, derReadable, hasKeys, rejection) = test
            let diagnostic = try await PrimeDevicePlayback().probe(for: title, material: .feature,
                deviceID: String(repeating: "a", count: 32), profile: .appleHLSCertificateExperiment) { _ in
                PrimeDeviceHTTPResponse(data: bytes, status: 200, url: PrimeDevicePlayback.endpoint)
            }
            guard diagnostic.outcome == outcome, diagnostic.certificateDERReadable == derReadable,
                  diagnostic.hasFairPlayCertificate == (derReadable != nil), diagnostic.hasFairPlayKeyIDs == hasKeys,
                  diagnostic.manifestFormat == (outcome == .unrecognizedResponse ? .none : .hls)
            else { throw Failure(code: 71 + index) }
            if let rejection {
                try await rejects(provider(bytes), as: rejection, code: 90 + index)
            } else {
                let context = try await provider(bytes).playbackContext()
                guard context.manifestURL.absoluteString == url, let fps = context.fairPlay,
                      fps.certificate == Data(base64Encoded: certificate),
                      try fps.contentIdentifier(keyURI) == Data("fixture-provider-mapping".utf8),
                      (try? fps.contentIdentifier("skd://wrong-origin")) == nil
                else { throw Failure(code: 110 + index) }
            }
        }
        return cases.count
    }

    private static func rejects(_ input: AmazonPlaybackContextProvider, as expected: AmazonContextError, code: Int) async throws {
        do {
            _ = try await input.playbackContext()
        } catch let failure as PlaybackPreparationError {
            if failure.stage == expected.stage, failure.cause as? AmazonContextError == expected { return }
        }
        throw Failure(code: code)
    }

    private static func provider(
        _ data: Data, entitlement: AmazonIssuedVOD.Entitlement = .purchased,
        issuedFor: AmazonPlaybackSelection = selection, isFeature: Bool = true, expiresAt: Date? = nil
    ) -> AmazonPlaybackContextProvider {
        AmazonPlaybackContextProvider(selection: selection) { requested in
            guard requested == selection else { throw AmazonContextError.selectionMismatch }
            return AmazonIssuedVOD(
                selection: issuedFor, entitlement: entitlement, isFeature: isFeature,
                expiresAt: expiresAt, resources: data,
                contentIdentifier: { _ in Data("fixture-provider-mapping".utf8) },
                licenseTransport: UnusedTransport()
            )
        }
    }

    static func fixture(
        manifest: String = url, encodedCertificate: String = certificate, key: String = keyURI,
        selectedID: String? = "protected", error: String? = nil
    ) throws -> Data {
        var urls: [String: Any] = [
            "urlSets": [
                ["urlSetId": "other", "url": "https://video.example.invalid/other.m3u8"],
                ["urlSetId": "protected", "url": manifest, "fairplayKeyIds": [key]]
            ]
        ]
        urls["defaultUrlSetId"] = selectedID
        var vod: [String: Any] = ["result": ["playbackUrls": urls]]
        vod["error"] = error
        return try JSONSerialization.data(withJSONObject: [
            "vodPlaybackUrls": vod,
            "fairPlayApplicationCertificate": ["result": ["encodedApplicationCertificate": encodedCertificate]]
        ])
    }

    private static func legacyFixture(
        includeCertificate: Bool = true, includeKeys: Bool = true, selectedID: String? = "protected",
        directCertificate: Bool = true, encodedCertificate: String = certificate, mixedCertificate: Bool = false
    ) throws -> Data {
        var manifest: [String: Any] = ["url": url]
        if includeKeys { manifest["fairplayKeyIds"] = [keyURI] }
        var urls: [String: Any] = ["urlSets": [
            "other": ["urls": ["manifest": [
                "url": "https://video.example.invalid/other.m3u8",
                "fairplayKeyIds": ["skd://wrong-origin"]
            ]]],
            "protected": ["urls": ["manifest": manifest]]
        ]]
        urls["defaultUrlSetId"] = selectedID
        var root: [String: Any] = ["playbackUrls": urls]
        if includeCertificate {
            var resource: [String: Any] = directCertificate
                ? ["encodedApplicationCertificate": encodedCertificate]
                : ["result": ["encodedApplicationCertificate": encodedCertificate]]
            if mixedCertificate {
                resource["result"] = ["encodedApplicationCertificate": encodedCertificate]
            }
            root["fairPlayApplicationCertificate"] = resource
        }
        return try JSONSerialization.data(withJSONObject: root)
    }

    private struct UnusedTransport: LicenseTransport {
        func license(for spc: Data, contentIdentifier: Data) async throws -> LicenseResponse {
            throw Failure(code: 62)
        }
    }

    private struct Failure: CustomNSError {
        let code: Int
        var errorCode: Int { code }
    }
}
