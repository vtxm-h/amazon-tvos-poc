import XCTest

final class PlaybackUITests: XCTestCase {
    @MainActor
    func testClearHLSFirstFrameAndProgress() {
        continueAfterFailure = false
        let app = launch()
        let remote = XCUIRemote.shared
        XCTAssertTrue(app.buttons["HLS ohne DRM"].hasFocus)
        remote.press(.select)
        let progress = event("playback_progressing", in: app)
        XCTAssertTrue(progress.waitForExistence(timeout: 30))
        let firstProgress = progress.label
        XCTAssertTrue(event("first_frame_displayable", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(event("player_presented", in: app).exists)
        XCTAssertTrue(event("playback_start_requested", in: app).exists)

        remote.press(.playPause)
        XCTAssertTrue(event("pause_command_observed", in: app).waitForExistence(timeout: 5))
        remote.press(.playPause)
        let resumed = app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@ AND label != %@", " playback_progressing", firstProgress
        )).firstMatch
        XCTAssertTrue(resumed.waitForExistence(timeout: 12))
        returnToMenu(in: app)
        XCTAssertTrue(event("playback_stopped", in: app).exists)
    }

    @MainActor
    func testFairPlayFetchesContextAndReportsSimulatorLimit() {
        continueAfterFailure = false
        let app = launch()
        let remote = XCUIRemote.shared
        remote.press(.right)
        XCTAssertTrue(app.buttons["FairPlay-Testvideo"].hasFocus)
        remote.press(.select)
        XCTAssertTrue(event("fairplay_unavailable", in: app).waitForExistence(timeout: 35))
        XCTAssertTrue(event("playback_context_available", in: app).exists)
        XCTAssertTrue(event("manifest_loaded", in: app).exists)
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["HLS ohne DRM"].waitForExistence(timeout: 10))
        return app
    }

    @MainActor
    private func returnToMenu(in app: XCUIApplication) {
        let remote = XCUIRemote.shared
        let stopped = event("playback_stopped", in: app)
        remote.press(.menu)
        if !stopped.waitForExistence(timeout: 3), app.state == .runningForeground {
            remote.press(.menu)
        }
        XCTAssertTrue(stopped.waitForExistence(timeout: 5))
    }

    @MainActor
    private func event(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", " \(name)")).firstMatch
    }
}
