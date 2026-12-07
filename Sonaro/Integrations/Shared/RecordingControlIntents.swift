import AppIntents
import Foundation
import WidgetKit

// These intents are compiled into both the app and the widget extension so widgets, controls and the
// Live Activity can reference them.
//
// Where they run: a widget or control button performs its intent in the widget extension unless the
// intent is one the system runs in the app. Every intent here is a `LiveActivityIntent`, which iOS
// performs in the app process (launching it in the background, without opening it). Starting
// intents are also `AudioRecordingIntent`s, which allows the microphone to start from the background
// as long as a Live Activity is started for it.
//
// iOS 27 and later: every intent here also declares `allowedExecutionTargets = .main`, so the system
// performs it only in the app process, never in the widget extension (the Record control in Control
// Center was the surface where iOS 18–26 could still pick the extension).
//
// iOS 26 and later: the starting intents also support the foreground (`supportedModes` =
// background + dynamic foreground). They try the background start first; if iOS refuses it (no Live
// Activity, microphone not yet allowed, audio session refused), they bring Sonaro to the front with
// `continueInForeground` and record there at once (1.0 (10) fix for "nothing happens from Control
// Center outside the app": a control's error is never shown, so a refused background start looked
// like nothing at all).
//
// The extension copy must never pretend to succeed: under WIDGET_EXTENSION there is no engine. A start
// that lands there opens Sonaro with `sonaro://record` (the app starts recording at once, no second
// tap); stop, pause and resume report an error. That silent success was the cause of the widget bug
// in 1.0 (4), see docs/WIDGET-BUG.md.
//
// 1.0 (11): none of these is discoverable in Shortcuts, Siri or Spotlight any more. They are compiled
// into two bundles, and the Shortcuts app could run the extension's copy (no engine); people now get
// the app-only actions in `Integrations/AppIntents/ShortcutIntents.swift` instead.
//
// None of these intents reveals recordings: they only start, stop or annotate the active recording,
// which needs no authentication (writing uses only the library public key).

struct RecordingIntentError: Error, CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource

    static let wrongProcess = RecordingIntentError(localizedStringResource: "Open Sonaro to record.")

    /// Called by the extension copy of an intent, which has no engine: fail loudly, never fake success.
    /// Records where the tap went, and switches the Home Screen widget to opening Sonaro (which
    /// records at once), so the next tap works even if iOS keeps sending the command here.
    static func refuseInExtension(_ command: String) throws -> Never {
        RecordingDiagnostics.record(.ranInWidgetExtension, command: command)
        throw wrongProcess
    }

    /// A start that iOS ran in the extension: open Sonaro, which starts recording at once (one tap
    /// from the person's point of view), and let the Home Screen widget open the app from now on.
    static func openAppToRecord(_ command: String) -> OpenURLIntent {
        RecordingDiagnostics.record(.ranInWidgetExtension, command: command)
        WidgetStartRoute.useOpeningApp()
        WidgetCenter.shared.reloadTimelines(ofKind: SharedRecorderState.widgetKind)
        return OpenURLIntent(recordURL)
    }

    static let recordURL = URL(string: "sonaro://record")!
}

enum RecordingModeOption: String, AppEnum {
    case maximumQuality
    case studioPure

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Recording Mode"
    static let caseDisplayRepresentations: [RecordingModeOption: DisplayRepresentation] = [
        .maximumQuality: "Standard",
        .studioPure: "Unprocessed",
    ]
}

struct StartRecordingIntent: AudioRecordingIntent, LiveActivityIntent {
    /// Widgets, controls and the Live Activity only. Shortcuts and Siri use the app-only actions in
    /// `ShortcutIntents.swift` (one copy, always in the app process; see the note there).
    static let isDiscoverable = false
    static let title: LocalizedStringResource = "Start Recording"
    static let description = IntentDescription("Starts a new recording.")

    /// Empty uses the default mode chosen in Sonaro's Settings.
    @Parameter(title: "Mode")
    var mode: RecordingModeOption?

    init() {}

    /// iOS 27: only the app process performs it (see the note at the top of this file).
    @available(iOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    /// iOS 26: may come to the front when a background start is refused (see the note at the top).
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    init(mode: RecordingModeOption?) {
        self.mode = mode
    }

    func perform() async throws -> some IntentResult {
        #if WIDGET_EXTENSION
        _ = await continueToRecordInForeground()
        return .result(opensIntent: RecordingIntentError.openAppToRecord("StartRecording"))
        #else
        try await RecordingCommands.start(mode, command: "StartRecording",
                                          continueInForeground: { await continueToRecordInForeground() })
        return .result()
        #endif
    }
}

struct ToggleRecordingIntent: AudioRecordingIntent, LiveActivityIntent {
    /// Widgets, controls and the Live Activity only. Shortcuts and Siri use the app-only actions in
    /// `ShortcutIntents.swift` (one copy, always in the app process; see the note there).
    static let isDiscoverable = false
    static let title: LocalizedStringResource = "Start or Stop Recording"
    static let description = IntentDescription("Starts a recording, or stops and saves the current one.")

