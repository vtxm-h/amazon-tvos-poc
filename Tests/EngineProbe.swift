import AVFoundation
import Foundation

@main
struct EngineProbe {
    @MainActor
    static func main() async {
        let mode = CommandLine.arguments.dropFirst().first ?? "unit"
        switch mode {
        case "unit":
            do {
                try checkUnits()
                try await checkStartupFailureAndRetry()
                print("PASS 8 lokale Swift-Prüfungen")
                let amazonCount = try await AmazonContextChecks.run()
                print("PASS \(amazonCount) Amazon-Adapterprüfungen mit isolierten Testdaten")
                try await TitlePlaybackSessionChecks.run()
                try await AmazonServiceClientChecks.run()
            } catch {
                print("FAIL lokale Swift-Prüfung \((error as NSError).code)")
                exit(1)
            }
        case "clear", "fps":
            guard let provider = AxinomTestContext(rawValue: mode), await probe(provider) else { exit(1) }
        case "fps-switch":
            guard await probeTitleSwitch() else { exit(1) }
        case "library-fps":
            guard await probeLibraryPlayback() else { exit(1) }
        default:
            print("Aufruf: engine-probe unit|clear|fps|fps-switch|library-fps")
            exit(2)
        }
    }

    private static func checkUnits() throws {
        guard !AxinomLibraryFixture.isEnabled else { throw CheckFailure(code: 8) }

        let skd = try FairPlayKeyHandler.keyURI(from: "skd://asset-id:vector")
        let identifier = try AxinomTestContext.identifier(skd)
        let invalidSKD = try? FairPlayKeyHandler.keyURI(from: "https://example.invalid/asset")
        guard identifier == Data("asset-id:vector".utf8), invalidSKD == nil else { throw CheckFailure(code: 1) }

        let token = try AxinomTestContext.token(in: Data("X-AxDRM-Message header: abc.test.xyz\n".utf8))
        let invalidToken = try? AxinomTestContext.token(in: Data("X-AxDRM-Message header: abc test xyz".utf8))
        guard token == "abc.test.xyz", invalidToken == nil else { throw CheckFailure(code: 2) }

        guard PlaybackHTTP.isHTTPS(URL(string: "https://example.invalid")!),
              !PlaybackHTTP.isHTTPS(URL(string: "https://user@example.invalid")!),
              !PlaybackHTTP.isHTTPS(URL(string: "http://example.invalid")!)
        else { throw CheckFailure(code: 3) }

        var progress = PlaybackProgress()
        let samples = [0.0, 0.5, 25.0, 25.5, 26.0, 26.5, 27.0, 27.5].compactMap { progress.sample($0) }
        progress.reset()
        guard samples == [2.0], progress.sample(.infinity) == nil,
              progress.sample(29.0) == nil, progress.sample(32.0) == nil
        else { throw CheckFailure(code: 4) }

        let diagnostics = PlaybackDiagnostics()
        diagnostics.failure(
            NSError(domain: NSURLErrorDomain, code: -1009, userInfo: [NSLocalizedDescriptionKey: "fixture-private-URL"]),
            at: .license
        )
        guard let line = diagnostics.snapshot.first?.line,
              line.hasSuffix("playback_failed stage=license a=2 b=-1009"),
              !line.contains("fixture-private-URL")
        else { throw CheckFailure(code: 5) }
    }

    @MainActor
    private static func checkStartupFailureAndRetry() async throws {
        let engine = NativeVideoPlayer(startupLimit: .milliseconds(200))
        engine.start(using: FailingContext.timeout)
        guard await waitForIssue(engine), engine.issue?.timedOut == true, engine.issue?.stage == .context,
              engine.startupStage == nil, engine.player.currentItem == nil,
              engine.diagnostics.snapshot.last?.event == .playbackStopped
        else { throw CheckFailure(code: 6) }

        engine.start(using: FailingContext.manifest)
        guard await waitForIssue(engine), engine.issue?.timedOut == false, engine.issue?.stage == .manifest,
              engine.startupStage == nil, engine.player.currentItem == nil,
              engine.diagnostics.snapshot.contains(where: { $0.event == .playbackFailed && $0.stage == .manifest }),
              !engine.diagnostics.snapshot.contains(where: { $0.event == .startupTimedOut })
        else { throw CheckFailure(code: 7) }
    }

