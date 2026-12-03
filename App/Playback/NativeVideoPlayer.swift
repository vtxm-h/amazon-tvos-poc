import AVFoundation
import Combine
import Foundation

struct PlaybackPresentation: Equatable, Identifiable {
    let id: UUID
}

struct PlaybackIssue {
    let stage: PlaybackStage
    let timedOut: Bool
}

@MainActor
final class NativeVideoPlayer: ObservableObject {
    private(set) var player = AVPlayer()
    @Published private(set) var diagnostics = PlaybackDiagnostics()
    @Published private(set) var presentation: PlaybackPresentation?
    @Published private(set) var startupStage: PlaybackStage?
    @Published private(set) var issue: PlaybackIssue?

    private let startupLimit: Duration
    private var runID = UUID()
    private var requiresPresentation = false
    private var playbackRequested = false
    private var didPreroll = false
    private var asset: AVURLAsset?
    private var keySession: AVContentKeySession?
    private var keyHandler: FairPlayKeyHandler?
    private var preparation: Task<Void, Never>?
    private var validateForPlayback: (@Sendable () async throws -> Void)?
    private var startupDeadline: Task<Void, Never>?
    private var observations: [NSKeyValueObservation] = []
    private var notifications: [NSObjectProtocol] = []
    private var timeObserver: Any?
    private var hasDisplayFrame = false
    private var lastDimensions = CGSize.zero
    private var lastVideoFormat: Int?
    private var lastAudioFormat: (Int, Int)?
    private var formatSample: Task<Void, Never>?
    private var lastTimeStatus: AVPlayer.TimeControlStatus?
    private var lastRate: Float = 0
    private var hasEnteredPlaying = false
    private var playbackBegan = false
    private var progress = PlaybackProgress()

    init(startupLimit: Duration = .seconds(45)) {
        self.startupLimit = startupLimit
    }

    func start(using provider: any PlaybackContextProvider, requiresPresentation: Bool = false) {
        begin(using: provider, requiresPresentation: requiresPresentation, playbackRequested: true)
    }

    func prepare(using provider: any PlaybackContextProvider) {
        begin(using: provider, requiresPresentation: true, playbackRequested: false)
    }

    var isPreparingBeforePlay: Bool {
        !playbackRequested && startupStage != nil
    }

    @discardableResult
    func playPrepared() -> Bool {
        guard startupStage != nil || player.currentItem != nil else { return false }
        guard !playbackRequested else { return true }
        playbackRequested = true
        watchStartupDeadline(id: runID)
        if player.currentItem?.status == .readyToPlay {
            presentOrStartPlayback(id: runID)
        }
        return true
    }

    private func begin(
        using provider: any PlaybackContextProvider, requiresPresentation: Bool, playbackRequested: Bool
    ) {
        stop()
        if player.status == .failed { player = AVPlayer() }
        let id = runID
        let diagnostics = PlaybackDiagnostics()
        self.diagnostics = diagnostics
        self.requiresPresentation = requiresPresentation
        self.playbackRequested = playbackRequested
        issue = nil
        startupStage = .context
        diagnostics.record(.playbackSelected)
        watchStartupDeadline(id: id)
        preparation = Task { [weak self] in
            var stage = PlaybackStage.context
            do {
                diagnostics.record(.playbackContextRequested)
                let context = try await provider.playbackContext()
                try Task.checkCancellation()
                guard self?.runID == id else { return }
                diagnostics.record(.playbackContextAvailable)
                stage = .manifest
                guard PlaybackHTTP.isHTTPS(context.manifestURL) else { throw PlaybackInputError.invalidURL }
                if context.probeManifestBeforePlayback {
                    self?.startupStage = .manifest
                    diagnostics.record(.manifestLoading, stage: .manifest)
                    let status = try await Self.probeManifest(context.manifestURL)
                    try Task.checkCancellation()
                    diagnostics.record(.manifestLoaded, stage: .manifest, status)
                }
                try Task.checkCancellation()
                guard let self, self.runID == id else { return }
                self.preparation = nil
                self.install(context, id: id)
            } catch {
                guard !Task.isCancelled, let self, self.runID == id else { return }
                let failure = error as? PlaybackPreparationError
                self.fail(failure?.cause ?? error, at: failure?.stage ?? stage)
            }
        }
    }

    private func watchStartupDeadline(id: UUID) {
        startupDeadline?.cancel()
        startupDeadline = Task { [weak self, startupLimit] in
            do { try await Task.sleep(for: startupLimit) }
            catch { return }
            guard let self, self.runID == id, let stage = self.startupStage else { return }
            self.diagnostics.record(
                .startupTimedOut, stage: stage, self.player.currentItem?.status.rawValue,
                self.player.timeControlStatus.rawValue
            )
            self.issue = PlaybackIssue(stage: stage, timedOut: true)
            self.stop()
        }
    }

