import XCTest

final class LibraryUITests: XCTestCase {
    @MainActor
    func testLibraryAxinomPlaybackLifecycle() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("--ui-test-playback-milestones")
        #if targetEnvironment(simulator)
        app.launchArguments.append("--ui-test-library-axinom")
        #else
        XCTAssertEqual(Bundle.main.bundleIdentifier, "org.playbacklab.AxinomLibraryUITests.xctrunner")
        XCTAssertEqual(Bundle(for: LibraryUITests.self).bundleIdentifier, "org.playbacklab.AxinomLibraryUITests")
        #endif
        app.launch()
        let remote = XCUIRemote.shared
        let protected = app.buttons["library-poster-film-gezeiten"]
        let second = app.buttons["library-poster-film-archiv-kino"]
        XCTAssertTrue(protected.waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts["library-source"].label.contains("Axinom"))
        XCTAssertTrue(hasFocus(protected))

        func awaitMilestones(_ expected: [String], onPlayer: Bool, timeout: TimeInterval = 55,
                             file: StaticString = #filePath, line: UInt = #line) {
            let status = app.staticTexts.matching(identifier: onPlayer ? "library-player-milestones" : "library-detail-milestones")
            let wait = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                status.allElementsBoundByIndex.contains { element in
                    expected.allSatisfy { element.label.contains($0) }
                }
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [wait], timeout: timeout), .completed,
                           "Expected \(expected), observed \(status.allElementsBoundByIndex.map(\.label))",
                           file: file, line: line)
        }

        for (poster, title, isFirst) in [(protected, "Am Rand der Gezeiten", true), (second, "Archiv aus Glas", false)] {
            if !isFirst { remote.press(.right) }
            XCTAssertTrue(hasFocus(poster))
            remote.press(.select)
            XCTAssertTrue(app.staticTexts["library-detail-title"].waitForExistence(timeout: 8))
            XCTAssertEqual(app.staticTexts["library-detail-title"].label, title)
            let play = app.buttons["library-playback-start"]
            moveDown(to: play)
            let detailStatus = app.staticTexts["library-detail-milestones"]
            XCTAssertFalse(detailStatus.exists && detailStatus.label.contains("playback_stopped"))
            remote.press(.select)
            #if targetEnvironment(simulator)
            if isFirst {
                awaitMilestones(["playback_context_available", "manifest_loaded", "fairplay_unavailable"], onPlayer: false)
                remote.press(.menu)
                XCTAssertTrue(hasFocus(poster))
                continue
            }
            #endif
            var milestones = ["playback_context_available", "manifest_loaded", "player_presented",
                              "first_frame_displayable", "playback_progressing"]
            #if !targetEnvironment(simulator)
            milestones.append("content_key_accepted")
            #endif
            awaitMilestones(milestones, onPlayer: true)
            XCTAssertFalse(app.staticTexts["library-player-milestones"].label.contains("playback_stopped"))
            remote.press(.menu)
            // AVKit can consume the first Menu press to dismiss its transport controls.
            let stopped = app.staticTexts.matching(NSPredicate(
                format: "identifier == %@ AND label CONTAINS %@", "library-detail-milestones", "playback_stopped"
            )).firstMatch
            if !stopped.waitForExistence(timeout: 3), app.staticTexts["library-player-milestones"].exists {
                remote.press(.menu)
            }
            awaitMilestones(milestones + ["cleanup_completed", "playback_stopped"], onPlayer: false, timeout: 10)
            XCTAssertTrue(app.buttons["library-detail-back"].exists)
            remote.press(.menu)
            XCTAssertTrue(hasFocus(poster))
        }
    }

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
        let endOfFirstRow = app.buttons["library-poster-film-fenster"]
        let startOfSecondRow = app.buttons["library-poster-film-kiesspur"]
        XCTAssertTrue(endOfFirstRow.exists)
        XCTAssertFalse(app.buttons["library-poster-film-gegend"].exists)
        // Grid items align at the top; their accessible heights can differ.
        XCTAssertEqual(first.frame.minY, endOfFirstRow.frame.minY, accuracy: 20)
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
    func testDetailGermanFallbackAndResourceActionsRemainReachable() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("--ui-test-library-details")
        app.launch()
        let movie = app.buttons["library-poster-film-gezeiten"]
        XCTAssertTrue(movie.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["library-source"].label.contains("UI-Testfixture"))
        XCTAssertFalse(app.buttons["library-amazon-account"].exists)
        XCTAssertTrue(hasFocus(movie))

        let remote = XCUIRemote.shared
        remote.press(.select)
        let title = app.staticTexts["library-detail-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "Am Rand der Gezeiten")
        let synopsis = app.staticTexts["library-detail-synopsis"]
        XCTAssertTrue(waitFor(synopsis, "Diese deutsche Beschreibung stammt ausschließlich aus der lokalen UI-Testfixture."))
        XCTAssertTrue(synopsis.frame.intersects(app.frame), "The German fallback must be visible without opening a disclosure")
        XCTAssertFalse(app.buttons["library-detail-original-synopsis"].exists)

        let back = app.buttons["library-detail-back"]
        let feature = app.buttons["library-feature-check"]
        let trailer = app.buttons["library-trailer-check"]
        XCTAssertTrue(trailer.waitForExistence(timeout: 5))
        XCTAssertTrue(hasFocus(back))
        remote.press(.down)
        XCTAssertTrue(hasFocus(feature))
        remote.press(.right)
        XCTAssertTrue(hasFocus(trailer))
        remote.press(.select)
        let result = app.staticTexts["library-resource-result"]
        XCTAssertTrue(waitFor(result, "HLS für diesen Trailer"))
        XCTAssertTrue(app.staticTexts["library-resource-details"].label.contains("Format: HLS"))
        XCTAssertTrue(hasFocus(trailer), "The trailer action must retain focus after its asynchronous check")

        // The local fixture refuses a preview context; no network or DRM call.
        let playTrailer = app.buttons["library-trailer-play"]
        XCTAssertTrue(playTrailer.exists)
        remote.press(.right)
        XCTAssertTrue(hasFocus(playTrailer))
        remote.press(.select)
        let playbackError = app.staticTexts["library-trailer-playback-issue"]
        XCTAssertTrue(playbackError.waitForExistence(timeout: 5))
        XCTAssertTrue(playbackError.label.contains("Trailer:"))
        XCTAssertTrue(hasFocus(playTrailer))

        remote.press(.left)
        XCTAssertTrue(hasFocus(trailer))
        remote.press(.left)
        XCTAssertTrue(hasFocus(feature))
        remote.press(.select)
        XCTAssertTrue(waitFor(result, "Film-Anfrage keine Wiedergabeberechtigung"))
        XCTAssertTrue(hasFocus(feature), "The feature action must retain focus after its asynchronous check")
        remote.press(.up)
        XCTAssertTrue(hasFocus(back))
        remote.press(.menu)
        XCTAssertTrue(hasFocus(movie))
    }

    @MainActor
    func testDetailPrefersEnglishWithoutChangingLibraryTitle() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("--ui-test-library-details")
        app.launch()
        let first = app.buttons["library-poster-film-gezeiten"]
        let movie = app.buttons["library-poster-film-archiv-kino"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertTrue(hasFocus(first))
        let remote = XCUIRemote.shared
        remote.press(.right)
        XCTAssertTrue(hasFocus(movie))
        remote.press(.select)
        let title = app.staticTexts["library-detail-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "Archiv aus Glas")
        let synopsis = app.staticTexts["library-detail-synopsis"]
        XCTAssertTrue(waitFor(synopsis, "This English description comes from the local UI test fixture."))
        XCTAssertFalse(synopsis.label.contains("Ein stillgelegtes Archiv"))
        XCTAssertFalse(app.buttons["library-detail-original-synopsis"].exists)
        remote.press(.menu)
        XCTAssertTrue(hasFocus(movie))
    }

    @MainActor
    func testFiltersSeriesSeasonAndEpisodeNavigation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let movie = app.buttons["library-poster-film-gezeiten"]
        XCTAssertTrue(movie.waitForExistence(timeout: 10))
        for (id, label) in [("movies", "Filme"), ("series", "Serien"), ("primeMovies", "Prime Filme"), ("primeSeries", "Prime Serien")] {
            XCTAssertEqual(app.buttons["library-tab-\(id)"].label, label)
        }
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "library-tab-")).count, 4)
        XCTAssertFalse(app.buttons["library-purchase-import"].exists)
        selectTab("series", in: app)
        let series = app.buttons["library-poster-serie-insel"]
        XCTAssertTrue(series.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["library-poster-serie-orbit"].exists)
        XCTAssertFalse(movie.exists)
        focusFirstPoster(series)
        XCUIRemote.shared.press(.select)
        let remote = XCUIRemote.shared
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
        XCTAssertTrue(app.buttons["FairPlay-Testvideo (TS)"].exists)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(hasFocus(app.buttons["library-playback-tests"]))
    }

    @MainActor
    func testAmazonAccountOffersNativeCredentialForm() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["library-poster-film-gezeiten"].waitForExistence(timeout: 10))
        let account = app.buttons["library-amazon-account"]
        let tests = app.buttons["library-playback-tests"]
        let remote = XCUIRemote.shared
        for _ in 0..<4 where !account.hasFocus && !tests.hasFocus { remote.press(.up) }
        if tests.hasFocus { remote.press(.right) }
        XCTAssertTrue(hasFocus(account))
        remote.press(.select)
        let status = app.staticTexts["amazon-account-status"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertTrue(status.label.contains("Du bist abgemeldet"), "Unexpected account status: \(status.label)")
        XCTAssertTrue(app.descendants(matching: .any)["amazon-email"].firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any)["amazon-password"].firstMatch.exists)
        let signIn = app.buttons["amazon-sign-in"]
        XCTAssertTrue(signIn.exists)
        XCTAssertFalse(signIn.isEnabled)
        XCTAssertFalse(app.descendants(matching: .any)["amazon-verification-code"].firstMatch.exists)
    }

    @MainActor
    func testPrimeSeriesTabAndDetails() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["library-poster-film-gezeiten"].waitForExistence(timeout: 10))
        selectTab("primeSeries", in: app)
        let series = app.buttons["library-poster-serie-prime-kiesel"]
        XCTAssertTrue(series.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["library-poster-serie-insel"].exists)
        XCTAssertFalse(app.buttons["library-poster-film-gezeiten"].exists)
        focusFirstPoster(series)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.staticTexts["library-prime-availability"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["library-detail-title"].label, "Kiesel im All")
        XCTAssertTrue(app.buttons["library-prime-favorite-action"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["library-playback-unavailable"].firstMatch.exists)
        let season = app.buttons["library-item-kiesel-s1"]
        XCTAssertTrue(season.exists)
        moveDown(to: season)
        XCUIRemote.shared.press(.select)
        let episode = app.buttons["library-item-kiesel-s1-e1"]
        XCTAssertTrue(episode.waitForExistence(timeout: 5))
        moveDown(to: episode)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(waitFor(app.staticTexts["library-prime-availability"], "Prime-Verfügbarkeit ungeprüft"))
        XCTAssertFalse(app.buttons["library-prime-favorite-action"].exists)
        XCUIRemote.shared.press(.menu)
        XCUIRemote.shared.press(.menu)
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(hasFocus(series))
    }

    @MainActor
    func testPrimeFavoriteRefreshRelaunchAndRemoval() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["library-poster-film-gezeiten"].waitForExistence(timeout: 10))
        selectTab("primeMovies", in: app)
        let first = app.buttons["library-poster-film-gezeiten"]
        let compass = app.buttons["library-poster-film-prime-kompass"]
        XCTAssertTrue(compass.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["library-poster-prime-demo-rental"].exists)
        focusFirstPoster(first)
        XCUIRemote.shared.press(.right)
        XCTAssertTrue(hasFocus(compass))
        XCUIRemote.shared.press(.select)
        let action = app.buttons["library-prime-favorite-action"]
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        focusFavorite(action)
        if action.label.contains("entfernen") {
            XCUIRemote.shared.press(.select)
            XCTAssertTrue(waitFor(action, "Merken"))
            focusFavorite(action)
        }
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(waitFor(action, "Vormerkung entfernen"))
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(hasFocus(compass))
        focusPrimeControl("library-favorites-only", in: app, enterFromGrid: true)
        XCUIRemote.shared.press(.select)
        XCTAssertFalse(first.exists)
        focusPrimeControl("library-prime-refresh", in: app, enterFromGrid: false)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(waitFor(compass, "Derzeit nicht in Prime enthalten"))
        XCUIRemote.shared.press(.select)
        let returned = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            compass.exists && compass.label.contains("Der Kompass im Schnee") && !compass.label.contains("nicht in Prime enthalten")
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 8), .completed)

        app.terminate()
        app.launch()
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        selectTab("primeMovies", in: app)
        XCTAssertTrue(compass.waitForExistence(timeout: 8))
        focusPrimeControl("library-favorites-only", in: app, enterFromGrid: false)
        XCUIRemote.shared.press(.select)
        XCTAssertFalse(first.exists)
        focusFirstPoster(compass)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(waitFor(action, "Vormerkung entfernen"))
        focusFavorite(action)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(waitFor(action, "Merken"))
        XCUIRemote.shared.press(.menu)
        XCTAssertTrue(hasFocus(app.buttons["library-favorites-only"]))
        XCTAssertFalse(compass.exists)
    }

    @MainActor
    func testPrimePageFailureKeepsFirstPageAndRetries() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let first = app.buttons["library-poster-film-gezeiten"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        selectTab("primeMovies", in: app)
        XCTAssertTrue(app.buttons["library-poster-film-prime-kompass"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["library-poster-film-prime-laterne"].exists)
        focusFirstPoster(first)
        XCUIRemote.shared.press(.down)
        let retry = app.buttons["library-prime-retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 8))
        XCTAssertTrue(first.exists)
        focusPrimeControl("library-prime-retry", in: app, enterFromGrid: true)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["library-prime-refresh"].waitForExistence(timeout: 8))
        focusFirstPoster(first)
        moveDown(to: app.buttons["library-poster-film-prime-laterne"])
        XCTAssertFalse(retry.exists)
    }

    @MainActor
    func testLaterPageFavoriteStaysVisibleWithUnknownAvailability() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let first = app.buttons["library-poster-film-gezeiten"]
        let later = app.buttons["library-poster-film-prime-laterne"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        selectTab("primeMovies", in: app)
        XCTAssertTrue(app.buttons["library-poster-film-prime-kompass"].waitForExistence(timeout: 8))
        focusFirstPoster(first)
        XCUIRemote.shared.press(.down)
        XCTAssertTrue(app.buttons["library-prime-retry"].waitForExistence(timeout: 8))
        focusPrimeControl("library-prime-retry", in: app, enterFromGrid: true)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["library-prime-refresh"].waitForExistence(timeout: 8))

        let seriesTab = app.buttons["library-tab-primeSeries"]
        for _ in 0..<3 where !seriesTab.hasFocus { XCUIRemote.shared.press(.left) }
        XCTAssertTrue(hasFocus(seriesTab))
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(app.buttons["library-poster-serie-prime-kiesel"].waitForExistence(timeout: 8))
        XCTAssertFalse(later.exists)
        XCUIRemote.shared.press(.left)
        XCTAssertTrue(hasFocus(app.buttons["library-tab-primeMovies"]))
        XCUIRemote.shared.press(.select)
        focusFirstPoster(first)
        moveDown(to: later)
        XCUIRemote.shared.press(.select)
        let action = app.buttons["library-prime-favorite-action"]
        XCTAssertTrue(action.waitForExistence(timeout: 6))
        if !action.label.contains("entfernen") {
            focusFavorite(action)
            XCUIRemote.shared.press(.select)
        }
        XCTAssertTrue(waitFor(action, "Vormerkung entfernen"))
        app.terminate()
        app.launch()
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        selectTab("primeMovies", in: app)
        XCTAssertTrue(app.buttons["library-poster-film-prime-kompass"].waitForExistence(timeout: 8))
        focusPrimeControl("library-favorites-only", in: app, enterFromGrid: false)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(waitFor(later, "Prime-Verfügbarkeit ungeprüft"))
        XCTAssertFalse(later.label.contains("nicht in Prime enthalten"))
        focusFirstPoster(later)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(waitFor(app.staticTexts["library-prime-availability"], "Prime-Verfügbarkeit ungeprüft"))
        focusFavorite(action)
        XCUIRemote.shared.press(.select)
        XCTAssertTrue(waitFor(action, "Merken"))
    }

    @MainActor
    private func focusFavorite(_ target: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        if !target.hasFocus { XCUIRemote.shared.press(.right) }
        XCTAssertTrue(hasFocus(target), file: file, line: line)
    }

    @MainActor
    private func selectTab(_ id: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let target = app.buttons["library-tab-\(id)"]
        let remote = XCUIRemote.shared
        if !app.buttons["library-tab-movies"].hasFocus { remote.press(.up) }
        for _ in 0..<3 where !target.hasFocus { remote.press(.right) }
        XCTAssertTrue(hasFocus(target), file: file, line: line)
        remote.press(.select)
    }

    @MainActor
    private func focusFirstPoster(_ target: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let remote = XCUIRemote.shared
        if !target.hasFocus { remote.press(.down) }
        for _ in 0..<5 where !target.hasFocus { remote.press(.left) }
        XCTAssertTrue(hasFocus(target), file: file, line: line)
    }

    @MainActor
    private func focusPrimeControl(_ id: String, in app: XCUIApplication, enterFromGrid: Bool) {
        let target = app.buttons[id]
        let remote = XCUIRemote.shared
        if enterFromGrid {
            let controls = app.buttons.matching(NSPredicate(
                format: "identifier BEGINSWITH 'library-tab-' OR identifier IN %@",
                ["library-favorites-only", "library-prime-refresh", "library-prime-retry"]
            ))
            for _ in 0..<4 {
                if controls.allElementsBoundByIndex.contains(where: { $0.hasFocus }) { break }
                remote.press(.up)
            }
        }
        for _ in 0..<6 where !target.hasFocus { remote.press(.right) }
        XCTAssertTrue(hasFocus(target), id)
    }

    @MainActor
    private func waitFor(_ element: XCUIElement, _ text: String) -> Bool {
        let wait = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            element.exists && element.label.contains(text)
        }, object: nil)
        return XCTWaiter.wait(for: [wait], timeout: 8) == .completed
    }

    @MainActor
    private func moveDown(to element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<4 where !element.exists || !element.hasFocus {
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

