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
            // Advanced was removed in 1.0 (6): only Diagnostics remains below the settings.
            XCTAssertFalse(app.descendants(matching: .any)["advanced"].firstMatch.exists, "no Advanced page")
            let diagnostics = app.descendants(matching: .any)["diagnostics"].firstMatch
            if diagnostics.waitForExistence(timeout: 2) {
                diagnostics.tap()
                sleep(1)
                snap(app, "\(prefix)-05-settings-diagnostics")
                back(app)
            }
            let done = app.buttons["done"].firstMatch
            XCTAssertTrue(done.waitForExistence(timeout: 3), "settings still open after Diagnostics")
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

        // Recording (only when the Simulator offers an input). The waveform shows the Debug-only
        // synthetic level source (`-SonaroUITestSyntheticLevels`); the recorded audio is the real input.
        let record = app.buttons["record-button"].firstMatch
        if record.waitForExistence(timeout: 3) {
            record.tap()
            sleep(3)
            snap(app, "\(prefix)-14-recording")
            let pause = app.buttons["pause.fill"].firstMatch
            if pause.exists {
                pause.tap()
                sleep(1)
                snap(app, "\(prefix)-15-recording-paused")
                app.buttons["play.fill"].firstMatch.tap()
                sleep(1)
            }
            let stop = app.buttons["record-button"].firstMatch
            if stop.exists { stop.tap() }
            sleep(2)
            snap(app, "\(prefix)-16-after-recording")
        }
    }

    // MARK: - Live waveform, share

    /// The live waveform must change while recording (the regression of 1.0 (5), where it was drawn
    /// once and then stayed still). Compares two screenshots of the waveform element itself.
    @MainActor func testLiveWaveformMoves() throws {
        let app = launch(language: "en")
        let record = app.buttons["record-button"].firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: 10))
        record.tap()
        let wave = app.descendants(matching: .any)["live-waveform"].firstMatch
        guard wave.waitForExistence(timeout: 10) else {
            throw XCTSkip("This Simulator offers no audio input, so recording cannot start.")
        }
        sleep(2)
        let first = wave.screenshot()
        Thread.sleep(forTimeInterval: 0.7)
        let second = wave.screenshot()
        keep(first, "en-light-waveform-a")
        keep(second, "en-light-waveform-b")
        XCTAssertNotEqual(first.pngRepresentation, second.pngRepresentation, "live waveform redraws while recording")
        // Paused: the strip stops.
        app.buttons["pause.fill"].firstMatch.tap()
        sleep(1)
        let pausedA = wave.screenshot().pngRepresentation
        Thread.sleep(forTimeInterval: 0.7)
        XCTAssertEqual(pausedA, wave.screenshot().pngRepresentation, "waveform still while paused")
        app.buttons["play.fill"].firstMatch.tap()
        sleep(1)
        let resumed = wave.screenshot().pngRepresentation
        Thread.sleep(forTimeInterval: 0.7)
        XCTAssertNotEqual(resumed, wave.screenshot().pngRepresentation, "waveform moves again after resume")
        snap(app, "en-light-14b-recording-waveform")
        app.buttons["record-button"].firstMatch.tap()
    }

    /// Share from the player: notice once, then the system share sheet with the exported copy.
    @MainActor func testShareFromPlayer() {
        let app = launch(language: "en")
        let row = app.staticTexts["Weekly planning"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let share = app.buttons["share"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 10), "Share in the player's navigation bar")
        share.tap()
        let notice = app.alerts.firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 5), "one-time notice")
        snap(app, "en-light-17-share-notice")
        notice.buttons["Continue"].firstMatch.tap()
        let sheet = app.descendants(matching: .any)["share-sheet"].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 10), "system share sheet shown with the exported copy")
        sleep(2)
        snap(app, "en-light-18-share-sheet")
        XCTAssertFalse(app.alerts["Sharing failed"].exists, "export succeeded")
        // The system sheet's own identifier is not always exposed; its actions are.
        let sheetShown = {
            sheet.exists || app.buttons["Save to Files"].exists || app.staticTexts["Save to Files"].exists
                || app.cells["Copy"].exists || app.buttons["Copy"].exists
        }
        // Closing the sheet ends sharing (the copy is deleted) and Share works again. A swipe that
        // starts on the sheet's actions may not close it; a tap above the sheet does.
        app.swipeDown(velocity: .fast)
        sleep(2)
        for _ in 0..<3 where sheetShown() {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
            sleep(2)
        }
        XCTAssertFalse(sheetShown(), "share sheet closed")
        XCTAssertTrue(waitUntil(timeout: 10) { share.isEnabled }, "Share available again after the sheet closed")
        snap(app, "en-light-19-share-closed")
        share.tap()
        let again = waitUntil(timeout: 15) { sheetShown() }
        snap(app, "en-light-20-share-again")
        XCTAssertTrue(again, "second share goes straight to the sheet (notice shown once)")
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
        app.launchArguments = ["-SonaroUITestSeed", "-SonaroUITestSyntheticLevels",
                               "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "ar" ? "ar_SA" : "en_US"] + extra
        app.launch()
        return app
    }

    @MainActor private func keep(_ screenshot: XCUIScreenshot, _ name: String) {
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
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
