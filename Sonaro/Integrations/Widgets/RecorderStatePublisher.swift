import ActivityKit
import AVFAudio
import Foundation
import WidgetKit

/// Publishes the engine's real state to widgets and controls through the App Group, then asks
/// WidgetKit to redraw them. Called after every engine transition and when the app becomes active
/// (microphone or Live Activity permission may have changed in Settings).
@MainActor
enum RecorderStatePublisher {
    private static var last: SharedRecorderState?

    /// `hasAudio`: real samples have arrived. Until then a running engine is published as starting.
    static func publish(state: RecorderState, recordedSeconds: TimeInterval, hasAudio: Bool) {
        var shared = SharedRecorderState()
        switch state {
        case .idle, .failed: shared.phase = .idle
        case .preparing: shared.phase = .starting
        case .recording: shared.phase = hasAudio ? .recording : .starting
        case .paused: shared.phase = .paused
        case .interrupted: shared.phase = .interrupted
        case .finalizing: shared.phase = .saving
        }
        shared.elapsed = recordedSeconds
        shared.timerStart = shared.phase == .recording ? Date().addingTimeInterval(-recordedSeconds) : nil
        switch AVAudioApplication.shared.recordPermission {
        case .granted: shared.microphoneAllowed = true
        case .denied: shared.microphoneAllowed = false
        default: shared.microphoneAllowed = nil
        }
        shared.liveActivitiesEnabled = ActivityAuthorizationInfo().areActivitiesEnabled

        guard shared != last else { return }
        last = shared
        shared.write()
        reloadWidgets()
    }

    static func reloadWidgets() {
        WidgetCenter.shared.reloadTimelines(ofKind: SharedRecorderState.widgetKind)
        WidgetCenter.shared.reloadTimelines(ofKind: SharedRecorderState.lockScreenKind)
        ControlCenter.shared.reloadControls(ofKind: SharedRecorderState.controlKind)
    }
}