    @MainActor
    static func waitForIssue(_ engine: NativeVideoPlayer) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(3)
        while engine.issue == nil, clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        return engine.issue != nil
    }

    private enum FailingContext: PlaybackContextProvider {
        case timeout, manifest

        func playbackContext() async throws -> PlaybackContext {
            switch self {
            case .timeout: try await Task.sleep(for: .seconds(60))
            case .manifest: break
            }
            throw PlaybackPreparationError(stage: .manifest, cause: URLError(.cannotConnectToHost))
        }
    }

    @MainActor
    private static func probe(_ provider: AxinomTestContext) async -> Bool {
        let engine = NativeVideoPlayer()
        let layer = AVPlayerLayer(player: engine.player)
        // The CLI has no display surface. It exercises the same media engine and stays silent.
        engine.player.isMuted = true
        print("macOS CLT probe mode=\(provider.rawValue) output=muted-headless")
        engine.start(using: provider)
        defer {
            layer.player = nil
            engine.stop()
            for event in engine.diagnostics.snapshot { print(event.line) }
        }
        guard await waitForProgress(engine, after: 0, seconds: 30) else {
            print("FAIL macOS engine timeline")
            return false
        }
        let didBecomeDisplayable = layer.isReadyForDisplay
        if didBecomeDisplayable, let item = engine.player.currentItem { engine.frameBecameDisplayable(for: item) }
        let keyAccepted = engine.diagnostics.snapshot.contains { $0.event == .contentKeyAccepted }
        print("PASS macOS engine timeline; key_accepted=\(keyAccepted) layer_ready=\(didBecomeDisplayable)")

        engine.player.pause()
        let pausedAt = engine.player.currentTime().seconds
        try? await Task.sleep(for: .seconds(1))
        let pauseHeld = abs(engine.player.currentTime().seconds - pausedAt) < 0.15
        let target = 30.0
        let landed = await engine.player.seek(
            to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero
        )
        let seekWorked = landed && abs(engine.player.currentTime().seconds - target) < 0.5
        let lastID = engine.diagnostics.snapshot.last?.id ?? 0
        engine.player.play()
        let resumed = await waitForProgress(engine, after: lastID, seconds: 15)
        print("macOS pause=\(pauseHeld) seek=\(seekWorked) resume=\(resumed)")
        return pauseHeld && seekWorked && resumed && (provider != .fairPlay || keyAccepted)
    }

    @MainActor
    private static func probeLibraryPlayback() async -> Bool {
        let library = AxinomLibraryFixture(repository: LocalLibraryRepository(fileURL:
            URL(fileURLWithPath: "App/Library/Resources/DemoLibrary.json")))
        guard let catalog = try? await library.load() else { return false }
        let engine = NativeVideoPlayer()
        engine.player.isMuted = true
        let layer = AVPlayerLayer(player: engine.player)
        defer { layer.player = nil; engine.stop() }
        let sessions = AxinomLibraryFixture.playbackSession()
        for id in [AxinomLibraryFixture.protectedTitle, AxinomLibraryFixture.secondTitle] {
            guard let selection = catalog.playbackSelection(for: id) else { return false }
            let provider = sessions.select(selection)
            engine.start(using: provider)
            let progressed = await waitForProgress(engine, after: 0, seconds: 45)
            let displayable = layer.isReadyForDisplay
            if displayable, let item = engine.player.currentItem { engine.frameBecameDisplayable(for: item) }
            engine.stop()
            provider.close()
            let events = engine.diagnostics.snapshot
            for event in events { print(event.line) }
            let accepted = events.contains { $0.event == .contentKeyAccepted }
            print("library_title=\(id.rawValue) ckc_accepted=\(accepted) layer_ready=\(displayable) progressing=\(progressed)")
            guard progressed, displayable, accepted,
                  engine.player.currentItem == nil, events.last?.event == .playbackStopped else { return false }
        }
        return true
    }

    @MainActor
    private static func probeTitleSwitch() async -> Bool {
        let engine = NativeVideoPlayer()
        let sessions = AxinomTestContext.titlePlaybackSession()
        engine.player.isMuted = true
        defer {
            sessions.close()
            engine.stop()
        }
        for variant in [AxinomTestContext.fairPlay, .fairPlayTransportStream] {
            engine.start(using: sessions.select(variant))
            let progressing = await waitForProgress(engine, after: 0, seconds: 45)
            let events = engine.diagnostics.snapshot
            let accepted = events.contains { $0.event == .contentKeyAccepted }
            let http200 = events.contains { $0.event == .licenseRequestCompleted && $0.first == 200 }
            for event in events { print(event.line) }
            print("Axinom variant=\(variant.rawValue) http_200=\(http200) key_accepted=\(accepted) progressing=\(progressing)")
            guard progressing, accepted, http200 else { return false }
        }
        return true
    }

    @MainActor
    private static func waitForProgress(_ engine: NativeVideoPlayer, after id: Int, seconds: Int) async -> Bool {
        let clock = ContinuousClock()
        let end = clock.now + .seconds(seconds)
        while clock.now < end {
            let entries = engine.diagnostics.snapshot.filter { $0.id > id }
            if entries.contains(where: { $0.event == .playbackProgressing }) { return true }
            if entries.contains(where: { $0.event == .playbackFailed }) { return false }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    private struct CheckFailure: CustomNSError {
        let code: Int
        var errorCode: Int { code }
    }
}
