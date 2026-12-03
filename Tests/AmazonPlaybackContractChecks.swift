import Foundation

@main
@MainActor
struct AmazonPlaybackContractChecks {
    private static let a = selection("title-a")
    private static let b = selection("title-b")
    private static let initial = Fixture("initial")
    private static let second = Fixture("second")

    // The same self-signed parser certificate as AmazonContextChecks.swift.
    // No certificate or license in this test is presented to the CDM.
    private static let certificate =
        "MIIBOjCB4AIJAMwtEq1Pap29MAoGCCqGSM49BAMCMCUxIzAhBgNVBAMMGkZhaXJQbGF5UE9DIFBhcnNlciBGaXh0dXJlMB4XDTI2MTEyNzIxMjE1OFoXDTI2MTIwNzIxMjE1OFowJTEjMCEGA1UEAwwaRmFpclBsYXlQT0MgUGFyc2VyIEZpeHR1cmUwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAARFTkys+fb1hUCUWYxPLET/1UvxCnn8B6BASAFcRw8CfwXdO7cKWvtZoGOfcl2VwHTnKlASWQzyj+EaIYHaOcL1MAoGCCqGSM49BAMCA0kAMEYCIQCxuiQy0LSQRPskgkM3kdgokUikRMJx6k41xa8FmiBXFwIhAKGuNrzvbTg6iSlbrC4xoOq6aS7wr+cpBr4V+2+X6Mav"

    static func main() async {
        let checks: [(String, @MainActor () async throws -> Void)] = [
            ("1 title equality and opaque provenance", correlation),
            ("2 coherent and mixed resource origins", resourceOrigin),
            ("3A one explicit default URL set", singleDefault),
            ("3B multiple URL sets with one matching default", explicitDefault),
            ("3C multiple URL sets without a default", missingDefault),
            ("3D suffixless HLS candidate", suffixlessURL),
            ("3E absent resource key list", missingKeyList),
            ("3F conflicting system identifier", conflictingIdentifier),
            ("3G unsupported certificate", invalidCertificate),
            ("3H returned title differs", wrongTitle),
            ("4 initial and renewal-like transport outcomes", licenseLifecycle),
            ("4 HTTP failure and empty key response stop at the license boundary", invalidLicenseResponses),
            ("4 expired resource stops before asset installation", expiredBeforeInstallation),
            ("4 superseded run rejects a late result and cleans up", supersession),
            ("5 Play joins the preparation already in progress", playJoinsPreparation)
        ]
        var failures = 0
        for (name, check) in checks {
            do {
                try await check()
                print("PASS \(name)")
            } catch let error as CheckFailure {
                failures += 1
                print("FAIL \(name): \(error.reason)")
            } catch {
                failures += 1
                print("FAIL \(name): unexpected error type \(type(of: error))")
            }
        }
        print("\(checks.count - failures)/\(checks.count) Swift contract checks passed")
        if failures > 0 { exit(1) }
    }

    private static func correlation() async throws {
        let payload = try resources([second], defaultID: second.origin, claimedTitle: "title-b", claimedSession: "session-b")
        let transport = MockTransport(session: "session-a", expectedID: initial.identifier)
        try await expectContextError(provider(payload, returned: b, transport: transport), .selectionMismatch)

        // The supplier can label the exact same payload as A. Equality alone cannot attest provenance.
        let context = try await provider(payload, returned: a, transport: transport).playbackContext()
        try require(context.manifestURL.absoluteString == second.manifest, "opaque claims unexpectedly checked")
        let configuration = try unwrap(context.fairPlay)
        try require(try configuration.contentIdentifier(second.key) == initial.identifier, "caller mapping was not passed through")
    }

    private static func resourceOrigin() async throws {
        let original = MockTransport(session: "session-initial", expectedID: initial.identifier)
        let minted = MockTransport(session: "session-second", expectedID: second.identifier)
        let firstPayload = try resources([initial], defaultID: initial.origin)
        let secondPayload = try resources([second], defaultID: second.origin)

        for (payload, fixture, transport) in [(firstPayload, initial, original), (secondPayload, second, minted)] {
            let context = try await provider(payload, mapping: fixture.identifier, transport: transport).playbackContext()
            let fps = try unwrap(context.fairPlay)
            let identifier = try fps.contentIdentifier(fixture.key)
            _ = try await fps.licenseTransport.license(for: Fixture.marker, contentIdentifier: identifier)
            try require(context.manifestURL.absoluteString == fixture.manifest, "wrong selected origin")
            try require(identifier == fixture.identifier, "wrong content identifier origin")
        }
        let originalCalls = await original.calls
        let mintedCalls = await minted.calls
        try require(originalCalls == [.init(session: "session-initial", identifier: initial.identifier)], "original received another origin")
        try require(mintedCalls == [.init(session: "session-second", identifier: second.identifier)], "second received another origin")

        let mixed = try await provider(secondPayload, mapping: second.identifier, transport: original).playbackContext()
        let fps = try unwrap(mixed.fairPlay)
        try require(mixed.manifestURL.absoluteString == second.manifest, "mixed case did not reach the resource boundary")
        try await expectMockError(fps, identifier: fps.contentIdentifier(second.key), .wrongSession)
    }