    private func finishStartup() {
        startupDeadline?.cancel()
        startupDeadline = nil
        startupStage = nil
    }

    private func fail(_ error: any Error, at stage: PlaybackStage) {
        let keyStages: Set<PlaybackStage> = [.keyIdentifier, .spc, .license, .ckc]
        let keyResult = startupStage == nil ? nil : diagnostics.snapshot.last {
            $0.event == .contentKeyAccepted || ($0.event == .playbackFailed && $0.stage.map(keyStages.contains) == true)
        }
        let visibleStage = keyResult?.event == .playbackFailed ? (keyResult?.stage ?? stage) : stage
        diagnostics.failure(error, at: stage)
        issue = PlaybackIssue(stage: visibleStage, timedOut: false)
        stop()
    }

    static func probeManifest(_ url: URL) async throws -> Int {
        let (manifest, status) = try await PlaybackHTTP.fetch(URLRequest(url: url))
        guard manifest.starts(with: "#EXTM3U\n".utf8) || manifest.starts(with: "#EXTM3U\r\n".utf8) else {
            throw PlaybackInputError.invalidManifest
        }
        return status
    }

    private func install(_ context: PlaybackContext, id: UUID) {
        #if os(tvOS) && targetEnvironment(simulator)
        // The tvOS Simulator raises an Objective-C exception when initializing an FPS key session.
        if context.fairPlay != nil {
            diagnostics.record(.fairPlayUnavailable, stage: .keySession)
            finishStartup()
            return
        }
        #endif
        validateForPlayback = context.validateForPlayback
        startupStage = .item
        diagnostics.record(.assetLoading, stage: .item)
        let asset = AVURLAsset(url: context.manifestURL)
        self.asset = asset
        if let configuration = context.fairPlay {
            let handler = FairPlayKeyHandler(configuration: configuration, diagnostics: diagnostics)
            let session = AVContentKeySession(keySystem: .fairPlayStreaming)
            session.setDelegate(handler, queue: handler.queue)
            session.addContentKeyRecipient(asset)
            keyHandler = handler
            keySession = session
            diagnostics.record(.keySessionCreated, stage: .keySession)
        }
        let item = AVPlayerItem(asset: asset)
        watch(item, id: id)
        player.replaceCurrentItem(with: item)
    }

    func presentationDidAppear(id: UUID) {
        guard runID == id, startupStage == .presentation else { return }
        diagnostics.record(.playerPresented, stage: .presentation)
        requestPlaybackStart()
    }

    func presentationDidDisappear(id: UUID) {
        guard id == runID else { return }
        stop()
    }

    private func presentOrStartPlayback(id: UUID) {
        if requiresPresentation {
            startupStage = .presentation
            diagnostics.record(.presentationRequested, stage: .presentation)
            presentation = PlaybackPresentation(id: id)
        } else {
            requestPlaybackStart()
        }
    }

    private func prerollIfReady() {
        guard !playbackRequested, !didPreroll, keySession != nil,
              player.status == .readyToPlay, player.currentItem?.status == .readyToPlay,
              player.rate == 0 else { return }
        didPreroll = true
        player.preroll(atRate: 1, completionHandler: nil)
    }

    private func requestPlaybackStart() {
        guard player.currentItem?.status == .readyToPlay else { return }
        startupStage = .autoplay
        guard let validateForPlayback else {
            playCurrentItem()
            return
        }
        let id = runID
        preparation = Task { [weak self] in
            do {
                try await validateForPlayback()
                try Task.checkCancellation()
                guard let self, self.runID == id else { return }
                self.preparation = nil
                self.playCurrentItem()
            } catch {
                guard !Task.isCancelled, let self, self.runID == id else { return }
                self.fail(error, at: .context)
            }
        }
    }

    private func playCurrentItem() {
        diagnostics.record(.playbackStartRequested, stage: .autoplay, player.timeControlStatus.rawValue)
        player.play()
    }

    func stop() {
        let wasActive = startupStage != nil || player.currentItem != nil
        if wasActive { diagnostics.record(.cleanupStarted) }
        runID = UUID()
        finishStartup()
        preparation?.cancel()
        preparation = nil
        validateForPlayback = nil
        formatSample?.cancel()
        formatSample = nil
        observations.removeAll()
        for observer in notifications { NotificationCenter.default.removeObserver(observer) }
        notifications.removeAll()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        keyHandler?.close()
        if didPreroll { player.cancelPendingPrerolls() }
        player.pause()
        player.replaceCurrentItem(with: nil)
        if let asset { keySession?.removeContentKeyRecipient(asset) }
        keySession?.expire()
        keySession?.setDelegate(nil, queue: nil)
        keySession = nil
        keyHandler = nil
        asset = nil
        presentation = nil
        hasDisplayFrame = false
        lastDimensions = .zero
        lastVideoFormat = nil
        lastAudioFormat = nil
        lastTimeStatus = nil
        lastRate = 0
        hasEnteredPlaying = false
        playbackBegan = false
        playbackRequested = false
        didPreroll = false
        progress.reset()
        if wasActive {
            diagnostics.record(.cleanupCompleted)
            diagnostics.record(.playbackStopped)
        }
    }

