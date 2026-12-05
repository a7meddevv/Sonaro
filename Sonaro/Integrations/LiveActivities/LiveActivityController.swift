import ActivityKit
import Foundation

/// Mirrors the engine's real state into one Live Activity (lock screen + Dynamic Island).
/// Local updates only — no push token is ever requested. Required by AudioRecordingIntent: a
/// recording started from a shortcut or control must have a Live Activity or iOS stops it.
@MainActor
final class LiveActivityController {
    private var activity: Activity<RecordingActivityAttributes>?

    init() {
        // A crash or force quit can leave an activity behind; it would show a recording that no longer exists.
        let stale = Activity<RecordingActivityAttributes>.activities
        Task {
            for activity in stale { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    func engineDidChange(state: RecorderState, recordedSeconds: TimeInterval) {
        let phase: RecordingActivityAttributes.ContentState.Phase
        switch state {
        case .recording: phase = .recording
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
            activity = try? Activity.request(attributes: RecordingActivityAttributes(), content: content, pushType: nil)
        }
    }

    private func end() {
        guard let activity else { return }
        self.activity = nil
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }
}
