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
        let appearance = dark ? "-SonaroUITestDark" : "-SonaroUITestLight"
        var app = launch(language: language, extra: [appearance])
        sleep(2)
        snap(app, "\(prefix)-01-home")

        // Search (always visible on the home screen).
        let search = app.searchFields.firstMatch
        if search.waitForExistence(timeout: 3) {
            search.tap()
            search.typeText("guitar")
            sleep(1)
            snap(app, "\(prefix)-03-search")
            // Leaving search differs between iOS versions; start again from a fresh launch.
            app.terminate()
            app = launch(language: language, extra: [appearance])
            sleep(2)
        }

        // Settings.
        let settings = app.buttons["settings"]
        if settings.waitForExistence(timeout: 3) {
            settings.tap()
            sleep(1)
            snap(app, "\(prefix)-04-settings")
            let advanced = app.descendants(matching: .any)["advanced"].firstMatch
            if advanced.waitForExistence(timeout: 2) {
                advanced.tap()
                sleep(1)
                snap(app, "\(prefix)-05-settings-advanced")
                back(app)
            }
            let done = app.buttons["done"].firstMatch
            XCTAssertTrue(done.waitForExistence(timeout: 3), "settings still open after Advanced")
            if done.exists { done.tap() }
            sleep(1)
        }

        // Folders and collections.
        open(app, "library")
        snap(app, "\(prefix)-02-folders")
        open(app, "scope-favorites")
        snap(app, "\(prefix)-06-favorites")
        back(app)
        open(app, "folder-Interviews")
        snap(app, "\(prefix)-07-folder")
        back(app)
        open(app, "scope-deleted")
        snap(app, "\(prefix)-08-recently-deleted")
        back(app)
        back(app)

        // Player.
        app.cells.firstMatch.tap()
        sleep(3)
        snap(app, "\(prefix)-09-player")
        app.swipeUp()
        sleep(1)
        snap(app, "\(prefix)-10-player-bottom")
        app.swipeDown()

        // Inline rename (cancelled).
        let title = app.descendants(matching: .any)["title"].firstMatch
        if title.waitForExistence(timeout: 3) {
            title.tap()
            sleep(1)
            snap(app, "\(prefix)-11-rename")
            let cancel = app.toolbars.buttons.element(boundBy: 0)
            if cancel.exists { cancel.tap() }
            sleep(1)
        }

        // Actions menu and edit sheet.
        app.buttons["more"].firstMatch.tap()
        sleep(1)
        snap(app, "\(prefix)-12-menu")
        let edit = app.buttons["edit-details"].firstMatch
        if edit.waitForExistence(timeout: 3) {
            edit.tap()
            sleep(1)
            snap(app, "\(prefix)-13-edit")
            app.buttons["cancel"].firstMatch.tap()
            sleep(1)
        }

        // Recording (only when the Simulator offers an input).
        let record = app.buttons["Start recording"]
        if record.waitForExistence(timeout: 3) {
            record.tap()
            sleep(3)
            snap(app, "\(prefix)-14-recording")
            let pause = app.buttons["Pause recording"]
            if pause.exists {
                pause.tap()
                sleep(1)
                snap(app, "\(prefix)-15-recording-paused")
            }
            let stop = app.buttons["Stop and save recording"]
            if stop.exists { stop.tap() }
            sleep(2)
            snap(app, "\(prefix)-16-after-recording")
        }
    }

    // MARK: - Face ID, rename, large text

    /// Face ID is off by default: the library opens without any lock screen or prompt.
    @MainActor func testOpensWithoutAuthenticationByDefault() {
        let app = launch(language: "en")
        XCTAssertTrue(app.staticTexts["Weekly planning"].waitForExistence(timeout: 10), "library open at launch")
        XCTAssertFalse(app.staticTexts["Sonaro is locked"].exists)
        XCTAssertFalse(app.buttons["lock"].exists, "no manual lock button")
    }

    /// Turning Face ID on and off in Settings keeps the library open and readable.
    @MainActor func testFaceIDToggle() {
        let app = launch(language: "en")
        XCTAssertTrue(app.staticTexts["Weekly planning"].waitForExistence(timeout: 10))
        app.buttons["settings"].tap()
        let toggle = app.switches["faceid-toggle"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0", "off by default")
        flip(toggle)
        XCTAssertTrue(waitUntil(timeout: 10) { (toggle.value as? String) == "1" }, "turned on")
        snap(app, "en-light-settings-faceid-on")
        flip(toggle)
        XCTAssertTrue(waitUntil(timeout: 10) { (toggle.value as? String) == "0" }, "turned off")
        app.buttons["done"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Weekly planning"].waitForExistence(timeout: 5), "recordings still listed")
        app.staticTexts["Weekly planning"].tap()
        let play = app.buttons["Play"]
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        XCTAssertTrue(waitUntil(timeout: 10) { play.isEnabled }, "old recording still opens after on/off")
    }

    /// Tap the title in the player: the whole name is selected, typing replaces it, Return saves.
    @MainActor func testRenameInPlayer() {
        let app = launch(language: "en")
        let row = app.staticTexts["Weekly planning"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let title = app.descendants(matching: .any)["title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        title.tap()
        let field = app.textFields["title-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "inline field")
        sleep(1)
        dismissKeyboardTips(app)
        field.typeText("Team sync\n")
        XCTAssertTrue(app.descendants(matching: .any)["title"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.descendants(matching: .any)["title"].firstMatch.label, "Team sync", "name replaced, not appended")
        back(app)
        XCTAssertTrue(app.staticTexts["Team sync"].waitForExistence(timeout: 5), "list updated")
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("team")
        XCTAssertTrue(app.staticTexts["Team sync"].waitForExistence(timeout: 5), "search finds the new name")
    }

    /// Rename from the list's context menu, in Arabic.
    @MainActor func testRenameFromListArabic() {
        let app = launch(language: "ar")
        let row = app.staticTexts["Interview with Sara"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.press(forDuration: 1.2)
        let rename = app.buttons["إعادة تسمية"].firstMatch
        XCTAssertTrue(rename.waitForExistence(timeout: 5), "Rename in the context menu")
        rename.tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        dismissKeyboardTips(app)
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 40))
        field.typeText("مقابلة سارة")
        snap(app, "ar-light-rename-alert")
        app.alerts.buttons["rename-save"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["مقابلة سارة"].waitForExistence(timeout: 5), "Arabic name saved")
    }

    /// Largest accessibility text size: screenshots for overlap and truncation review.
    @MainActor func testLargeText() {
        let app = launch(language: "en", extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
        sleep(2)
        snap(app, "en-large-01-home")
        app.staticTexts["Weekly planning"].tap()
        sleep(2)
        snap(app, "en-large-09-player")
    }

    // MARK: - Helpers

    /// Taps the switch itself (a tap on a row's label does not toggle it).
    @MainActor private func flip(_ toggle: XCUIElement) {
        let inner = toggle.switches.firstMatch
        if inner.exists { inner.tap() } else { toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
    }

    /// Taps a library row by identifier and waits for the pushed screen.
    @MainActor private func open(_ app: XCUIApplication, _ identifier: String) {
        let row = app.descendants(matching: .any)[identifier].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "row \(identifier)")
        row.tap()
        sleep(2)
    }

    /// Back button of a pushed screen (never the home screen's folders button), then waits for the pop.
    @MainActor private func back(_ app: XCUIApplication) {
        // In a sheet the presenting screen's bar is still in the tree: the sheet's bar comes last.
        guard let bar = app.navigationBars.allElementsBoundByIndex.last else { return }
        let button = bar.buttons.element(boundBy: 0)
        if button.exists, !["library", "settings", "done"].contains(button.identifier) { button.tap() }
        sleep(2)
    }

    @MainActor private func launch(language: String, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-SonaroUITestSeed",
                               "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "ar" ? "ar_SA" : "en_US"] + extra
        app.launch()
        dismissKeyboardTips(app)
        return app
    }

    /// The Simulator keyboard may show its one-time "slide to type" tip over the app; it is not
    /// part of Sonaro. Dismiss it whenever it appears.
    @MainActor private func dismissKeyboardTips(_ app: XCUIApplication) {
        // It can close by itself at any moment: tap its position (never fails), not the element.
        let tip = app.buttons["Continue"]
        if tip.exists, tip.isHittable {
            tip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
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
