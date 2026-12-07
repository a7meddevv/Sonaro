import AppIntents
import Foundation

/// Opens the app on the recordings list. Sonaro has no app lock since 1.0 (9), so from the Lock
/// Screen (Action Button, Siri) iOS first asks for the iPhone's own unlock: the list is never shown
/// on a locked iPhone.
struct OpenRecordingsIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Sonaro"
    static let description = IntentDescription("Opens Sonaro on your recordings.")
    static let openAppWhenRun = true

    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .foreground(.immediate) }
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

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
        let duration = engine.capturedSeconds.clockString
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
        return .result(value: engine.state.isActive ? engine.capturedSeconds : 0)
    }
}