    func frameBecameDisplayable(for item: AVPlayerItem) {
        guard item === player.currentItem, !hasDisplayFrame else { return }
        hasDisplayFrame = true
        diagnostics.record(.firstFrameDisplayable)
    }

    private func watch(_ item: AVPlayerItem, id: UUID) {
        observations = [
            item.observe(\.status, options: [.initial, .new]) { [weak self, weak item] observed, change in
                let status = change.newValue ?? observed.status
                Task { @MainActor in
                    if let item { self?.itemStatus(status, item: item, id: id) }
                }
            },
            player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, change in
                let status = change.newValue ?? player.timeControlStatus
                let reason = player.reasonForWaitingToPlay
                Task { @MainActor in self?.timeStatus(status, waitingReason: reason, id: id) }
            },
            player.observe(\.status, options: [.initial, .new]) { [weak self] player, change in
                let status = change.newValue ?? player.status
                Task { @MainActor in
                    guard let self, self.runID == id else { return }
                    if status == .failed {
                        self.fail(player.error ?? PlaybackInputError.mediaFailed, at: .player)
                    } else if status == .readyToPlay {
                        self.prerollIfReady()
                    }
                }
            },
            item.observe(\.presentationSize, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.videoDimensions(id: id) }
            }
        ]
        let rateObserver = NotificationCenter.default.addObserver(
            forName: AVPlayer.rateDidChangeNotification, object: player, queue: .main
        ) { [weak self, weak player] notification in
            guard let player else { return }
            let rate = player.rate
            let reason = notification.userInfo?[AVPlayer.rateDidChangeReasonKey] as? AVPlayer.RateDidChangeReason
            Task { @MainActor in self?.rateChanged(rate, reason: reason, id: id) }
        }
        notifications.append(rateObserver)
        watch(item, AVPlayerItem.timeJumpedNotification, id: id) { engine in
            engine.progress.reset()
            engine.diagnostics.record(.playbackPositionJumped, stage: nil, engine.positionMilliseconds())
        }
        watch(item, AVPlayerItem.playbackStalledNotification, id: id) { $0.diagnostics.record(.playbackStalled) }
        watch(item, AVPlayerItem.didPlayToEndTimeNotification, id: id) {
            $0.finishStartup()
            $0.diagnostics.record(.playbackEnded)
        }
        watch(item, AVPlayerItem.failedToPlayToEndTimeNotification, id: id) { engine in
            engine.fail(engine.player.currentItem?.error ?? PlaybackInputError.mediaFailed, at: .player)
        }
        watch(item, AVPlayerItem.mediaSelectionDidChangeNotification, id: id) { $0.sampleMediaFormats(id: id) }
        let step = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: step, queue: .main) { [weak self] time in
            Task { @MainActor in self?.timeSample(time.seconds, id: id) }
        }
    }

    private func watch(
        _ item: AVPlayerItem, _ name: Notification.Name, id: UUID,
        action: @escaping @MainActor @Sendable (NativeVideoPlayer) -> Void
    ) {
        let token = NotificationCenter.default.addObserver(forName: name, object: item, queue: nil) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.runID == id else { return }
                action(self)
            }
        }
        notifications.append(token)
    }

    private func itemStatus(_ status: AVPlayerItem.Status, item: AVPlayerItem, id: UUID) {
        guard runID == id, player.currentItem === item else { return }
        diagnostics.record(.itemStatusChanged, stage: .item, status.rawValue)
        switch status {
        case .readyToPlay:
            diagnostics.record(.playerReady, stage: .item, Self.milliseconds(item.duration.seconds))
            videoDimensions(id: id)
            sampleMediaFormats(id: id)
            guard startupStage == .item else { return }
            if playbackRequested {
                presentOrStartPlayback(id: id)
            } else {
                finishStartup()
                prerollIfReady()
            }
        case .failed:
            fail(item.error ?? PlaybackInputError.mediaFailed, at: startupStage == nil ? .player : .item)
        default: break
        }
    }

    private func timeStatus(_ status: AVPlayer.TimeControlStatus, waitingReason: AVPlayer.WaitingReason?, id: UUID) {
        guard runID == id else { return }
        guard status != lastTimeStatus else { return }
        lastTimeStatus = status
        diagnostics.record(.timeControlStatusChanged, stage: nil, status.rawValue)
        if status != .playing { progress.reset() }
        switch status {
        case .playing:
            hasEnteredPlaying = true
            diagnostics.record(.playbackPlaying, stage: nil, positionMilliseconds())
            sampleMediaFormats(id: id)
        case .paused: diagnostics.record(.playbackPaused, stage: nil, positionMilliseconds())
        case .waitingToPlayAtSpecifiedRate:
            let reasonCode: Int
            switch waitingReason {
            case .toMinimizeStalls: reasonCode = 1
            case .evaluatingBufferingRate: reasonCode = 2
            case .noItemToPlay: reasonCode = 3
            default: reasonCode = 0
            }
            diagnostics.record(.playbackWaiting, stage: nil, positionMilliseconds(), reasonCode)
        @unknown default: break
        }
    }

    private func rateChanged(_ rate: Float, reason: AVPlayer.RateDidChangeReason?, id: UUID) {
        guard runID == id, rate.isFinite, abs(rate) < 1_000 else { return }
        let reasonCode: Int
        switch reason {
        case .setRateCalled: reasonCode = 1
        case .setRateFailed: reasonCode = 2
        case .audioSessionInterrupted: reasonCode = 3
        case .appBackgrounded: reasonCode = 4
        default: reasonCode = 0
        }
        diagnostics.record(.playbackRateChanged, stage: nil, Int((rate * 1000).rounded()), reasonCode)
        if reason == .setRateCalled, rate == 0, lastRate != 0 {
            diagnostics.record(.pauseCommandObserved, stage: nil, positionMilliseconds())
            if startupStage == .autoplay, hasEnteredPlaying { finishStartup() }
        }
        lastRate = rate
    }

    private func timeSample(_ seconds: Double, id: UUID) {
        guard runID == id, player.timeControlStatus == .playing else { return }
        if !playbackBegan, progress.isAdvancing(to: seconds) {
            playbackBegan = true
            diagnostics.record(.playbackBegan, stage: nil, Self.milliseconds(seconds))
            finishStartup()
        }
        if let duration = progress.sample(seconds) {
            diagnostics.record(.playbackProgressing, stage: nil, Self.milliseconds(seconds), Self.milliseconds(duration))
            sampleMediaFormats(id: id)
        }
    }

    private func videoDimensions(id: UUID) {
        guard runID == id, let size = player.currentItem?.presentationSize,
              size.width > 0, size.height > 0, size != lastDimensions else { return }
        lastDimensions = size
        diagnostics.record(.videoDimensions, stage: nil, Int(size.width), Int(size.height))
        sampleMediaFormats(id: id)
    }

    private func sampleMediaFormats(id: UUID) {
        guard let item = player.currentItem else { return }
        formatSample?.cancel()
        let tracks = item.tracks.filter(\.isEnabled).compactMap(\.assetTrack)
        formatSample = Task { [weak self] in
            for track in tracks where track.mediaType == .audio || track.mediaType == .video {
                guard let formats = try? await track.load(.formatDescriptions), let format = formats.first else {
                    continue
                }
                guard let self, !Task.isCancelled, self.runID == id else { return }
                self.recordFormat(format, mediaType: track.mediaType)
            }
        }
    }

    private func recordFormat(_ format: CMFormatDescription, mediaType: AVMediaType) {
        if mediaType == .video {
            let codec = Int(CMFormatDescriptionGetMediaSubType(format))
            guard codec != lastVideoFormat else { return }
            lastVideoFormat = codec
            diagnostics.record(.videoFormatObserved, stage: nil, codec)
        } else if let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee {
            let audio = (Int(description.mFormatID), Int(description.mChannelsPerFrame))
            guard lastAudioFormat.map({ $0 == audio }) != true else { return }
            lastAudioFormat = audio
            diagnostics.record(.audioTrackObserved, stage: nil, audio.0, audio.1)
        }
    }

    private func positionMilliseconds() -> Int? { Self.milliseconds(player.currentTime().seconds) }

    private static func milliseconds(_ seconds: Double) -> Int? {
        guard seconds.isFinite, seconds >= 0, seconds < 1_000_000_000 else { return nil }
        return Int((seconds * 1000).rounded())
    }
}

struct PlaybackProgress {
    private var previous: Double?
    private var start: Double?
    private var reported = false

    mutating func reset() { self = Self() }

    func isAdvancing(to time: Double) -> Bool {
        guard time.isFinite, let previous else { return false }
        return time > previous && time - previous <= 1.25
    }

    mutating func sample(_ time: Double) -> Double? {
        guard time.isFinite, time >= 0 else { return nil }
        if let previous, time == previous { return nil }
        if let previous, time < previous || time - previous > 1.25 { reset() }
        if start == nil { start = time }
        previous = time
        guard let start, !reported, time - start >= 2 else { return nil }
        reported = true
        return time - start
    }
}
