import Foundation
import OSLog

enum PlaybackEvent: String, Sendable {
    case playbackSelected = "playback_selected"
    case playbackContextRequested = "playback_context_requested"
    case playbackContextAvailable = "playback_context_available"
    case manifestLoading = "manifest_loading"
    case manifestLoaded = "manifest_loaded"
    case assetLoading = "asset_loading"
    case fairPlayUnavailable = "fairplay_unavailable"
    case keySessionCreated = "key_session_created"
    case keyRequested = "key_requested"
    case keyIdentifierObserved = "key_identifier_observed"
    case keyRenewalRequested = "key_renewal_requested"
    case keyRequestGenerated = "key_request_generated"
    case licenseRequestCompleted = "license_request_completed"
    case contentKeyAccepted = "content_key_accepted"
    case itemStatusChanged = "item_status_changed"
    case playerReady = "player_ready"
    case presentationRequested = "presentation_requested"
    case playerPresented = "player_presented"
    case firstFrameDisplayable = "first_frame_displayable"
    case playbackStartRequested = "playback_start_requested"
    case playbackBegan = "playback_began"
    case timeControlStatusChanged = "time_control_status_changed"
    case playbackRateChanged = "playback_rate_changed"
    case pauseCommandObserved = "pause_command_observed"
    case playbackPlaying = "playback_playing"
    case playbackWaiting = "playback_waiting"
    case playbackPaused = "playback_paused"
    case playbackProgressing = "playback_progressing"
    case playbackPositionJumped = "playback_position_jumped"
    case playbackStalled = "playback_stalled"
    case playbackEnded = "playback_ended"
    case cleanupStarted = "cleanup_started"
    case cleanupCompleted = "cleanup_completed"
    case playbackStopped = "playback_stopped"
    case startupTimedOut = "startup_timed_out"
    case playbackFailed = "playback_failed"
    case videoDimensions = "video_dimensions"
    case videoFormatObserved = "video_format_observed"
    case audioTrackObserved = "audio_track_observed"
}

enum PlaybackStage: String, Sendable {
    case amazonAccount, amazonPurchase
    case context, manifest, certificate, keySession, keyIdentifier, spc, license, ckc
    case item, presentation, autoplay, player
}

struct PlaybackDiagnostic: Identifiable, Sendable {
    let id: Int
    let elapsedMs: Int
    let event: PlaybackEvent
    let stage: PlaybackStage?
    let first: Int?
    let second: Int?

    var line: String {
        [
            "t_ms=\(elapsedMs)", event.rawValue,
            stage.map { "stage=\($0.rawValue)" },
            first.map { "a=\($0)" }, second.map { "b=\($0)" }
        ].compactMap { $0 }.joined(separator: " ")
    }
}

final class PlaybackDiagnostics: @unchecked Sendable {
    private let logger = Logger(subsystem: "org.playbacklab.FairPlayPOC", category: "experiment")
    private let lock = NSLock()
    private let start = DispatchTime.now().uptimeNanoseconds
    private var entries: [PlaybackDiagnostic] = []
    private var sequence = 0

    var snapshot: [PlaybackDiagnostic] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }

    func record(
        _ event: PlaybackEvent,
        stage: PlaybackStage? = nil,
        _ first: Int? = nil,
        _ second: Int? = nil
    ) {
        lock.lock()
        sequence += 1
        let elapsedMs = Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        let entry = PlaybackDiagnostic(
            id: sequence, elapsedMs: elapsedMs, event: event, stage: stage, first: first, second: second
        )
        entries.append(entry)
        if entries.count > 256 { entries.removeFirst() }
        logger.notice("\(entry.line, privacy: .public)")
        lock.unlock()
    }

    func failure(_ error: Error, at stage: PlaybackStage) {
        let nsError = error as NSError
        // Never expose localizedDescription, userInfo, URLs, or nested errors.
        let domain: Int
        switch nsError.domain {
        case "org.playbacklab.input": domain = 1
        case NSURLErrorDomain: domain = 2
        case "AVFoundationErrorDomain": domain = 3
        case NSOSStatusErrorDomain: domain = 4
        case AmazonContextError.errorDomain: domain = 5
        default: domain = 0
        }
        record(.playbackFailed, stage: stage, domain, nsError.code)
    }
}
