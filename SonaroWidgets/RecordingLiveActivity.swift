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
                        .padding(.leading, 6)
                        .padding(.top, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    DurationText(state: context.state)
                        .font(.title2.monospacedDigit().weight(.semibold))
                        .padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ActivityControls(phase: context.state.phase, size: 46)
                        .padding(.top, 6)
                }
            } compactLeading: {
                // A static symbol: an animated waveform here would look like a level meter it is not.
                Image(systemName: context.state.phase == .recording ? "mic.fill" : "pause.fill")
                    .foregroundStyle(context.state.phase == .recording ? WidgetStyle.red : .secondary)
            } compactTrailing: {
                DurationText(state: context.state)
                    .monospacedDigit()
                    .frame(maxWidth: 56)
                    .foregroundStyle(context.state.phase == .recording ? WidgetStyle.red : .secondary)
            } minimal: {
                Image(systemName: context.state.phase == .recording ? "mic.fill" : "pause.fill")
                    .foregroundStyle(WidgetStyle.red)
            }
            .keylineTint(WidgetStyle.red)
        }
    }
}

struct LockScreenActivityView: View {
    var state: RecordingActivityAttributes.ContentState

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                PhaseLabel(phase: state.phase)
                DurationText(state: state)
                    .font(.system(size: 34, weight: .light).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
            ActivityControls(phase: state.phase, size: 44)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
    }
}

private struct PhaseLabel: View {
    var phase: RecordingActivityAttributes.ContentState.Phase

    var body: some View {
        HStack(spacing: 6) {
            switch phase {
            case .recording:
                Circle().fill(WidgetStyle.red).frame(width: 8, height: 8)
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
            case .starting:
                Text("Starting…")
            }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(phase == .recording ? WidgetStyle.red : .secondary)
        .lineLimit(1)
    }
}

/// Recorded duration. The system timer cannot show hundredths; the app shows those.
private struct DurationText: View {
    var state: RecordingActivityAttributes.ContentState

    var body: some View {
        Group {
            if state.phase == .recording {
                Text(state.timerStart, style: .timer)
            } else {
                Text(Duration.seconds(state.elapsed).formatted(.time(pattern: state.elapsed >= 3600 ? .hourMinuteSecond : .minuteSecond)))
            }
        }
        .multilineTextAlignment(.leading)
        .environment(\.layoutDirection, .leftToRight)
    }
}

/// Pause or resume (kept here: only the widgets dropped them), and stop & save.
private struct ActivityControls: View {
    var phase: RecordingActivityAttributes.ContentState.Phase
    var size: CGFloat

    var body: some View {
        if phase != .saving && phase != .starting {
            HStack(spacing: 10) {
                if phase == .recording {
                    RoundIntentButton(intent: PauseRecordingIntent(), systemImage: "pause.fill",
                                      label: "Pause", size: size)
                } else {
                    RoundIntentButton(intent: ResumeRecordingIntent(), systemImage: "play.fill",
                                      label: "Resume", size: size)
                }
                // Stop & save in Sonaro's own form: the record mark with its rounded square.
                Button(intent: StopRecordingIntent()) {
                    RecordGlyph(isStop: true, size: size, red: WidgetStyle.red)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Stop"))
            }
        }
    }
}

private struct RoundIntentButton<Intent: AppIntent>: View {
    var intent: Intent
    var systemImage: String
    var label: LocalizedStringKey
    var size: CGFloat
    var tint: Color?

    var body: some View {
        Button(intent: intent) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(tint == nil ? Color.primary : Color.white)
                .frame(width: size, height: size)
                .background {
                    if let tint {
                        Circle().fill(tint)
                    } else {
                        Circle().fill(.fill.secondary)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }
}
