import Foundation
import WidgetKit

/// The recorder state as last published by the app, for widgets and controls (which run in another
/// process). Stored in the App Group `group.com.sonaro.recorder`.
///
/// Holds only what a Home Screen widget may show: the phase, the recorded duration, and two
/// capability flags. Never keys, names, content, or anything about saved recordings.
/// Written only by the app, after the engine has really changed state — so a widget never shows
/// "Recording" before recording has started.
struct SharedRecorderState: Codable, Equatable, Sendable {
    enum Phase: String, Codable, Sendable {
        case idle
        case starting
        case recording
        case paused
        case interrupted
        case saving
    }

    var phase: Phase = .idle
    /// Wall-clock instant corresponding to 0:00 of recorded audio (valid while recording).
    var timerStart: Date?
    /// Recorded seconds at the last update (shown frozen while paused).
    var elapsed: TimeInterval = 0
    /// Microphone access has been granted. Unknown (nil) until the app has run once.
    var microphoneAllowed: Bool?
    /// Live Activities are allowed for Sonaro (required to record from the background).
    var liveActivitiesEnabled: Bool = true

    var isActive: Bool { phase != .idle }

    /// The widget can start a recording in the background only when iOS will allow it: microphone
    /// already granted and Live Activities on. Otherwise it opens the app, which starts recording.
    var canRecordInBackground: Bool { microphoneAllowed == true && liveActivitiesEnabled }

    static let appGroup = "group.com.sonaro.recorder"
    private static let key = "recorder.state.v1"

    static func read() -> SharedRecorderState {
        guard let defaults = UserDefaults(suiteName: appGroup), let data = defaults.data(forKey: key),
              let state = try? JSONDecoder().decode(SharedRecorderState.self, from: data) else {
            return SharedRecorderState()
        }
        return state
    }

    func write() {
        guard let defaults = UserDefaults(suiteName: Self.appGroup), let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key)
    }

    static let widgetKind = "com.sonaro.recorder.widget.record"
    static let lockScreenKind = "com.sonaro.recorder.widget.lockscreen"
    static let controlKind = "com.sonaro.recorder.control.record"
}
