import AppIntents
import Foundation

// Shortcuts, Siri, Spotlight and the Action Button (1.0 (11) fix).
//
// Root cause of "a Sonaro shortcut does not record" (1.0 (10)): the recording actions people found in
// the Shortcuts app were the intents in `Integrations/Shared`, which are compiled into BOTH the app and
// the widget extension (widgets and controls need the types). Both bundles therefore declared the same
// actions. Apple documents that, by default, the system may perform an intent in any target that
// contains it (`IntentExecutionTargets`); only iOS 27 lets an intent pin itself to the app. When the
// Shortcuts app ran the widget extension's copy, there was no engine: the start fell back to opening
// `sonaro://record` (only effective while Sonaro is already in front) and stop/pause/resume failed.
//
// Fix: the actions below exist only in the app target (this folder is not compiled into any
// extension), so there is exactly one copy and it always runs in the app process, on every iOS
// version. The shared widget/control intents are no longer discoverable in Shortcuts. Every action
// here reaches the one engine through `RecordingCommands`, reports success only from the engine's
// real state (a start only once real samples arrived), and throws a short, visible error otherwise:
// the Shortcuts app and Siri show it (unlike a control, which never shows errors).
//
// Older shortcuts that used the hidden widget actions keep their identity (the types still exist),
// but new shortcuts should use these actions.

/// Start Recording — background first (AudioRecordingIntent + Live Activity, as iOS requires), and
/// on iOS 26+ Sonaro comes to the front and records there when iOS refuses the background start.
struct ShortcutStartRecordingIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Start Recording"
    static let description = IntentDescription("Starts a new recording in Sonaro. Does nothing if Sonaro is already recording.")

    /// Empty uses the default mode chosen in Sonaro's Settings.
    @Parameter(title: "Mode")
    var mode: RecordingModeOption?

    init() {}

    @available(iOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = try await RecordingCommands.start(mode, command: "Shortcut.Start",
                                                        continueInForeground: { await continueToRecordInForeground() })
        return .result(dialog: outcome == .alreadyRecording ? "Already recording" : "Recording")
    }
}

/// Start or Stop (the iPhone Action Button's usual choice): starts, or stops and saves.
struct ShortcutToggleRecordingIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Start or Stop Recording"
    static let description = IntentDescription("Starts a recording, or stops and saves the current one.")

    init() {}

    @available(iOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        if AppServices.shared.engine.state.isActive {
            let stopped = await RecordingCommands.stop(command: "Shortcut.Toggle")
            return .result(dialog: stopped ? "Recording saved" : "Busy")
        }
        _ = try await RecordingCommands.start(nil, command: "Shortcut.Toggle",
                                              continueInForeground: { await continueToRecordInForeground() })
        return .result(dialog: "Recording")
    }
}

struct ShortcutStopRecordingIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Recording"
    static let description = IntentDescription("Stops and saves the current recording.")

    init() {}

    @available(iOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let stopped = await RecordingCommands.stop(command: "Shortcut.Stop")
        return .result(dialog: stopped ? "Recording saved" : "Not recording")
    }
}

struct ShortcutPauseRecordingIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause Recording"
    static let description = IntentDescription("Pauses the current recording.")

    init() {}

    @available(iOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let paused = await RecordingCommands.pause(command: "Shortcut.Pause")
        return .result(dialog: paused ? "Paused" : "Not recording")
    }
}

struct ShortcutResumeRecordingIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Resume Recording"
    static let description = IntentDescription("Continues a paused recording.")

    init() {}

    @available(iOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let resumed = await RecordingCommands.resume(command: "Shortcut.Resume")
        return .result(dialog: resumed ? "Recording" : "Nothing to resume")
    }
}

/// Flags the current moment (same as the recorder's flag button: an encrypted marker event).
struct ShortcutAddMarkerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Add Marker"
    static let description = IntentDescription("Flags the current moment of the recording.")

    init() {}

    @available(iOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let added = RecordingCommands.addMarker(command: "Shortcut.Marker")
        return .result(dialog: added ? "Flag added" : "Not recording")
    }
}

/// Phrases for Siri, Spotlight and the Shortcuts app (at most 10). People can assign any of these to
/// the Action Button (Settings › Action Button › Shortcut) or to Back Tap.
struct SonaroShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ShortcutStartRecordingIntent(),
                    phrases: ["Start recording with \(.applicationName)",
                              "Start a recording in \(.applicationName)",
                              "Record with \(.applicationName)"],
                    shortTitle: "Record",
                    systemImageName: "record.circle")
        AppShortcut(intent: ShortcutStopRecordingIntent(),
                    phrases: ["Stop recording with \(.applicationName)",
                              "Stop recording in \(.applicationName)",
                              "Save the \(.applicationName) recording"],
                    shortTitle: "Stop Recording",
                    systemImageName: "stop.circle")
        AppShortcut(intent: ShortcutToggleRecordingIntent(),
                    phrases: ["Toggle recording in \(.applicationName)"],
                    shortTitle: "Start or Stop",
                    systemImageName: "record.circle.fill")
        AppShortcut(intent: ShortcutAddMarkerIntent(),
                    phrases: ["Add a marker in \(.applicationName)",
                              "Flag this moment in \(.applicationName)"],
                    shortTitle: "Add Marker",
                    systemImageName: "flag")
        AppShortcut(intent: ShortcutPauseRecordingIntent(),
                    phrases: ["Pause recording in \(.applicationName)"],
                    shortTitle: "Pause",
                    systemImageName: "pause.circle")
        AppShortcut(intent: ShortcutResumeRecordingIntent(),
                    phrases: ["Resume recording in \(.applicationName)"],
                    shortTitle: "Resume",
                    systemImageName: "play.circle")
        AppShortcut(intent: GetRecordingStatusIntent(),
                    phrases: ["Is \(.applicationName) recording"],
                    shortTitle: "Recording Status",
                    systemImageName: "waveform")
        AppShortcut(intent: GetRecordingDurationIntent(),
                    phrases: ["How long is the \(.applicationName) recording"],
                    shortTitle: "Recording Duration",
                    systemImageName: "timer")
        AppShortcut(intent: OpenRecordingsIntent(),
                    phrases: ["Open my recordings in \(.applicationName)"],
                    shortTitle: "Open Sonaro",
                    systemImageName: "list.bullet")
    }
}
