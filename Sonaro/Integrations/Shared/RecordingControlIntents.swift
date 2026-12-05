import AppIntents
import Foundation

// These intents are compiled into both the app and the widget extension so widgets, controls and the
// Live Activity can reference them. As AudioRecordingIntent / LiveActivityIntent, the system performs
// them in the app process (launching it in the background if needed). The extension copy never
// executes: under WIDGET_EXTENSION `perform()` has no engine to talk to.
//
// None of these intents reveals recordings: they only start, stop or annotate the active recording,
// which needs no authentication (writing uses only the library public key).

enum RecordingModeOption: String, AppEnum {
    case maximumQuality
    case studioPure

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Recording Mode"
    static let caseDisplayRepresentations: [RecordingModeOption: DisplayRepresentation] = [
        .maximumQuality: "Maximum Quality",
        .studioPure: "Studio Pure",
    ]
}

struct StartRecordingIntent: AudioRecordingIntent {
    static let title: LocalizedStringResource = "Start Recording"
    static let description = IntentDescription("Starts a new encrypted recording using the best quality the microphone provides.")

    /// Empty uses the default mode chosen in Sonaro's Settings.
    @Parameter(title: "Mode")
    var mode: RecordingModeOption?

    init() {}

    init(mode: RecordingModeOption?) {
        self.mode = mode
    }

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        try await RecordingCommands.start(mode)
        #endif
        return .result()
    }
}

struct ToggleRecordingIntent: AudioRecordingIntent {
    static let title: LocalizedStringResource = "Start or Stop Recording"
    static let description = IntentDescription("Starts a recording, or stops and saves the current one.")

    init() {}

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        try await RecordingCommands.toggle()
        #endif
        return .result()
    }
}

struct StopRecordingIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Recording"
    static let description = IntentDescription("Stops and saves the current recording.")

    init() {}

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await RecordingCommands.stop()
        #endif
        return .result()
    }
}

struct PauseRecordingIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause Recording"

    init() {}

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await RecordingCommands.pause()
        #endif
        return .result()
    }
}

struct ResumeRecordingIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Resume Recording"

    init() {}

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await RecordingCommands.resume()
        #endif
        return .result()
    }
}

struct AddMarkerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Add Marker"
    static let description = IntentDescription("Adds a marker at the current moment of the active recording.")

    init() {}

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await RecordingCommands.addMarker()
        #endif
        return .result()
    }
}
