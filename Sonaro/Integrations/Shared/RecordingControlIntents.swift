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
// The extension copy must never run: under WIDGET_EXTENSION there is no engine, so `perform()` reports
// an error instead of pretending to succeed (that silent success was the cause of the widget bug in
// 1.0 (4), see docs/WIDGET-BUG.md).
//
// None of these intents reveals recordings: they only start, stop or annotate the active recording,
// which needs no authentication (writing uses only the library public key).

struct RecordingIntentError: Error, CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource

    static let wrongProcess = RecordingIntentError(localizedStringResource: "Open Sonaro to record.")

    /// Called by the extension copy of an intent, which has no engine: fail loudly, never fake success.
    /// Records where the tap went, and switches the Home Screen widget to opening Sonaro (which
    /// records at once), so the next tap works even if iOS keeps sending the command here.
    static func refuseInExtension(_ command: String, isStart: Bool = false) throws {
        RecordingDiagnostics.record(.ranInWidgetExtension, command: command)
        if isStart {
            WidgetStartRoute.useOpeningApp()
            WidgetCenter.shared.reloadTimelines(ofKind: SharedRecorderState.widgetKind)
        }
        throw wrongProcess
    }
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
    static let title: LocalizedStringResource = "Start Recording"
    static let description = IntentDescription("Starts a new recording.")

    /// Empty uses the default mode chosen in Sonaro's Settings.
    @Parameter(title: "Mode")
    var mode: RecordingModeOption?

    init() {}

    init(mode: RecordingModeOption?) {
        self.mode = mode
    }

    func perform() async throws -> some IntentResult {
        #if WIDGET_EXTENSION
        try RecordingIntentError.refuseInExtension("StartRecording", isStart: true)
        #else
        try await RecordingCommands.start(mode, command: "StartRecording")
        #endif
        return .result()
    }
}

struct ToggleRecordingIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Start or Stop Recording"
    static let description = IntentDescription("Starts a recording, or stops and saves the current one.")

    init() {}

    func perform() async throws -> some IntentResult {
        #if WIDGET_EXTENSION
        try RecordingIntentError.refuseInExtension("ToggleRecording", isStart: true)
        #else
        try await RecordingCommands.toggle(command: "ToggleRecording")
        #endif
        return .result()
    }
}

/// Control Center / Lock Screen toggle: on starts a recording, off stops and saves it.
struct SetRecordingIntent: SetValueIntent, AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Record"
    static let isDiscoverable = false

    @Parameter(title: "Recording")
    var value: Bool

    init() {}

    func perform() async throws -> some IntentResult {
        #if WIDGET_EXTENSION
        try RecordingIntentError.refuseInExtension("ControlToggle", isStart: value)
        #else
        if value {
            try await RecordingCommands.start(nil, command: "ControlToggle")
        } else {
            await RecordingCommands.stop(command: "ControlToggle")
        }
        #endif
        return .result()
    }
}

struct StopRecordingIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Recording"
    static let description = IntentDescription("Stops and saves the current recording.")

    init() {}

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
    static let title: LocalizedStringResource = "Pause Recording"

    init() {}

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
    static let title: LocalizedStringResource = "Resume Recording"

    init() {}

    func perform() async throws -> some IntentResult {
        #if WIDGET_EXTENSION
        try RecordingIntentError.refuseInExtension("ResumeRecording")
        #else
        await RecordingCommands.resume(command: "ResumeRecording")
        #endif
        return .result()
    }
}

struct AddMarkerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Add Marker"
    static let description = IntentDescription("Adds a marker at the current moment of the active recording.")

    init() {}

    func perform() async throws -> some IntentResult {
        #if WIDGET_EXTENSION
        try RecordingIntentError.refuseInExtension("AddMarker")
        #else
        await RecordingCommands.addMarker(command: "AddMarker")
        #endif
        return .result()
    }
}