    init() {}

    /// iOS 27: only the app process performs it (see the note at the top of this file).
    @available(iOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    /// iOS 26: may come to the front when a background start is refused (see the note at the top).
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    func perform() async throws -> some IntentResult {
        #if WIDGET_EXTENSION
        _ = await continueToRecordInForeground()
        return .result(opensIntent: RecordingIntentError.openAppToRecord("ToggleRecording"))
        #else
        try await RecordingCommands.toggle(command: "ToggleRecording",
                                           continueInForeground: { await continueToRecordInForeground() })
        return .result()
        #endif
    }
}

/// Control Center / Lock Screen toggle: on starts a recording, off stops and saves it.
struct SetRecordingIntent: SetValueIntent, AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Record"
    static let isDiscoverable = false

    @Parameter(title: "Recording")
    var value: Bool

    init() {}

    /// iOS 27: only the app process performs it (see the note at the top of this file).
    @available(iOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    /// iOS 26: may come to the front when a background start is refused (see the note at the top).
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    func perform() async throws -> some IntentResult {
        #if WIDGET_EXTENSION
        // Turning on opens Sonaro to record; turning off cannot be done from here (no engine).
        guard value else { try RecordingIntentError.refuseInExtension("ControlToggle") }
        _ = await continueToRecordInForeground()
        return .result(opensIntent: RecordingIntentError.openAppToRecord("ControlToggle"))
        #else
        if value {
            try await RecordingCommands.start(nil, command: "ControlToggle",
                                              continueInForeground: { await continueToRecordInForeground() })
        } else {
            await RecordingCommands.stop(command: "ControlToggle")
        }
        return .result()
        #endif
    }
}

struct StopRecordingIntent: LiveActivityIntent {
    /// Widgets, controls and the Live Activity only. Shortcuts and Siri use the app-only actions in
    /// `ShortcutIntents.swift` (one copy, always in the app process; see the note there).
    static let isDiscoverable = false
    static let title: LocalizedStringResource = "Stop Recording"
    static let description = IntentDescription("Stops and saves the current recording.")

    init() {}

    /// iOS 27: only the app process performs it (see the note at the top of this file).
    @available(iOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    func perform() async throws -> some IntentResult {
        #if WIDGET_EXTENSION
        try RecordingIntentError.refuseInExtension("StopRecording")
        #else
        await RecordingCommands.stop(command: "StopRecording")
        #endif
        return .result()
    }
}

struct PauseRecordingIntent: LiveActivityIntent {
    /// Widgets, controls and the Live Activity only. Shortcuts and Siri use the app-only actions in
    /// `ShortcutIntents.swift` (one copy, always in the app process; see the note there).
    static let isDiscoverable = false
    static let title: LocalizedStringResource = "Pause Recording"

    init() {}

    /// iOS 27: only the app process performs it (see the note at the top of this file).
    @available(iOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    func perform() async throws -> some IntentResult {
        #if WIDGET_EXTENSION
        try RecordingIntentError.refuseInExtension("PauseRecording")
        #else
        await RecordingCommands.pause(command: "PauseRecording")
        #endif
        return .result()
    }
}

struct ResumeRecordingIntent: LiveActivityIntent {
    /// Widgets, controls and the Live Activity only. Shortcuts and Siri use the app-only actions in
    /// `ShortcutIntents.swift` (one copy, always in the app process; see the note there).
    static let isDiscoverable = false
    static let title: LocalizedStringResource = "Resume Recording"

    init() {}

    /// iOS 27: only the app process performs it (see the note at the top of this file).
    @available(iOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    func perform() async throws -> some IntentResult {
        #if WIDGET_EXTENSION
        try RecordingIntentError.refuseInExtension("ResumeRecording")
        #else
        await RecordingCommands.resume(command: "ResumeRecording")
        #endif
        return .result()
    }
}

extension AppIntent {
    /// iOS 26+: brings Sonaro to the front without asking (`alwaysConfirm: false`) when the system
    /// allows it for this run. False before iOS 26 or when iOS does not allow it now (then the caller
    /// reports the error instead of failing silently).
    @MainActor
    func continueToRecordInForeground() async -> Bool {
        guard #available(iOS 26.0, *) else { return false }
        guard systemContext.currentMode.canContinueInForeground else { return false }
        do {
            try await continueInForeground(nil, alwaysConfirm: false)
            return true
        } catch {
            return false
        }
    }
}
