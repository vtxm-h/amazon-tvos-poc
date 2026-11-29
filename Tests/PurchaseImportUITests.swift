import XCTest

final class PurchaseImportUITests: XCTestCase {
    @MainActor
    func testPreviewApplyRestartCorrectAndReset() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        openImport(in: app)
        XCTAssertTrue(app.staticTexts["purchase-backup-unavailable"].exists)
        resetIfNeeded(app)
        XCTAssertTrue(app.staticTexts["purchase-empty"].exists)

        select("purchase-open-demo", in: app, via: .down)
        let summary = app.staticTexts["purchase-preview-summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 6))
        XCTAssertTrue(summary.label.contains("12 Zeilen · 8 neu · 1 doppelt · 2 Konflikte · 1 ungültig"))
        let previewScreenshot = XCTAttachment(screenshot: app.screenshot())
        previewScreenshot.name = "Demo-Importvorschau"
        previewScreenshot.lifetime = .keepAlways
        add(previewScreenshot)
        XCTAssertTrue(app.buttons["purchase-preview-row-3"].label.contains("Ohne Treffer"))
        select("purchase-preview-row-1", in: app, via: .down)
        XCTAssertTrue(app.staticTexts["purchase-match-status"].label.contains("Mehrdeutig"))
        select("purchase-candidate-film-archiv-kino", in: app, via: .down)
        XCTAssertTrue(focused(app.buttons["purchase-preview-row-1"]))
        select("purchase-preview-row-3", in: app, via: .down)
        select("purchase-unresolved", in: app, via: .down)
        XCTAssertTrue(focused(app.buttons["purchase-preview-row-3"]))
        select("purchase-apply", in: app, via: .up)
        let saved = app.staticTexts["purchase-saved-summary"]
        XCTAssertTrue(app.staticTexts["purchase-applied"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["purchase-applied"].label.contains("Lokal gespeichert"))
        XCTAssertEqual(saved.label, "9 gespeicherte Belege · 1 zugeordnet")
        XCTAssertFalse(app.buttons["HLS ohne DRM"].exists)

        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(focused(app.buttons["library-purchase-import"]))
        openArchiveMovie(in: app, direction: .down)
        XCTAssertTrue(app.staticTexts["library-imported-purchase"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["library-entitlement"].label.contains("unbekannt"))
        XCTAssertTrue(app.descendants(matching: .any)["library-playback-unavailable"].firstMatch.exists)

        app.terminate()
        app.launch()
        openImport(in: app)
        XCTAssertTrue(saved.waitForExistence(timeout: 6))
        XCTAssertEqual(saved.label, "9 gespeicherte Belege · 1 zugeordnet")
        select("purchase-saved-archiv", in: app, via: .down)
        let confirmed = app.staticTexts["purchase-confirmed-title"]
        XCTAssertTrue(confirmed.waitForExistence(timeout: 6))
        XCTAssertTrue(confirmed.label.contains("Kinofassung"))
        select("purchase-candidate-film-archiv-studio", in: app, via: .down)
        XCTAssertTrue(waitFor(confirmed, containing: "Studiofassung"))

        app.terminate()
        app.launch()
        openImport(in: app)
        select("purchase-saved-archiv", in: app, via: .down)
        XCTAssertTrue(waitFor(confirmed, containing: "Studiofassung"))
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(focused(app.buttons["purchase-saved-archiv"]))
        select("purchase-open-demo", in: app, via: .up)
        XCTAssertTrue(waitFor(summary, containing: "0 neu · 11 doppelt · 0 Konflikte · 1 ungültig"))
        XCTAssertFalse(app.buttons["purchase-apply"].exists)
        XCUIRemote.shared.press(.menu)
        XCTAssertEqual(saved.label, "9 gespeicherte Belege · 1 zugeordnet")
        resetIfNeeded(app)
        XCTAssertEqual(saved.label, "0 gespeicherte Belege · 0 zugeordnet")
        XCTAssertTrue(app.staticTexts["purchase-empty"].exists)
    }

    @MainActor
    private func openImport(in app: XCUIApplication) {
        XCTAssertTrue(app.buttons["library-poster-film-gezeiten"].waitForExistence(timeout: 10))
        let entry = app.buttons["library-purchase-import"]
        let video = app.buttons["library-playback-tests"]
        for _ in 0..<3 where !entry.hasFocus && !video.hasFocus { XCUIRemote.shared.press(.up) }
        if video.hasFocus { XCUIRemote.shared.press(.right) }
        XCTAssertTrue(focused(entry))
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["purchase-open-demo"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["purchase-saved-summary"].waitForExistence(timeout: 6))
    }

    @MainActor
    private func openArchiveMovie(in app: XCUIApplication, direction: XCUIRemote.Button) {
        let controls = app.buttons["library-filter-all"]
        let gezeiten = app.buttons["library-poster-film-gezeiten"]
        let archive = app.buttons["library-poster-film-archiv-kino"]
        let video = app.buttons["library-playback-tests"]
        if app.buttons["library-purchase-import"].hasFocus { XCUIRemote.shared.press(.left) }
        if video.hasFocus { XCUIRemote.shared.press(direction) }
        for _ in 0..<5 where !controls.hasFocus && !gezeiten.hasFocus { XCUIRemote.shared.press(.left) }
        if controls.hasFocus { XCUIRemote.shared.press(.down) }
        if gezeiten.hasFocus { XCUIRemote.shared.press(.right) }
        XCTAssertTrue(focused(archive))
        XCUIRemote.shared.press(.select)
    }

    @MainActor
    private func resetIfNeeded(_ app: XCUIApplication) {
        if app.buttons["purchase-reset"].exists {
            select("purchase-reset", in: app, via: .down)
            select("purchase-confirm-reset", in: app, via: .down)
            XCTAssertTrue(app.staticTexts["purchase-empty"].waitForExistence(timeout: 6))
        }
    }

    @MainActor
    private func select(_ id: String, in app: XCUIApplication, via direction: XCUIRemote.Button,
                        file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[id]
        XCTAssertTrue(button.waitForExistence(timeout: 6), id, file: file, line: line)
        for _ in 0..<8 where !button.hasFocus { XCUIRemote.shared.press(direction) }
        XCTAssertTrue(focused(button), id, file: file, line: line)
        XCUIRemote.shared.press(.select)
    }

    @MainActor
    private func focused(_ element: XCUIElement) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in element.hasFocus }, object: nil)
        return XCTWaiter.wait(for: [expectation], timeout: 3) == .completed
    }

    @MainActor
    private func waitFor(_ element: XCUIElement, containing value: String) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            element.exists && element.label.contains(value)
        }, object: nil)
        return XCTWaiter.wait(for: [expectation], timeout: 6) == .completed
    }
}
