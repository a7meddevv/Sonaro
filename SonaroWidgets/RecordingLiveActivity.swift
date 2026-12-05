import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// Lock Screen and Dynamic Island presentation of the active recording. The duration uses the
/// system timer (no app wake-ups); no waveform is drawn because live samples are not available
/// here and a fake one would be dishonest.
struct RecordingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RecordingActivityAttributes.self) { context in
            LockScreenActivityView(state: context.state)
                .activityBackgroundTint(nil)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    PhaseLabel(phase: context.state.phase)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    DurationText(state: context.state)
                        .font(.title3.monospacedDigit().weight(.semibold))
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ActivityControls(phase: context.state.phase)
                        .padding(.top, 4)
                }
            } compactLeading: {
                Image(systemName: context.state.phase == .recording ? "mic.fill" : "pause.fill")
                    .foregroundStyle(WidgetStyle.red)
            } compactTrailing: {
                DurationText(state: context.state)
                    .monospacedDigit()
                    .frame(maxWidth: 52)
            } minimal: {
                Image(systemName: "mic.fill")
                    .foregroundStyle(WidgetStyle.red)
            }
        }
    }
}

private struct LockScreenActivityView: View {
    var state: RecordingActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                PhaseLabel(phase: state.phase)
                Spacer()
                DurationText(state: state)
                    .font(.title2.monospacedDigit().weight(.semibold))
            }
            ActivityControls(phase: state.phase)
        }
        .padding(16)
    }
}

private struct PhaseLabel: View {
    var phase: RecordingActivityAttributes.ContentState.Phase

    var body: some View {
        HStack(spacing: 6) {
            switch phase {
            case .recording:
                Circle().fill(WidgetStyle.red).frame(width: 9, height: 9)
                Text("Recording")
            case .paused:
                Image(systemName: "pause.fill")
                Text("Paused")
            case .interrupted:
                Image(systemName: "exclamationmark.circle.fill")
                Text("Interrupted")
            case .saving:
                Image(systemName: "checkmark.circle")
                Text("Saving…")
            }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(phase == .recording ? WidgetStyle.red : .secondary)
    }
}

private struct DurationText: View {
    var state: RecordingActivityAttributes.ContentState

    var body: some View {
        if state.phase == .recording {
            Text(state.timerStart, style: .timer)
                .multilineTextAlignment(.trailing)
        } else {
            Text(Duration.seconds(state.elapsed).formatted(.time(pattern: state.elapsed >= 3600 ? .hourMinuteSecond : .minuteSecond)))
        }
    }
}

private struct ActivityControls: View {
    var phase: RecordingActivityAttributes.ContentState.Phase

    var body: some View {
        if phase != .saving {
            HStack(spacing: 10) {
                if phase == .recording {
                    Button(intent: PauseRecordingIntent()) {
                        Label("Pause", systemImage: "pause.fill").frame(maxWidth: .infinity, minHeight: 36)
                    }
                } else {
                    Button(intent: ResumeRecordingIntent()) {
                        Label("Resume", systemImage: "play.fill").frame(maxWidth: .infinity, minHeight: 36)
                    }
                }
                Button(intent: AddMarkerIntent()) {
                    Label("Marker", systemImage: "flag.fill").frame(maxWidth: .infinity, minHeight: 36)
                }
                Button(intent: StopRecordingIntent()) {
                    Label("Stop", systemImage: "stop.fill").frame(maxWidth: .infinity, minHeight: 36)
                }
                .tint(WidgetStyle.red)
            }
            .buttonStyle(.bordered)
            .font(.footnote.weight(.semibold))
            .labelStyle(.titleAndIcon)
        }
    }
}
