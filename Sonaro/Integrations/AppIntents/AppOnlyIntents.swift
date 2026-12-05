import AppIntents
import Foundation

/// Opens the app. The library stays behind Face ID / passcode as usual — this intent never
/// reveals recordings by itself.
struct OpenRecordingsIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Recordings"
    static let openAppWhenRun = true

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        .result()
    }
}

/// Reports only whether a recording is running and how long it is. No names or content.
struct GetRecordingStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Recording Status"
    static let description = IntentDescription("Tells whether Sonaro is recording and for how long. Never reveals recording names or content.")

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let engine = AppServices.shared.engine
        let duration = engine.recordedSeconds.clockString
        let text: String
        switch engine.state {
        case .recording: text = String(localized: "Recording · \(duration)")
        case .paused: text = String(localized: "Paused · \(duration)")
        case .interrupted: text = String(localized: "Interrupted · \(duration)")
        case .preparing, .finalizing: text = String(localized: "Busy")
        case .idle, .failed: text = String(localized: "Not recording")
        }
        return .result(value: text, dialog: "\(text)")
    }
}

struct GetRecordingDurationIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Recording Duration"
    static let description = IntentDescription("Returns the length of the active recording in seconds (0 when not recording).")

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Double> {
        let engine = AppServices.shared.engine
        return .result(value: engine.state.isActive ? engine.recordedSeconds : 0)
    }
}

/// Phrases for Siri, Spotlight and the Shortcuts app. Users can assign any of these to the Action
/// Button or to Back Tap (Settings › Accessibility › Touch › Back Tap).
struct SonaroShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartRecordingIntent(),
                    phrases: ["Start a recording in \(.applicationName)",
                              "Record with \(.applicationName)",
                              "Start \(\.$mode) recording in \(.applicationName)"],
                    shortTitle: "Record",
                    systemImageName: "record.circle")
        AppShortcut(intent: StopRecordingIntent(),
                    phrases: ["Stop recording in \(.applicationName)",
                              "Save the \(.applicationName) recording"],
                    shortTitle: "Stop Recording",
                    systemImageName: "stop.circle")
        AppShortcut(intent: ToggleRecordingIntent(),
                    phrases: ["Toggle recording in \(.applicationName)"],
                    shortTitle: "Start or Stop",
                    systemImageName: "record.circle.fill")
        AppShortcut(intent: AddMarkerIntent(),
                    phrases: ["Add a marker in \(.applicationName)",
                              "Mark this moment in \(.applicationName)"],
                    shortTitle: "Add Marker",
                    systemImageName: "flag")
        AppShortcut(intent: PauseRecordingIntent(),
                    phrases: ["Pause recording in \(.applicationName)"],
                    shortTitle: "Pause",
                    systemImageName: "pause.circle")
        AppShortcut(intent: ResumeRecordingIntent(),
                    phrases: ["Resume recording in \(.applicationName)"],
                    shortTitle: "Resume",
                    systemImageName: "play.circle")
        AppShortcut(intent: GetRecordingStatusIntent(),
                    phrases: ["Is \(.applicationName) recording"],
                    shortTitle: "Recording Status",
                    systemImageName: "waveform")
        AppShortcut(intent: OpenRecordingsIntent(),
                    phrases: ["Open my recordings in \(.applicationName)"],
                    shortTitle: "Open Recordings",
                    systemImageName: "list.bullet")
    }
}
