import XCTest

/// Walks every main screen with the synthetic Debug library (`-SonaroUITestSeed`) and keeps a
/// screenshot of each, in light, dark and Arabic (right-to-left). CI publishes them for review.
/// Also checks that a saved recording opens and plays.
final class ScreenTourTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = true
    }

    @MainActor func testTourEnglishLight() { tour(prefix: "en-light", language: "en", dark: false) }
    @MainActor func testTourEnglishDark() { tour(prefix: "en-dark", language: "en", dark: true) }
    @MainActor func testTourArabicLight() { tour(prefix: "ar-light", language: "ar", dark: false) }
    @MainActor func testTourArabicDark() { tour(prefix: "ar-dark", language: "ar", dark: true) }

    @MainActor func testLockScreen() {
        let app = launch(language: "en", extra: ["-SonaroUITestLocked"])
        sleep(1)
        snap(app, "en-light-00-lock")
        app.terminate()
        let arabic = launch(language: "ar", extra: ["-SonaroUITestLocked"])
        sleep(1)
        snap(arabic, "ar-light-00-lock")
    }

    /// Opens a recording and plays it: the regression for "recordings cannot be opened or played".
    @MainActor func testOpenAndPlayRecording() {
        let app = launch(language: "en")
        let row = app.staticTexts["Weekly planning"]
        XCTAssertTrue(row.waitForExistence(timeout: 10), "seeded recording is listed")
        row.tap()
        let play = app.buttons["Play"]
        XCTAssertTrue(play.waitForExistence(timeout: 10), "player opened")
        XCTAssertTrue(waitUntil(timeout: 10) { play.isEnabled }, "recording loaded for playback")
        play.tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5), "playback started")
        sleep(2)
        snap(app, "en-light-play-running")
        XCTAssertFalse(app.staticTexts["Playback could not start."].exists)
        app.buttons["Forward 15 seconds"].tap()
        app.buttons["Back 15 seconds"].tap()
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 5), "playback paused")
        app.buttons["Play"].tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5), "playback resumed")
    }

    // MARK: - Tour

    @MainActor private func tour(prefix: String, language: String, dark: Bool) {
        var app = launch(language: language, extra: [dark ? "-SonaroUITestDark" : "-SonaroUITestLight"])
        sleep(2)
        snap(app, "\(prefix)-01-all-recordings")

        // Back to the library root.
        back(app)
        snap(app, "\(prefix)-02-library")

        // Search.
        let search = app.searchFields.firstMatch
        if search.waitForExistence(timeout: 3) {
            search.tap()
            search.typeText("guitar")
            sleep(1)
            snap(app, "\(prefix)-03-search")
            // Leaving search differs between iOS versions; start again from a fresh launch.
            app.terminate()
            app = launch(language: language, extra: [dark ? "-SonaroUITestDark" : "-SonaroUITestLight"])
            sleep(2)
            back(app)
        }

        // Settings.
        let settings = app.buttons["settings"]
        if settings.waitForExistence(timeout: 3) {
            settings.tap()
            sleep(1)
            snap(app, "\(prefix)-04-settings")
            app.swipeUp()
            snap(app, "\(prefix)-05-settings-bottom")
            app.buttons["done"].firstMatch.tap()
            sleep(1)
        }

        // Collections: favourites, a folder, recently deleted.
        open(app, "scope-favorites")
        snap(app, "\(prefix)-06-favorites")
        back(app)
        open(app, "folder-Interviews")
        snap(app, "\(prefix)-07-folder")
        back(app)
        open(app, "scope-deleted")
        snap(app, "\(prefix)-08-recently-deleted")
        back(app)

        // Player.
        open(app, "scope-all")
        app.cells.firstMatch.tap()
        sleep(3)
        snap(app, "\(prefix)-09-player")
        app.swipeUp()
        sleep(1)
        snap(app, "\(prefix)-10-player-bottom")

        // Edit sheet.
        app.buttons["more"].firstMatch.tap()
        sleep(1)
        snap(app, "\(prefix)-11-menu")
        let edit = app.buttons["edit-details"].firstMatch
        if edit.waitForExistence(timeout: 3) {
            edit.tap()
            sleep(1)
            snap(app, "\(prefix)-12-edit")
            app.buttons["cancel"].firstMatch.tap()
            sleep(1)
        }

        // Recording (only when the Simulator offers an input).
        let record = app.buttons["Start recording"]
        if record.waitForExistence(timeout: 3) {
            record.tap()
            sleep(3)
            snap(app, "\(prefix)-13-recording")
            let stop = app.buttons["Stop and save recording"]
            if stop.exists { stop.tap() }
            sleep(2)
            snap(app, "\(prefix)-14-after-recording")
        }
    }

    // MARK: - Helpers

    /// Taps a library row by identifier and waits for the pushed screen.
    @MainActor private func open(_ app: XCUIApplication, _ identifier: String) {
        let row = app.descendants(matching: .any)[identifier].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "row \(identifier)")
        row.tap()
        sleep(2)
    }

    /// Back button of a pushed screen (never the library's lock button), then waits for the pop.
    @MainActor private func back(_ app: XCUIApplication) {
        let bar = app.navigationBars.firstMatch
        let button = bar.buttons.element(boundBy: 0)
        if button.exists, button.identifier != "lock" { button.tap() }
        sleep(2)
    }

    @MainActor private func launch(language: String, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-SonaroUITestSeed",
                               "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "ar" ? "ar_SA" : "en_US"] + extra
        app.launch()
        return app
    }

    @MainActor private func snap(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return condition()
    }
}