    private static func singleDefault() async throws {
        try await expectManifest(resources([initial], defaultID: initial.origin), initial.manifest)
    }

    private static func explicitDefault() async throws {
        try await expectManifest(resources([initial, second], defaultID: second.origin), second.manifest)
    }

    private static func missingDefault() async throws {
        try await expectContextError(defaultProvider(resources([initial, second], defaultID: nil)), .ambiguousURLSet)
    }

    private static func suffixlessURL() async throws {
        let fixture = Fixture("extensionless", manifest: "https://media.example.invalid/asset")
        try await expectContextError(defaultProvider(resources([fixture], defaultID: fixture.origin)), .invalidHLSURL)
    }

    private static func missingKeyList() async throws {
        let payload = try resources([initial], defaultID: initial.origin, includeKeys: false)
        try await expectContextError(defaultProvider(payload), .missingKeyIdentifiers)
    }

    private static func conflictingIdentifier() async throws {
        let payload = try resources([initial], defaultID: initial.origin)
        let context = try await defaultProvider(payload).playbackContext()
        let fps = try unwrap(context.fairPlay)
        let other = try FairPlayKeyHandler.keyURI(from: second.key)
        do {
            _ = try fps.contentIdentifier(other)
        } catch let error as PlaybackInputError where error.errorCode == PlaybackInputError.invalidKeyIdentifier.errorCode {
            return
        }
        throw CheckFailure(reason: "conflicting media identifier was not rejected")
    }

    private static func invalidCertificate() async throws {
        let payload = try resources([initial], defaultID: initial.origin, encodedCertificate: "MAMCAQE=")
        try await expectContextError(defaultProvider(payload), .invalidCertificate)
    }

    private static func wrongTitle() async throws {
        let payload = try resources([initial], defaultID: initial.origin)
        try await expectContextError(provider(payload, returned: b, transport: fallbackTransport()), .selectionMismatch)
    }

    private static func licenseLifecycle() async throws {
        let payload = try resources([initial], defaultID: initial.origin)
        let mock = MockTransport(session: "session-initial", expectedID: initial.identifier)
        let expiry = Date.now.addingTimeInterval(1)
        let source = provider(payload, expiresAt: expiry, transport: mock)
        let context = try await source.playbackContext()
        let fps = try unwrap(context.fairPlay)
        let identifier = try fps.contentIdentifier(FairPlayKeyHandler.keyURI(from: initial.key))
        try require(!context.probeManifestBeforePlayback, "unexpected manifest probe")
        await mock.setAllowed(false)
        try await expectMockError(fps, identifier: identifier, .denied) // Initial transport failure.

        await mock.setAllowed(true)
        let first = try await fps.licenseTransport.license(for: Fixture.marker, contentIdentifier: identifier)
        try require(first.httpStatus == 200 && first.ckc == Fixture.marker, "wrong mocked response")

        // Reacquisition from the same source now fails; the already handed-out context
        // has no resource deadline that can stop a direct transport call.
        try await waitUntil { Date.now >= expiry }
        try await expectContextError(source, .expired)
        let renewalLike = try await fps.licenseTransport.license(for: Fixture.marker, contentIdentifier: identifier)
        try require(renewalLike.ckc == Fixture.marker, "asset expiry and mock license lifetime were conflated")

        await mock.setAllowed(false)
        try await expectMockError(fps, identifier: identifier, .denied)
        let calls = await mock.calls
        try require(calls == Array(repeating: .init(session: "session-initial", identifier: identifier), count: 4),
                    "the two-argument transport did not retain the fixture session across calls")
    }

    private static func invalidLicenseResponses() async throws {
        let payload = try resources([initial], defaultID: initial.origin)
        let cases: [(status: Int?, body: Data, expectedError: Int?)] = [
            (200, Fixture.marker, nil),
            (nil, Fixture.marker, nil),
            (401, Fixture.marker, 401),
            (403, Fixture.marker, 403),
            (500, Fixture.marker, 500),
            (200, Data(), PlaybackInputError.emptyLicense.errorCode)
        ]
        for test in cases {
            let transport = MockTransport(
                session: "session-initial", expectedID: initial.identifier,
                response: LicenseResponse(ckc: test.body, httpStatus: test.status)
            )
            let context = try await provider(payload, transport: transport).playbackContext()
            let fps = try unwrap(context.fairPlay)
            let identifier = try fps.contentIdentifier(initial.key)
            do {
                let response = try await fps.licenseTransport.license(for: Fixture.marker, contentIdentifier: identifier)
                try require(test.expectedError == nil, "invalid response reached the player boundary")
                try require(response.ckc == Fixture.marker && response.httpStatus == test.status,
                            "valid response was changed")
            } catch let error as PlaybackInputError {
                try require(error.errorCode == test.expectedError, "incorrect license error")
            }
        }
    }

