import XCTest

final class LibraryUITests: XCTestCase {
    @MainActor
    func testMovieGridRestoresFocusAfterBack() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let first = app.buttons["library-poster-film-gezeiten"]
        let second = app.buttons["library-poster-film-archiv-kino"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["library-source"].label.contains("Demobibliothek"))
        XCTAssertTrue(hasFocus(first))
        let endOfFirstRow = app.buttons["library-poster-film-gegend"]
        let startOfSecondRow = app.buttons["library-poster-serie-insel"]
        XCTAssertTrue(endOfFirstRow.exists)
        XCTAssertEqual(first.frame.midY, endOfFirstRow.frame.midY, accuracy: 20)
        XCTAssertGreaterThan(startOfSecondRow.frame.minY, first.frame.midY)
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(hasFocus(startOfSecondRow))
        XCUIRemote.shared.press(.up)
        XCTAssertTrue(hasFocus(first))
        XCUIRemote.shared.press(.right)
        XCTAssertTrue(hasFocus(second))
        XCUIRemote.shared.press(.select)
        let title = app.staticTexts["library-detail-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "Archiv aus Glas")
        XCTAssertTrue(app.staticTexts["library-entitlement"].label.contains("unbekannt"))
        XCTAssertTrue(app.descendants(matching: .any)["library-playback-unavailable"].firstMatch.exists)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(hasFocus(second))
    }

    @MainActor
    func testFiltersSeriesSeasonAndEpisodeNavigation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let movie = app.buttons["library-poster-film-gezeiten"]
        XCTAssertTrue(movie.waitForExistence(timeout: 10))
        let remote = XCUIRemote.shared
        remote.press(.up)
        XCTAssertTrue(hasFocus(app.buttons["library-filter-all"]))
        remote.press(.right)
        XCTAssertTrue(hasFocus(app.buttons["library-filter-movies"]))
        remote.press(.select)
        XCTAssertTrue(movie.exists)
        remote.press(.right)
        let seriesFilter = app.buttons["library-filter-series"]
        XCTAssertTrue(hasFocus(seriesFilter))
        remote.press(.select)
        let series = app.buttons["library-poster-serie-insel"]
        XCTAssertTrue(series.waitForExistence(timeout: 5))
        XCTAssertFalse(movie.exists)
        remote.press(.down)
        // The focus engine enters the grid at the column under the filter control.
        for _ in 0..<2 where !series.hasFocus { remote.press(.left) }
        XCTAssertTrue(hasFocus(series))
        remote.press(.select)
        let detail = app.staticTexts["library-detail-title"]
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        XCTAssertEqual(detail.label, "Inselprotokolle")
        moveDown(to: app.buttons["library-item-insel-s1"])
        remote.press(.select)
        XCTAssertTrue(app.buttons["library-item-insel-s1-e1"].waitForExistence(timeout: 5))
        XCTAssertEqual(detail.label, "Die Ankunft")
        moveDown(to: app.buttons["library-item-insel-s1-e1"])
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["library-entitlement"].waitForExistence(timeout: 5))
        XCTAssertEqual(detail.label, "Das Wetterfenster")
        XCTAssertTrue(app.staticTexts["library-entitlement"].label.contains("unbekannt"))
    }

    @MainActor
    func testPlaybackTestsEntryAndReturnWithoutStartingPlayback() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        openPlaybackTests(in: app)
        XCTAssertTrue(app.buttons["Stopp"].exists)
        XCTAssertTrue(app.buttons["FairPlay-Testvideo"].exists)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(hasFocus(app.buttons["library-playback-tests"]))
    }

    @MainActor
    private func moveDown(to element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<4 where !element.hasFocus {
            XCUIRemote.shared.press(.down)
        }
        XCTAssertTrue(hasFocus(element), file: file, line: line)
    }
}

@MainActor
func openPlaybackTests(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    let link = app.buttons["library-playback-tests"]
    XCTAssertTrue(app.buttons["library-poster-film-gezeiten"].waitForExistence(timeout: 10), file: file, line: line)
    for _ in 0..<3 where !link.hasFocus {
        XCUIRemote.shared.press(.up)
    }
    XCTAssertTrue(hasFocus(link), file: file, line: line)
    XCUIRemote.shared.press(.select)
    XCTAssertTrue(app.buttons["HLS ohne DRM"].waitForExistence(timeout: 10), file: file, line: line)
}

@MainActor
private func hasFocus(_ element: XCUIElement) -> Bool {
    let match = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in element.hasFocus }, object: nil)
    return XCTWaiter.wait(for: [match], timeout: 3) == .completed
}
