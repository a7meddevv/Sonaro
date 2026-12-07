import AppIntents
import Foundation

// Shortcuts, Siri and the Apple Watch Ultra Action Button on the watch (1.0 (11)). These act on the
// recording made WITH THE WATCH'S microphone. (Recording on the iPhone is controlled from the watch
// app's iPhone page, never by switching microphones silently.) They exist only in the watch app.

struct WatchPauseRecordingIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause Recording"
    static let description = IntentDescription("Pauses the current recording on Apple Watch.")

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let engine = WatchServices.shared.engine
        guard engine.state == .recording else { return .result(dialog: "Not recording") }
        engine.pause()
        return .result(dialog: engine.state == .paused ? "Paused" : "Busy")
    }
}

struct WatchResumeRecordingIntent: AppIntent {
    static let title: LocalizedStringResource = "Resume Recording"
    static let description = IntentDescription("Continues a paused recording on Apple Watch.")

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let engine = WatchServices.shared.engine
        guard engine.state == .paused || engine.state == .interrupted else { return .result(dialog: "Nothing to resume") }
        engine.resume()
        return .result(dialog: engine.state == .recording ? "Recording" : "Busy")
    }
}

struct WatchAddMarkerIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Marker"
    static let description = IntentDescription("Flags the current moment of the recording on Apple Watch.")

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let engine = WatchServices.shared.engine
        guard engine.state == .recording || engine.state == .paused else { return .result(dialog: "Not recording") }
        engine.addMarker()
        return .result(dialog: "Flag added")
    }
}

struct WatchGetRecordingStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Recording Status"
    static let description = IntentDescription("Tells whether Sonaro is recording on Apple Watch and for how long. Never reveals recording names or content.")

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let engine = WatchServices.shared.engine
        let duration = WatchFormat.clock(engine.capturedSeconds)
        let text: String
        switch engine.state {
        case .recording: text = engine.hasAudio ? String(localized: "Recording · \(duration)") : String(localized: "Busy")
        case .paused: text = String(localized: "Paused · \(duration)")
        case .interrupted: text = String(localized: "Interrupted · \(duration)")
        case .preparing, .finalizing: text = String(localized: "Busy")
        case .idle, .failed: text = String(localized: "Not recording")
        }
        return .result(value: text, dialog: "\(text)")
    }
}

struct WatchGetRecordingDurationIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Recording Duration"
    static let description = IntentDescription("Returns the length of the active recording in seconds (0 when not recording).")

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Double> {
        let engine = WatchServices.shared.engine
        return .result(value: engine.state.isActive ? engine.capturedSeconds : 0)
    }
}

struct WatchOpenSonaroIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Sonaro"
    static let description = IntentDescription("Opens Sonaro on Apple Watch.")
    static let openAppWhenRun = true

    init() {}

    @available(watchOS 26.0, *)
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @MainActor
    func perform() async throws -> some IntentResult { .result() }
}

/// Phrases for Siri on Apple Watch and the watch's Shortcuts app (at most 10). The Ultra's Action
/// Button runs any of them (Settings › Action Button › Shortcut; see docs/WATCH.md).
struct SonaroWatchShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: WatchStartRecordingIntent(),
                    phrases: ["Start recording with \(.applicationName)",
                              "Start a recording in \(.applicationName)",
                              "Record with \(.applicationName)"],
                    shortTitle: "Record",
                    systemImageName: "record.circle")
        AppShortcut(intent: WatchStopRecordingIntent(),
                    phrases: ["Stop recording with \(.applicationName)",
                              "Stop recording in \(.applicationName)",
                              "Save the \(.applicationName) recording"],
                    shortTitle: "Stop Recording",
                    systemImageName: "stop.circle")
        AppShortcut(intent: WatchToggleRecordingIntent(),
                    phrases: ["Toggle recording in \(.applicationName)"],
                    shortTitle: "Start or Stop",
                    systemImageName: "record.circle.fill")
        AppShortcut(intent: WatchAddMarkerIntent(),
                    phrases: ["Add a marker in \(.applicationName)",
                              "Flag this moment in \(.applicationName)"],
                    shortTitle: "Add Marker",
                    systemImageName: "flag")
        AppShortcut(intent: WatchPauseRecordingIntent(),
                    phrases: ["Pause recording in \(.applicationName)"],
                    shortTitle: "Pause",
                    systemImageName: "pause.circle")
        AppShortcut(intent: WatchResumeRecordingIntent(),
                    phrases: ["Resume recording in \(.applicationName)"],
                    shortTitle: "Resume",
                    systemImageName: "play.circle")
        AppShortcut(intent: WatchGetRecordingStatusIntent(),
                    phrases: ["Is \(.applicationName) recording"],
                    shortTitle: "Recording Status",
                    systemImageName: "waveform")
        AppShortcut(intent: WatchGetRecordingDurationIntent(),
                    phrases: ["How long is the \(.applicationName) recording"],
                    shortTitle: "Recording Duration",
                    systemImageName: "timer")
        AppShortcut(intent: WatchOpenSonaroIntent(),
                    phrases: ["Open my recordings in \(.applicationName)"],
                    shortTitle: "Open Sonaro",
                    systemImageName: "list.bullet")
    }
}