    private static func expiredBeforeInstallation() async throws {
        let payload = try resources([initial], defaultID: initial.origin)
        let engine = NativeVideoPlayer()
        engine.start(using: provider(payload, expiresAt: .distantPast, transport: fallbackTransport()))
        try await waitUntil { engine.issue != nil }
        try require(engine.issue?.stage == .context, "expiry was not classified at context stage")
        try assertCleanup(engine)
    }

    private static func supersession() async throws {
        let slow = SuspendedProvider()
        let engine = NativeVideoPlayer()
        engine.start(using: slow)
        let oldDiagnostics = engine.diagnostics
        try await waitUntil { await slow.pending }
        let payload = try resources([initial], defaultID: initial.origin)
        engine.start(using: provider(payload, expiresAt: .distantPast, transport: fallbackTransport()))
        try await slow.release()
        try await waitUntil { await slow.resumed && engine.issue != nil }
        // Let the superseded main-actor preparation consume the now-resolved result.
        try await Task.sleep(for: .milliseconds(30))
        let wasCancelled = await slow.wasCancelled
        try require(wasCancelled, "supersession did not cancel the old provider task")
        try require(engine.issue?.stage == .context, "late result replaced the current error")
        try require(!oldDiagnostics.snapshot.contains { $0.event == .playbackContextAvailable || $0.event == .playbackFailed },
                    "late result of superseded run was processed")
        try require(oldDiagnostics.snapshot.last?.event == .playbackStopped, "superseded run was not stopped")
        try assertCleanup(engine)
    }

    private static func playJoinsPreparation() async throws {
        let provider = SuspendedProvider()
        let engine = NativeVideoPlayer()
        engine.prepare(using: provider)
        let diagnostics = engine.diagnostics
        try await waitUntil { await provider.pending }
        try require(engine.isPreparingBeforePlay && engine.presentation == nil && engine.player.rate == 0,
                    "preparation began presentation or playback")

        try require(engine.playPrepared(), "Play did not accept the pending preparation")
        try require(engine.playPrepared(), "repeated Play did not keep the same run")
        try require(engine.diagnostics === diagnostics && !engine.isPreparingBeforePlay,
                    "Play replaced the preparation")

        try await provider.release()
        try await waitUntil { engine.issue != nil }
        let wasCancelled = await provider.wasCancelled
        try require(!wasCancelled, "Play cancelled the provider already preparing this title")
        try require(diagnostics.snapshot.filter { $0.event == .playbackContextRequested }.count == 1,
                    "Play requested another context")
        try assertCleanup(engine)
        try require(!engine.playPrepared(), "failed preparation was still eligible for Play")
    }

    private static func assertCleanup(_ engine: NativeVideoPlayer) throws {
        let events = engine.diagnostics.snapshot.map(\.event)
        try require(engine.player.currentItem == nil && engine.presentation == nil && engine.startupStage == nil,
                    "cleanup left playback state installed")
        try require(events.contains(.playbackFailed) && events.contains(.cleanupStarted) && events.last == .playbackStopped,
                    "cleanup or error markers missing")
        try require(!events.contains(.assetLoading) && !events.contains(.keySessionCreated), "offline case reached platform media")
    }

