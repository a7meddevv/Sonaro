import ActivityKit
import Foundation

/// Mirrors the engine's real state into one Live Activity (Lock Screen + Dynamic Island).
/// Local updates only — no push token is ever requested. Required by AudioRecordingIntent: a
/// recording started from a widget, control or shortcut must have a Live Activity or iOS stops it.
@MainActor
final class LiveActivityController {
    private var activity: Activity<RecordingActivityAttributes>?

    var isRunning: Bool { activity != nil }

    init() {
        // A crash or force quit can leave an activity behind; it would show a recording that no longer exists.
        let stale = Activity<RecordingActivityAttributes>.activities
        Task {
            for activity in stale { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    enum StartError: Error {
        case disabled
    }

    /// Background start: shows "Starting…" before the microphone is switched on, so the activity that
    /// iOS requires for a background recording already exists when audio begins. Throws when iOS
    /// refuses (Live Activities off, or not allowed in this context): then nothing is recorded.
    func beginStarting() throws {
        guard activity == nil else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { throw StartError.disabled }
        let content = ActivityContent(
            state: RecordingActivityAttributes.ContentState(phase: .starting, timerStart: Date(), elapsed: 0),
            staleDate: nil)
        activity = try Activity.request(attributes: RecordingActivityAttributes(), content: content, pushType: nil)
    }

    /// `hasAudio`: real samples have arrived; until then the activity says "Starting…".
    func engineDidChange(state: RecorderState, recordedSeconds: TimeInterval, hasAudio: Bool) {
        let phase: RecordingActivityAttributes.ContentState.Phase
        switch state {
        case .recording: phase = hasAudio ? .recording : .starting
        case .paused: phase = .paused
        case .interrupted: phase = .interrupted
        case .finalizing: phase = .saving
        case .preparing: return
        case .idle, .failed:
            end()
            return
        }
        let content = ActivityContent(
            state: RecordingActivityAttributes.ContentState(phase: phase,
                                                            timerStart: Date().addingTimeInterval(-recordedSeconds),
                                                            elapsed: recordedSeconds),
            staleDate: nil)

        if let activity {
            Task { await activity.update(content) }
        } else if phase == .recording, ActivityAuthorizationInfo().areActivitiesEnabled {
            // Started in the app: the activity is a convenience (the app is on screen), so a refusal
            // is not an error here.
            activity = try? Activity.request(attributes: RecordingActivityAttributes(), content: content, pushType: nil)
        }
    }

    func end() {
        guard let activity else { return }
        self.activity = nil
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }
}
