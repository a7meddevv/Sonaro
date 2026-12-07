import AppIntents
import Foundation
import WidgetKit

// Recording intents of the Apple Watch app (1.0 (11)), compiled into the watch app AND the watch
// widget extension (complications, Smart Stack and Control Center need the types).
//
// Where they run: Apple documents that a control's intent runs in the widget extension unless it
// opens the app. The watch has no Live Activity a background recording could rely on, so every
// starting or stopping intent here OPENS Sonaro on the watch (`openAppWhenRun`, and on watchOS 26+
// `supportedModes = .foreground`), and the watch app performs it: one tap from a control, the
// Action Button, a complication or Shortcuts starts or stops the recording; recording then keeps
// running with the wrist down (audio background mode). watchOS 27 also pins them to the app
// (`allowedExecutionTargets = .main`). The extension copy never pretends: it does nothing itself.

enum WatchWidgetKinds {
    static let complication = "com.sonaro.recorder.watch.complication"
    static let smartStack = "com.sonaro.recorder.watch.smartstack"
    static let controlToggle = "com.sonaro.recorder.watch.control.toggle"
    static let controlStart = "com.sonaro.recorder.watch.control.start"
    static let controlStop = "com.sonaro.recorder.watch.control.stop"

    /// Opens the watch app and starts recording (no second tap).
    static let recordURL = URL(string: "sonaro://record")!
    /// Opens the watch app on the recorder.
    static let openURL = URL(string: "sonaro://recorder")!
}

struct WatchIntentError: Error, CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource
}

/// The work an intent asks the watch app to do. Set by the app at launch; nil in the extension.
@MainActor
enum WatchIntentRouter {
    static var start: (@MainActor (_ command: String) async throws -> Bool)?
    static var stop: (@MainActor (_ command: String) async -> Bool)?
    static var isRecording: (@MainActor () -> Bool)?
}

struct WatchStartRecordingIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Recording"
    static let description = IntentDescription("Starts a new recording on Apple Watch. Does nothing if Sonaro is already recording.")
    static let openAppWhenRun = true

    init() {}

    @available(watchOS 26.0, *)
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @available(watchOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let start = WatchIntentRouter.start else { throw WatchIntentError(localizedStringResource: "Open Sonaro to record.") }
        let started = try await start("Watch.Start")
        return .result(dialog: started ? "Recording" : "Already recording")
    }
}

struct WatchStopRecordingIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Recording"
    static let description = IntentDescription("Stops and saves the current recording on Apple Watch.")
    static let openAppWhenRun = true

    init() {}

    @available(watchOS 26.0, *)
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @available(watchOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let stop = WatchIntentRouter.stop else { throw WatchIntentError(localizedStringResource: "Open Sonaro to record.") }
        return .result(dialog: await stop("Watch.Stop") ? "Recording saved" : "Not recording")
    }
}

/// The Apple Watch Ultra Action Button's usual choice: the first press starts, the next stops and saves.
struct WatchToggleRecordingIntent: AppIntent {
    static let title: LocalizedStringResource = "Start or Stop Recording"
    static let description = IntentDescription("Starts a recording on Apple Watch, or stops and saves the current one.")
    static let openAppWhenRun = true

    init() {}

    @available(watchOS 26.0, *)
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @available(watchOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let start = WatchIntentRouter.start, let stop = WatchIntentRouter.stop,
              let isRecording = WatchIntentRouter.isRecording else {
            throw WatchIntentError(localizedStringResource: "Open Sonaro to record.")
        }
        if isRecording() {
            return .result(dialog: await stop("Watch.Toggle") ? "Recording saved" : "Busy")
        }
        _ = try await start("Watch.Toggle")
        return .result(dialog: "Recording")
    }
}

/// Control Center toggle on Apple Watch: on starts, off stops and saves.
struct WatchSetRecordingIntent: SetValueIntent {
    static let title: LocalizedStringResource = "Record"
    static let isDiscoverable = false
    static let openAppWhenRun = true

    @Parameter(title: "Recording")
    var value: Bool

    init() {}

    @available(watchOS 26.0, *)
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @available(watchOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let start = WatchIntentRouter.start, let stop = WatchIntentRouter.stop else {
            throw WatchIntentError(localizedStringResource: "Open Sonaro to record.")
        }
        if value { _ = try await start("Watch.Control") } else { _ = await stop("Watch.Control") }
        return .result()
    }
}
