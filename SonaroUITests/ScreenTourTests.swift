import XCTest

/// Walks every main screen with the synthetic Debug library (`-SonaroUITestSeed`) and keeps a
/// screenshot of each. Full tours in English and Arabic (light and dark, right-to-left); a shorter
/// tour in each of the other eight languages. CI publishes the screenshots for review.
/// Also checks the inline player: recordings open and play inside the list, never on another screen.
final class ScreenTourTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = true
    }

    /// The ten languages Sonaro ships, with a matching region for dates and numbers.
    static let locales: [String: String] = [
        "en": "en_US", "zh-Hans": "zh_CN", "hi": "hi_IN", "es": "es_ES", "ar": "ar_SA",
        "fr": "fr_FR", "bn": "bn_BD", "pt-BR": "pt_BR", "id": "id_ID", "ur": "ur_PK",
    ]

    @MainActor func testTourEnglishLight() { tour(prefix: "en-light", language: "en", dark: false) }
    @MainActor func testTourEnglishDark() { tour(prefix: "en-dark", language: "en", dark: true) }
    @MainActor func testTourArabicLight() { tour(prefix: "ar-light", language: "ar", dark: false) }
    @MainActor func testTourArabicDark() { tour(prefix: "ar-dark", language: "ar", dark: true) }

    // Home, open player, settings, Recently Deleted and the recording screen in the other languages
    // (one test each, to stay within the per-test time limit).
    @MainActor func testShortTourChinese() { shortTour(language: "zh-Hans", dark: false) }
    @MainActor func testShortTourHindi() { shortTour(language: "hi", dark: false) }
    @MainActor func testShortTourSpanish() { shortTour(language: "es", dark: false) }
    @MainActor func testShortTourFrench() { shortTour(language: "fr", dark: false) }
    @MainActor func testShortTourBengali() { shortTour(language: "bn", dark: false) }
    @MainActor func testShortTourPortuguese() { shortTour(language: "pt-BR", dark: false) }
    @MainActor func testShortTourIndonesian() { shortTour(language: "id", dark: false) }
    @MainActor func testShortTourUrduLight() { shortTour(language: "ur", dark: false) }
    @MainActor func testShortTourUrduDark() { shortTour(language: "ur", dark: true) }

    /// A library from a build with Face ID on (1.0 (8) and earlier): one confirmation moves its keys,
    /// then every recording opens and plays, and nothing asks again.
    @MainActor func testFaceIDLibraryMovesOnceThenOpensDirectly() {
        let app = launch(language: "en", extra: ["-SonaroUITestLocked"])
        let proceed = app.buttons["migration-continue"].firstMatch
        XCTAssertTrue(proceed.waitForExistence(timeout: 10), "one-time confirmation shown")
        XCTAssertFalse(rowTitle(app, "Weekly planning").exists, "nothing about recordings shown before it")
        snap(app, "en-light-00-key-move")
        proceed.tap()
        XCTAssertTrue(rowTitle(app, "Weekly planning").waitForExistence(timeout: 15), "library opens after the move")
        XCTAssertFalse(proceed.exists, "the confirmation is gone")
        rowTitle(app, "Interview with Sara").tap()
        let play = app.buttons["play-pause"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        XCTAssertTrue(waitUntil(timeout: 10) { play.isEnabled }, "a recording made under the Face ID key still plays")
        // Back to the foreground: no prompt again.
        XCUIDevice.shared.press(.home)
        sleep(1)
        app.activate()
        XCTAssertTrue(rowTitle(app, "Weekly planning").waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["migration-continue"].exists, "never asked again")
        app.terminate()
        let arabic = launch(language: "ar", extra: ["-SonaroUITestLocked"])
        XCTAssertTrue(arabic.buttons["migration-continue"].firstMatch.waitForExistence(timeout: 10))
        snap(arabic, "ar-light-00-key-move")
    }

    // MARK: - Inline player

    /// A tap opens the player inside the list (no new screen) and it plays, pauses, resumes, skips,
    /// changes speed and seeks on the waveform.
    @MainActor func testOpenAndPlayRecordingInline() {
        let app = launch(language: "en")
        let row = rowTitle(app, "Weekly planning")
        XCTAssertTrue(row.waitForExistence(timeout: 10), "seeded recording is listed")
        let screensBefore = app.navigationBars.count
        row.tap()
        let play = app.buttons["play-pause"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 10), "player opened inline")
        XCTAssertEqual(app.navigationBars.count, screensBefore, "no new screen was pushed")
        XCTAssertTrue(rowTitle(app, "Interview with Sara").exists, "the list is still on screen")
        XCTAssertTrue(waitUntil(timeout: 10) { play.isEnabled }, "recording loaded for playback")
        XCTAssertEqual(play.label, "Play")
        play.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { play.label == "Pause" }, "playback started")
        sleep(2)
        snap(app, "en-light-play-running")
        XCTAssertFalse(app.staticTexts["Playback could not start."].exists)
        app.buttons["Forward 15 seconds"].tap()
        app.buttons["Back 15 seconds"].tap()
        // The skips seek: tap Pause only once the player is playing again (run 68 tapped mid-seek and
        // the tap was lost).
        XCTAssertTrue(waitUntil(timeout: 5) { play.isEnabled && play.isHittable && play.label == "Pause" }, "playing after the skips")
        play.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { play.label == "Play" }, "playback paused")
        play.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { play.label == "Pause" }, "playback resumed")

        // Speed.
        let speed = app.buttons["speed"].firstMatch
        if speed.exists {
            speed.tap()
            let faster = app.buttons["1.5×"].firstMatch
            if faster.waitForExistence(timeout: 3) {
                faster.tap()
                XCTAssertTrue(waitUntil(timeout: 3) { app.buttons["speed"].firstMatch.label.contains("1.5") ||
                    app.staticTexts["1.5×"].exists }, "speed changed")
            } else {
                app.tap()
            }
        }

        // Seek on the waveform: the current time jumps to the middle.
        play.tap()
        let wave = app.descendants(matching: .any)["player-waveform"].firstMatch
        XCTAssertTrue(wave.exists, "player waveform")
        wave.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(waitUntil(timeout: 3) { (wave.value as? String) != "0:00" }, "seek moved the position")

        // Flags added while recording (seeded at 0:12 and 0:40) sit under the waveform; a tap jumps there.
        let flags = app.buttons.matching(identifier: "flag-mark")
        XCTAssertEqual(flags.count, 2, "both flags of the recording are shown")
        app.buttons["Flag at 0:12"].tap()
        XCTAssertTrue(waitUntil(timeout: 3) { (wave.value as? String) == "0:12" }, "tapping a flag seeks to it")
        snap(app, "en-light-player-flags")
    }

    /// Opening another recording closes the first and stops its playback; a second tap on the open
    /// row closes it.
    @MainActor func testOnlyOneRecordingOpenAndPlaying() {
        let app = launch(language: "en")
        let first = rowTitle(app, "Weekly planning")
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.tap()
        let play = app.buttons["play-pause"].firstMatch
        XCTAssertTrue(waitUntil(timeout: 10) { play.exists && play.isEnabled })
        play.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { play.label == "Pause" }, "first recording plays")

        rowTitle(app, "Interview with Sara").tap()
        XCTAssertTrue(waitUntil(timeout: 10) { app.buttons.matching(identifier: "play-pause").count == 1 },
                      "one player open")
        let second = app.buttons["play-pause"].firstMatch
        XCTAssertTrue(waitUntil(timeout: 10) { second.isEnabled })
        XCTAssertEqual(second.label, "Play", "the first recording stopped when the second opened")
        second.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { second.label == "Pause" }, "second recording plays")
        XCTAssertEqual(app.buttons.matching(identifier: "play-pause").count, 1, "never two players")

        // A tap on the open row's header (its name too) closes it.
        closeOpenRow(app)
        XCTAssertTrue(waitUntil(timeout: 5) { !app.buttons["play-pause"].exists }, "second tap closes the player")
    }

    /// The same inline player in Favorites, a folder, search results and Recently Deleted.
    @MainActor func testInlinePlayerInEveryList() {
        let app = launch(language: "en")
        XCTAssertTrue(rowTitle(app, "Weekly planning").waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["folders-toggle"].firstMatch.exists, "folders on the home screen")
        open(app, "scope-favorites")
        rowTitle(app, "Guitar idea").tap()
        XCTAssertTrue(app.buttons["play-pause"].waitForExistence(timeout: 10), "player in Favorites")
        back(app)
        open(app, "folder-Interviews")
        XCTAssertFalse(app.buttons["record-button"].exists, "no record button in a folder")
        snap(app, "en-light-07b-folder-no-record")
        rowTitle(app, "Interview with Sara").tap()
        XCTAssertTrue(app.buttons["play-pause"].waitForExistence(timeout: 10), "player in a folder")
        back(app)
        open(app, "scope-deleted")
        XCTAssertFalse(app.buttons["record-button"].exists, "no record button in Recently Deleted")
        snap(app, "en-light-08b-recently-deleted-no-record")
        rowTitle(app, "Old voice memo").tap()
        XCTAssertTrue(app.buttons["play-pause"].waitForExistence(timeout: 10), "preview in Recently Deleted")
        XCTAssertFalse(app.buttons["share"].exists, "deleted recordings are not shared")
        back(app)
        XCTAssertTrue(app.buttons["record-button"].waitForExistence(timeout: 5), "record button back on the home screen")
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("lecture")
        let result = rowTitle(app, "Lecture — Acoustics")
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        result.tap()
        XCTAssertTrue(app.buttons["play-pause"].waitForExistence(timeout: 10), "player in search results")
    }

    /// A long list: open a row far down (the list scrolls just enough to show its player), scroll with
    /// it open, then close it.
    @MainActor func testManyRecordingsScrollWithOpenPlayer() {
        let app = launch(language: "en", extra: ["-SonaroUITestManyRecordings"])
        XCTAssertTrue(rowTitle(app, "Weekly planning").waitForExistence(timeout: 30))
        let target = rowTitle(app, "Take 30")
        let record = app.buttons["record-button"].firstMatch
        // Find the row with slow swipes (a fast one flung it past the top in run 61), then move it
        // to the middle of the screen with exact drags that hold at the end (no fling): swipes alone
        // never landed it reliably clear of the bars (runs 42, 61, 65, 66).
        var wentAbove = false // last seen above the screen: it was scrolled past
        for _ in 0..<24 {
            let screen = app.windows.firstMatch.frame
            if target.exists {
                if target.frame.minY > screen.minY && target.frame.maxY < screen.maxY { break }
                wentAbove = target.frame.midY < screen.midY
            }
            if wentAbove { app.swipeDown(velocity: .slow) } else { app.swipeUp(velocity: .slow) }
        }
        XCTAssertTrue(target.exists, "row far down the list found")
        let top = app.windows.firstMatch.frame.minY + 260
        let clear = { target.isHittable && target.frame.minY > top
                      && (!record.exists || target.frame.maxY < record.frame.minY - 60) }
        for _ in 0..<3 where !clear() { dragToMiddle(app, target) }
        XCTAssertTrue(clear(), "row clear of the bars and the recorder")
        let before = target.frame.minY
        target.tap()
        let play = app.buttons["play-pause"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 10), "player opened far down the list")
        let title = app.descendants(matching: .any)["title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        // 1.0 (10): the list never scrolls by itself when a row opens; the name stays where it was.
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertEqual(title.frame.minY, before, accuracy: 1, "the row does not move when it opens")
        for _ in 0..<3 where !play.isHittable { dragToMiddle(app, play) }
        XCTAssertTrue(waitUntil(timeout: 3) { play.isHittable }, "player reachable by scrolling")
        snap(app, "en-light-21-long-list-open")
        app.swipeUp(velocity: .slow)
        app.swipeDown(velocity: .slow)
        // Rows scrolled out of view leave the accessibility tree: scroll back to the open row first.
        for step in 0..<9 where !title.exists {
            if step < 3 { app.swipeDown(velocity: .slow) } else { app.swipeUp(velocity: .slow) }
        }
        XCTAssertTrue(waitUntil(timeout: 3) { title.exists && app.buttons["play-pause"].exists }, "still open after scrolling")
        if title.isHittable { closeOpenRow(app) }
        XCTAssertTrue(waitUntil(timeout: 5) { !app.buttons["play-pause"].exists }, "closed")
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

        // Settings: no Advanced and no Diagnostics (removed in 1.0 (6) and 1.0 (7)); Language is there.
        let settings = app.buttons["settings"]
        if settings.waitForExistence(timeout: 3) {
            settings.tap()
            sleep(1)
            snap(app, "\(prefix)-04-settings")
            XCTAssertFalse(app.descendants(matching: .any)["advanced"].firstMatch.exists, "no Advanced page")
            XCTAssertFalse(app.descendants(matching: .any)["diagnostics"].firstMatch.exists, "no Diagnostics page")
            XCTAssertTrue(app.descendants(matching: .any)["language"].firstMatch.exists, "Language row")
            app.swipeUp()
            sleep(1)
            snap(app, "\(prefix)-05-settings-bottom")
            let done = app.buttons["done"].firstMatch
            if done.exists { done.tap() }
            sleep(1)
        }

        // Folders and collections, inline on the home screen.
        XCTAssertTrue(app.descendants(matching: .any)["folders-toggle"].firstMatch.exists, "folders on the home screen")
        setFolders(app, expanded: true)
        snap(app, "\(prefix)-02-folders")
        open(app, "scope-favorites")
        snap(app, "\(prefix)-06-favorites")
        back(app)
        open(app, "folder-Interviews")
        snap(app, "\(prefix)-07-folder")
        back(app)
        open(app, "scope-deleted")
        XCTAssertFalse(app.buttons["record-button"].exists, "no record button in Recently Deleted")
        snap(app, "\(prefix)-08-recently-deleted")
        back(app)

        // Inline player: collapsed row, then open.
        let row = rowTitle(app, "Weekly planning")
        XCTAssertTrue(row.waitForExistence(timeout: 5), "recording listed")
        row.tap()
        XCTAssertTrue(app.buttons["play-pause"].waitForExistence(timeout: 5), "inline player opens")
        sleep(2)
        snap(app, "\(prefix)-09-player-open")

        // Actions menu: no tags (removed in 1.0 (8)); Rename opens the rename sheet (cancelled).
        let more = app.buttons["more"].firstMatch
        if more.waitForExistence(timeout: 3) {
            more.tap()
            sleep(1)
            snap(app, "\(prefix)-12-menu")
            XCTAssertFalse(app.buttons["edit-details"].exists, "no tags item")
            if language == "en" { XCTAssertFalse(app.buttons["Tags"].exists, "no tags item") }
            let rename = language == "en" ? app.buttons["Rename"].firstMatch
                : language == "ar" ? app.buttons["إعادة تسمية"].firstMatch : app.buttons["rename"].firstMatch
            if rename.exists {
                rename.tap()
                sleep(1)
                snap(app, "\(prefix)-11-rename")
                let cancel = app.buttons["rename-cancel"].firstMatch
                if cancel.exists { cancel.tap() }
                sleep(1)
            } else {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap() // dismiss the menu
                sleep(1)
            }
        }

        // Closing the row.
        closeOpenRow(app)
        sleep(1)
        snap(app, "\(prefix)-10-player-closed")

        // Recording (only when the Simulator offers an input). The waveform shows the Debug-only
        // synthetic level source (`-SonaroUITestSyntheticLevels`); the recorded audio is the real input.
        let record = app.buttons["record-button"].firstMatch
        if record.waitForExistence(timeout: 3) {
            record.tap()
            sleep(3)
            snap(app, "\(prefix)-14-recording")
            let flag = app.buttons["flag"].firstMatch
            XCTAssertTrue(flag.exists, "flag button while recording")
            flag.tap()
            sleep(1)
            snap(app, "\(prefix)-14b-flagged")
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

    @MainActor private func shortTour(language: String, dark: Bool) {
        let prefix = "\(language)-\(dark ? "dark" : "light")"
        let app = launch(language: language, extra: [dark ? "-SonaroUITestDark" : "-SonaroUITestLight"])
        let row = rowTitle(app, "Weekly planning")
        XCTAssertTrue(row.waitForExistence(timeout: 15), "\(language): library listed")
        snap(app, "\(prefix)-01-home")
        row.tap()
        sleep(2)
        XCTAssertTrue(app.buttons["play-pause"].exists, "\(language): inline player")
        snap(app, "\(prefix)-09-player-open")
        closeOpenRow(app)
        sleep(1)
        let settings = app.buttons["settings"]
        if settings.waitForExistence(timeout: 3) {
            settings.tap()
            sleep(1)
            snap(app, "\(prefix)-04-settings")
            let done = app.buttons["done"].firstMatch
            if done.exists { done.tap() }
            sleep(1)
        }
        setFolders(app, expanded: true)
        snap(app, "\(prefix)-02-folders")
        open(app, "scope-deleted")
        XCTAssertFalse(app.buttons["record-button"].exists, "\(language): no record button in Recently Deleted")
        snap(app, "\(prefix)-08-recently-deleted")
        back(app)
        let record = app.buttons["record-button"].firstMatch
        if record.waitForExistence(timeout: 3) {
            record.tap()
            sleep(3)
            snap(app, "\(prefix)-14-recording")
            let stop = app.buttons["record-button"].firstMatch
            if stop.exists { stop.tap() }
            sleep(2)
        }
        app.terminate()
    }

    // MARK: - Record button, flag

    /// The record button keeps its ring and turns from a disc into the stop square only once audio
    /// really arrives, and back after saving; the flag button appears only while recording and adds
    /// a flag per tap without stopping anything. Element screenshots are kept as a sequence so the
    /// morph can be reviewed frame by frame (the Simulator captures a few frames, not every one).
    @MainActor func testRecordButtonMorphAndFlag() throws {
        let app = launch(language: "en")
        let record = app.buttons["record-button"].firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: 10))
        XCTAssertEqual(record.label, "Start recording")
        XCTAssertFalse(app.buttons["flag"].exists, "no flag button before recording")
        keep(record.screenshot(), "en-light-record-button-0-idle")
        record.tap()
        for frame in 1...4 { keep(record.screenshot(), "en-light-record-button-\(frame)-morph") }
        guard app.descendants(matching: .any)["live-waveform"].firstMatch.waitForExistence(timeout: 10) else {
            throw XCTSkip("This Simulator offers no audio input, so recording cannot start.")
        }
        XCTAssertTrue(waitUntil(timeout: 10) { record.label == "Stop and save recording" }, "stop square once audio arrives")
        sleep(1)
        keep(record.screenshot(), "en-light-record-button-5-stop")

        let flag = app.buttons["flag"].firstMatch
        XCTAssertTrue(flag.exists, "flag button while recording")
        flag.tap()
        XCTAssertTrue(waitUntil(timeout: 3) { (flag.value as? String) == "1 flag" }, "first flag added")
        flag.tap()
        XCTAssertTrue(waitUntil(timeout: 3) { (flag.value as? String) == "2 flags" }, "second flag added")
        XCTAssertEqual(record.label, "Stop and save recording", "flagging does not stop the recording")
        snap(app, "en-light-14c-two-flags")

        // Pause and resume stay in the app.
        app.buttons["pause.fill"].firstMatch.tap()
        XCTAssertTrue(app.buttons["play.fill"].waitForExistence(timeout: 3), "paused")
        app.buttons["play.fill"].firstMatch.tap()
        XCTAssertTrue(app.buttons["pause.fill"].waitForExistence(timeout: 3), "resumed")

        record.tap()
        XCTAssertTrue(waitUntil(timeout: 15) { record.label == "Start recording" }, "back to the disc after saving")
        sleep(1)
        keep(record.screenshot(), "en-light-record-button-6-saved")
        XCTAssertFalse(app.buttons["flag"].exists, "no flag button after recording")
    }

    /// Start latency in the Simulator (Debug readout, durations only): six starts from the record
    /// button, each stage from the tap's command to the first audio on disk. Prints median / p95 / max
    /// as PERF lines for the CI log. Simulator numbers are not iPhone numbers (docs/PERFORMANCE.md).
    @MainActor func testStartLatencySimulator() throws {
        let app = launch(language: "en")
        let record = app.buttons["record-button"].firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: 10))
        let readout = app.descendants(matching: .any)["debug-start-latency"].firstMatch
        var samples: [String: [Double]] = [:]
        for run in 0..<6 {
            record.tap()
            guard waitUntil(timeout: 10, { record.label == "Stop and save recording" }) else {
                if run == 0 { throw XCTSkip("This Simulator offers no audio input, so recording cannot start.") }
                XCTFail("start \(run) never confirmed real audio"); return
            }
            sleep(1) // first audio reaches the disk
            record.tap()
            XCTAssertTrue(waitUntil(timeout: 15) { record.label == "Start recording" }, "saved \(run)")
            XCTAssertTrue(waitUntil(timeout: 5) { readout.exists && readout.label.contains("persisted=") })
            for pair in readout.label.split(separator: " ") {
                let parts = pair.split(separator: "=")
                if parts.count == 2, let value = Double(parts[1]) { samples[String(parts[0]), default: []].append(value) }
            }
        }
        for stage in ["permission", "session", "key", "writer", "engine", "firstSamples", "persisted"] {
            let values = (samples[stage] ?? []).sorted()
            guard !values.isEmpty else { continue }
            let p95 = values[min(values.count - 1, Int((Double(values.count) * 0.95).rounded(.up)) - 1)]
            print(String(format: "PERF start %@ (Simulator, n=%d): median %.1f ms, p95 %.1f ms, max %.1f ms",
                         stage, values.count, values[values.count / 2], p95, values.last!))
        }
        XCTAssertEqual(samples["firstSamples"]?.count, 6, "every start measured to the first samples")
    }

    /// Folders live on the home screen (1.0 (10)): collapse and expand them, create one in place,
    /// move a recording into it, and open it (no record button inside).
    @MainActor func testFoldersOnHomeScreen() {
        let app = launch(language: "en")
        XCTAssertTrue(rowTitle(app, "Weekly planning").waitForExistence(timeout: 10))
        let toggle = app.descendants(matching: .any)["folders-toggle"].firstMatch
        let favorites = app.descendants(matching: .any)["scope-favorites"].firstMatch
        XCTAssertTrue(toggle.exists, "folders on the home screen")
        XCTAssertFalse(app.buttons["library"].exists, "no separate Folders button")
        XCTAssertFalse(favorites.exists, "collapsed (launch helper)")
        snap(app, "en-light-02b-folders-collapsed")
        toggle.tap()
        XCTAssertTrue(favorites.waitForExistence(timeout: 3), "folders expand")
        XCTAssertTrue(rowTitle(app, "Weekly planning").exists, "recordings stay in view")
        snap(app, "en-light-02c-folders-expanded")
        toggle.tap()
        XCTAssertTrue(waitUntil(timeout: 3) { !favorites.exists }, "folders collapse")
        toggle.tap()
        XCTAssertTrue(favorites.waitForExistence(timeout: 3), "folders expand again")

        app.descendants(matching: .any)["new-folder"].firstMatch.tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["record-button"].exists, "record button hidden while typing")
        field.typeText("Ideas")
        app.alerts.buttons["Create"].firstMatch.tap()
        let ideas = app.descendants(matching: .any)["folder-Ideas"].firstMatch
        XCTAssertTrue(ideas.waitForExistence(timeout: 5), "new folder on the home screen")
        XCTAssertTrue(app.buttons["record-button"].waitForExistence(timeout: 5), "record button back after typing")

        // Move a recording into it from the row's context menu.
        setFolders(app, expanded: false)
        let lecture = rowTitle(app, "Lecture — Acoustics")
        for _ in 0..<3 where !lecture.isHittable { app.swipeUp(velocity: .slow) }
        lecture.press(forDuration: 1.0)
        let move = app.buttons["Move to Folder"].firstMatch
        XCTAssertTrue(move.waitForExistence(timeout: 5))
        move.tap()
        let target = app.buttons["Ideas"].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        target.tap()
        sleep(1)
        for _ in 0..<3 where !toggle.isHittable { app.swipeDown(velocity: .slow) }
        open(app, "folder-Ideas")
        XCTAssertTrue(rowTitle(app, "Lecture — Acoustics").waitForExistence(timeout: 5), "moved into the folder")
        XCTAssertFalse(app.buttons["record-button"].exists, "no record button in a folder")
        snap(app, "en-light-07c-new-folder")
        back(app)
    }

    /// Opening a row never moves its name or date, the panel keeps its size once the waveform has
    /// loaded, and playing moves nothing in the list (only the time and the playhead change).
    @MainActor func testOpenRowStaysStill() {
        let app = launch(language: "en")
        let name = rowTitle(app, "Interview with Sara")
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        let below = rowTitle(app, "Guitar idea")
        let before = name.frame
        name.tap()
        let play = app.buttons["play-pause"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        let wave = app.descendants(matching: .any)["player-waveform"].firstMatch
        XCTAssertTrue(wave.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.6)
        let title = app.descendants(matching: .any)["title"].firstMatch
        XCTAssertEqual(title.frame.minY, before.minY, accuracy: 1, "the name stays where it was")
        let early = (wave: wave.frame, play: play.frame, below: below.frame)
        sleep(2) // waveform peaks and playback are loaded by now
        XCTAssertEqual(wave.frame, early.wave, "the waveform keeps its place and size after loading")
        XCTAssertEqual(play.frame, early.play, "controls do not move after loading")
        XCTAssertEqual(below.frame.minY, early.below.minY, accuracy: 1, "the next row does not move after loading")
        play.tap()
        sleep(2)
        XCTAssertEqual(play.frame, early.play, "playing moves nothing")
        XCTAssertEqual(below.frame.minY, early.below.minY, accuracy: 1, "the list stays still while playing")
        XCTAssertEqual(title.frame.minY, before.minY, accuracy: 1, "the name stays still while playing")
        play.tap()
        // Open another row: the first closes in the same motion, and the new name does not move.
        let other = rowTitle(app, "Weekly planning")
        let otherBefore = other.frame
        other.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { app.buttons["play-pause"].exists })
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertEqual(app.descendants(matching: .any)["title"].firstMatch.frame.minY, otherBefore.minY, accuracy: 1,
                       "switching rows keeps the new name in place")
        XCTAssertEqual(app.buttons.matching(identifier: "play-pause").count, 1, "one open row")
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

    /// Share from the open row: straight to the system share sheet with the exported copy (no notice
    /// or confirmation since 1.0 (9)), and again after the sheet closed.
    @MainActor func testShareFromInlinePlayer() {
        let app = launch(language: "en")
        let row = rowTitle(app, "Weekly planning")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let share = app.buttons["share"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 10), "Share in the inline player")
        share.tap()
        let sheet = app.descendants(matching: .any)["share-sheet"].firstMatch
        // The system sheet's own identifier is not always exposed; its actions are.
        let sheetShown = {
            sheet.exists || app.buttons["Save to Files"].exists || app.staticTexts["Save to Files"].exists
                || app.cells["Copy"].exists || app.buttons["Copy"].exists
        }
        XCTAssertTrue(waitUntil(timeout: 10) { sheetShown() }, "system share sheet shown with the exported copy")
        XCTAssertFalse(app.alerts.firstMatch.exists, "no notice or confirmation before sharing")
        sleep(2)
        snap(app, "en-light-18-share-sheet")
        XCTAssertFalse(app.alerts["Sharing failed"].exists, "export succeeded")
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
        XCTAssertTrue(again, "second share goes straight to the sheet")
        XCTAssertFalse(app.alerts.firstMatch.exists, "no notice on later shares either")
    }

    // MARK: - Face ID, rename, large text

    /// No app lock (1.0 (9)): the library opens at launch with no prompt, and Settings has no Face ID.
    @MainActor func testOpensWithoutAuthenticationAndNoFaceIDSetting() {
        let app = launch(language: "en")
        XCTAssertTrue(rowTitle(app, "Weekly planning").waitForExistence(timeout: 10), "library open at launch")
        XCTAssertFalse(app.buttons["migration-continue"].exists, "no confirmation without an old Face ID key")
        XCTAssertFalse(app.buttons["lock"].exists, "no manual lock button")
        app.buttons["settings"].tap()
        XCTAssertTrue(app.buttons["done"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.switches["faceid-toggle"].exists, "no Face ID setting")
        XCTAssertFalse(app.staticTexts["Face ID"].exists, "no Face ID row")
        snap(app, "en-light-settings-no-faceid")
    }

    /// The whole header opens the row: the name, the date, and the empty space beside them. Tapping
    /// the name never shows a keyboard; a second tap on the header closes the row.
    @MainActor func testWholeRowOpensAndNameNeverRenames() {
        let app = launch(language: "en")
        let name = rowTitle(app, "Weekly planning")
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        let before = name.frame
        name.tap()
        let play = app.buttons["play-pause"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 10), "a tap on the name opens the player")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "no keyboard from tapping the name")
        XCTAssertFalse(app.textFields["title-field"].exists, "no text field from tapping the name")
        let title = app.descendants(matching: .any)["title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.frame.minX, before.minX, accuracy: 1, "the name stays where it was")
        XCTAssertEqual(title.frame.minY, before.minY, accuracy: 2, "the name does not move when the row opens")
        title.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { !play.exists }, "a tap on the open row's name closes it")
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        // Empty space at the far side of the row, away from any text.
        let row = rowTitle(app, "Interview with Sara")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
            .withOffset(CGVector(dx: app.frame.width * 0.7, dy: row.frame.maxY + 8)).tap()
        XCTAssertTrue(app.buttons["play-pause"].firstMatch.waitForExistence(timeout: 10), "empty space in the row opens it")
        // Open and close quickly several times: always ends in a consistent state.
        for _ in 0..<4 {
            closeOpenRow(app)
            rowTitle(app, "Interview with Sara").tap()
        }
        XCTAssertTrue(waitUntil(timeout: 5) { app.buttons.matching(identifier: "play-pause").count == 1 }, "one player after fast taps")
        snap(app, "en-light-09c-after-fast-toggles")
    }

    /// Rename only from the menu: a small sheet with the whole name selected and the keyboard up;
    /// typing replaces it, Return saves, the new name shows everywhere and in search.
    @MainActor func testRenameFromMenu() {
        let app = launch(language: "en")
        let row = rowTitle(app, "Weekly planning")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let more = app.buttons["more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        more.tap()
        // Menu items are found by their visible label (identifiers do not always reach menu items).
        let rename = app.buttons["Rename"].firstMatch
        XCTAssertTrue(rename.waitForExistence(timeout: 5), "Rename in the row menu")
        rename.tap()
        let field = app.textFields["title-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "rename field")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "keyboard up at once")
        XCTAssertFalse(app.buttons["record-button"].exists, "record button hidden while typing")
        sleep(1)
        snap(app, "en-light-11b-rename-sheet")
        field.typeText("Team sync\n")
        XCTAssertTrue(waitUntil(timeout: 5) { !field.exists }, "sheet closed after saving")
        XCTAssertTrue(app.descendants(matching: .any)["title"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.descendants(matching: .any)["title"].firstMatch.label, "Team sync", "name replaced, not appended")
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("team")
        XCTAssertTrue(rowTitle(app, "Team sync").waitForExistence(timeout: 5), "search finds the new name")
    }

    /// Rename from the list's context menu, in Arabic.
    @MainActor func testRenameFromListArabic() {
        let app = launch(language: "ar")
        let row = rowTitle(app, "Interview with Sara")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.press(forDuration: 1.2)
        let rename = app.buttons["إعادة تسمية"].firstMatch
        XCTAssertTrue(rename.waitForExistence(timeout: 5), "Rename in the context menu")
        rename.tap()
        let field = app.textFields["title-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        // The sheet focuses the field itself; type only once the keyboard is up (run 68 typed while
        // the context menu was still closing, before focus arrived).
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "keyboard up")
        sleep(1)
        field.typeText("مقابلة سارة")
        snap(app, "ar-light-rename-sheet")
        app.buttons["rename-save"].firstMatch.tap()
        XCTAssertTrue(rowTitle(app, "مقابلة سارة").waitForExistence(timeout: 5), "Arabic name saved")
    }

    /// The record button never rides above the keyboard: it disappears while search is typing and
    /// comes back, with no empty space left, when the keyboard goes.
    @MainActor func testRecordButtonHiddenWhileKeyboardIsUp() {
        let app = launch(language: "en")
        let record = app.buttons["record-button"].firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: 10))
        let search = app.searchFields.firstMatch
        search.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(waitUntil(timeout: 3) { !record.exists }, "record button hidden while the keyboard is up")
        snap(app, "en-light-03b-search-keyboard")
        search.typeText("guitar\n") // Search: the keyboard goes away
        sleep(1)
        if app.keyboards.firstMatch.exists {
            app.swipeDown()
            sleep(1)
        }
        if !app.keyboards.firstMatch.exists {
            XCTAssertTrue(record.waitForExistence(timeout: 5), "record button back after the keyboard closed")
        }
        snap(app, "en-light-03c-search-done")
    }

    /// Largest accessibility text size: screenshots for overlap and truncation review.
    @MainActor func testLargeText() {
        let app = launch(language: "en", extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
        sleep(2)
        snap(app, "en-large-01-home")
        rowTitle(app, "Weekly planning").tap()
        sleep(2)
        snap(app, "en-large-09-player-open")
        app.terminate()
        let french = launch(language: "fr", extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        sleep(2)
        rowTitle(french, "Weekly planning").tap()
        sleep(2)
        snap(french, "fr-large-09-player-open")
    }

    // MARK: - Helpers

    /// A recording's name in a list (text with the button trait: it opens or closes the player).
    @MainActor private func rowTitle(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        let types = [XCUIElement.ElementType.button.rawValue, XCUIElement.ElementType.staticText.rawValue]
        return app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@ AND elementType IN %@", name, types))
            .firstMatch
    }

    @MainActor private func closeOpenRow(_ app: XCUIApplication) {
        let title = app.descendants(matching: .any)["title"].firstMatch
        guard title.exists else { return }
        title.tap() // the whole header toggles; the name never renames
    }

    /// Taps the switch itself (a tap on a row's label does not toggle it).
    @MainActor private func flip(_ toggle: XCUIElement) {
        let inner = toggle.switches.firstMatch
        if inner.exists { inner.tap() } else { toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
    }

    /// Taps a library row by identifier and waits for the pushed screen.
    @MainActor private func open(_ app: XCUIApplication, _ identifier: String) {
        let row = app.descendants(matching: .any)[identifier].firstMatch
        if (identifier.hasPrefix("scope-") || identifier.hasPrefix("folder-")) && !row.exists {
            setFolders(app, expanded: true)
        }
        XCTAssertTrue(row.waitForExistence(timeout: 5), "row \(identifier)")
        row.tap()
        sleep(2)
    }

    /// Back button of a pushed screen (never a home screen button), then waits for the pop.
    @MainActor private func back(_ app: XCUIApplication) {
        // The system back button ("BackButton"), wherever the device draws it (the navigation bar,
        // or a side column on wide iPhones). In a sheet the presenting screen's bar is still in the
        // tree: the sheet's bar comes last.
        let system = app.buttons.matching(identifier: "BackButton").allElementsBoundByIndex.last
        if let system, system.exists, system.isHittable {
            system.tap()
        } else if let bar = app.navigationBars.allElementsBoundByIndex.last {
            let button = bar.buttons.element(boundBy: 0)
            if button.exists, !["library", "settings", "done"].contains(button.identifier) { button.tap() }
        }
        sleep(2)
    }

    @MainActor private func launch(language: String, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-SonaroUITestSeed", "-SonaroUITestSyntheticLevels",
                               "-AppleLanguages", "(\(language))",
                               "-AppleLocale", Self.locales[language] ?? "en_US"] + extra
        // The previous test's app is still running. launch() kills it itself, and in CI runs 60 and
        // 62 that failed ("Failed to terminate … :0", a launch timeout) when the old instance was
        // still settling. End it here first, once it has settled, and wait until it is gone.
        if app.state != .notRunning && app.state != .unknown {
            _ = app.wait(for: .runningForeground, timeout: 5)
            app.terminate()
            _ = app.wait(for: .notRunning, timeout: 15)
        }
        app.launch()
        // Folders start collapsed in tests (the choice is remembered between runs), so every
        // recording row is on screen; `open` expands them when a test opens a folder tile.
        if !extra.contains("-SonaroUITestLocked") { setFolders(app, expanded: false) }
        return app
    }

    /// Shows or hides the folder tiles on the home screen.
    @MainActor private func setFolders(_ app: XCUIApplication, expanded: Bool) {
        // A targeted button query right after launch: a full-tree query here sometimes timed out
        // while the app was still laying out (CI runs 53 and 54, large text).
        _ = app.wait(for: .runningForeground, timeout: 10)
        let toggle = app.buttons["folders-toggle"].firstMatch
        guard toggle.waitForExistence(timeout: 10) else { return }
        // The tile is a NavigationLink (a button): a targeted query, not the full tree, which timed
        // out with 60 recordings in the list (CI run 58).
        let tile = app.buttons["scope-favorites"].firstMatch
        if tile.exists != expanded {
            toggle.tap()
            _ = waitUntil(timeout: 3) { tile.exists == expanded }
        }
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

    /// Scrolls so `element` sits in the middle of the screen: one exact drag that holds at the end,
    /// so the list does not glide on (a swipe flings by an unpredictable distance).
    @MainActor private func dragToMiddle(_ app: XCUIApplication, _ element: XCUIElement) {
        guard element.exists else { return }
        let window = app.windows.firstMatch
        let limit = window.frame.height * 0.35
        let dy = max(-limit, min(limit, window.frame.midY - element.frame.midY))
        guard abs(dy) > 8 else { return }
        let from = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: dy)),
                   withVelocity: .slow, thenHoldForDuration: 0.5)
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