    private static func waitUntil(_ ready: () async -> Bool) async throws {
        let clock = ContinuousClock()
        let end = clock.now + .seconds(3)
        while clock.now < end {
            if await ready() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw CheckFailure(reason: "timed out waiting for fixture state")
    }

    private static func selection(_ title: String) -> AmazonPlaybackSelection {
        AmazonPlaybackSelection(title: .gti(title), marketplaceID: "fixture-market", profileID: "fixture-profile")
    }

    private static func resources(
        _ fixtures: [Fixture], defaultID: String?, includeKeys: Bool = true,
        encodedCertificate: String? = nil, claimedTitle: String? = nil, claimedSession: String? = nil
    ) throws -> Data {
        var urls: [String: Any] = ["urlSets": fixtures.map { $0.urlSet(includeKeys: includeKeys) }]
        urls["defaultUrlSetId"] = defaultID
        var result: [String: Any] = [
            "vodPlaybackUrls": ["result": ["playbackUrls": urls]],
            "fairPlayApplicationCertificate": ["result": ["encodedApplicationCertificate": encodedCertificate ?? certificate]]
        ]
        result["fixtureTitleClaim"] = claimedTitle
        result["fixtureSessionClaim"] = claimedSession
        return try JSONSerialization.data(withJSONObject: result)
    }

    private static func defaultProvider(_ data: Data) -> AmazonPlaybackContextProvider {
        provider(data, transport: fallbackTransport())
    }

    private static func fallbackTransport() -> MockTransport {
        MockTransport(session: "session-initial", expectedID: initial.identifier)
    }

    private static func provider(
        _ data: Data, returned: AmazonPlaybackSelection? = nil, mapping: Data? = nil,
        expiresAt: Date? = nil, transport: MockTransport
    ) -> AmazonPlaybackContextProvider {
        let issued = AmazonIssuedVOD(
            selection: returned ?? a, entitlement: .purchased, isFeature: true,
            expiresAt: expiresAt, resources: data, contentIdentifier: { [id = mapping ?? initial.identifier] _ in id },
            licenseTransport: transport
        )
        return AmazonPlaybackContextProvider(selection: a) { _ in issued }
    }

    private static func expectManifest(_ data: Data, _ expected: String) async throws {
        let context = try await defaultProvider(data).playbackContext()
        try require(context.manifestURL.absoluteString == expected && context.fairPlay != nil, "context chose the wrong resource")
    }

    private static func expectContextError(_ provider: AmazonPlaybackContextProvider, _ expected: AmazonContextError) async throws {
        do {
            _ = try await provider.playbackContext()
        } catch let failure as PlaybackPreparationError where failure.cause as? AmazonContextError == expected {
            return
        }
        throw CheckFailure(reason: "expected context rejection")
    }

    private static func expectMockError(_ fps: FairPlayConfiguration, identifier: Data, _ expected: MockTransport.Rejection) async throws {
        do {
            _ = try await fps.licenseTransport.license(for: Fixture.marker, contentIdentifier: identifier)
        } catch let failure as MockTransport.Rejection where failure == expected {
            return
        }
        throw CheckFailure(reason: "expected transport rejection")
    }

    private static func unwrap(_ configuration: FairPlayConfiguration?) throws -> FairPlayConfiguration {
        guard let configuration else { throw CheckFailure(reason: "missing FairPlay configuration") }
        return configuration
    }

    private static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw CheckFailure(reason: message) }
    }

    private struct Fixture {
        static let marker = Data("offline marker, not a key message".utf8)
        let origin: String
        let manifest: String
        var key: String { "skd://fixture-\(origin)" }
        var identifier: Data { Data(origin.utf8) }

        init(_ origin: String, manifest: String? = nil) {
            self.origin = origin
            self.manifest = manifest ?? "https://media.example.invalid/\(origin).m3u8"
        }

        func urlSet(includeKeys: Bool) -> [String: Any] {
            var result: [String: Any] = ["urlSetId": origin, "url": manifest]
            if includeKeys { result["fairplayKeyIds"] = [key] }
            return result
        }
    }

    private actor MockTransport: LicenseTransport {
        enum Rejection: Error { case wrongSession, denied, unexpectedMarker }

        struct Call: Equatable {
            let session: String
            let identifier: Data
        }

        private let session: String
        private let expectedID: Data
        private var allowed = true
        private(set) var calls: [Call] = []
        private let response: LicenseResponse

        init(session: String, expectedID: Data, response: LicenseResponse = .init(ckc: Fixture.marker, httpStatus: 200)) {
            self.session = session
            self.expectedID = expectedID
            self.response = response
        }

        func setAllowed(_ allowed: Bool) { self.allowed = allowed }

        func license(for spc: Data, contentIdentifier: Data) async throws -> LicenseResponse {
            calls.append(Call(session: session, identifier: contentIdentifier))
            guard spc == Fixture.marker else { throw Rejection.unexpectedMarker }
            guard contentIdentifier == expectedID else { throw Rejection.wrongSession }
            guard allowed else { throw Rejection.denied }
            return response
        }
    }

    private actor SuspendedProvider: PlaybackContextProvider {
        private var continuation: CheckedContinuation<Void, Never>?
        var pending: Bool { continuation != nil }
        private(set) var resumed = false
        private(set) var wasCancelled = false

        func playbackContext() async throws -> PlaybackContext {
            await withCheckedContinuation { continuation = $0 }
            wasCancelled = Task.isCancelled
            resumed = true
            // Even a regression in the stale-result guard cannot initiate a network request.
            return PlaybackContext(manifestURL: URL(string: "http://media.example.invalid/late")!, fairPlay: nil)
        }

        func release() throws {
            guard let continuation else { throw CheckFailure(reason: "fixture was not suspended") }
            self.continuation = nil
            continuation.resume()
        }
    }

    private struct CheckFailure: Error {
        let reason: String
    }
}
