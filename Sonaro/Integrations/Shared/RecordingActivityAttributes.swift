import ActivityKit
import Foundation

/// Live Activity model shared by the app (which starts and updates it, locally — no push) and the
/// widget extension (which draws it). Contains no recording names, content or other private data.
struct RecordingActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        enum Phase: String, Codable, Hashable {
            /// Shown for the moment between a background start command and the first audio: iOS
            /// requires the Live Activity of an `AudioRecordingIntent` to exist when recording begins.
            case starting
            case recording
            case paused
            case interrupted
            case saving
        }

        var phase: Phase
        /// Wall-clock instant that corresponds to 0:00 of recorded audio, so the system timer
        /// (Text(_:style: .timer)) counts the real recorded duration while recording.
        var timerStart: Date
        /// Recorded seconds at the time of the last update (shown frozen while paused).
        var elapsed: TimeInterval
    }
}
