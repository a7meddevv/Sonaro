import AppIntents
import SwiftUI
import WidgetKit

/// Widgets show only the recorder state the app last published (see `SharedRecorderState`):
/// idle, recording, paused. Never names, waveforms or anything about saved recordings.
struct RecorderEntry: TimelineEntry {
    let date: Date
    let state: SharedRecorderState
}

struct RecorderProvider: TimelineProvider {
    func placeholder(in context: Context) -> RecorderEntry {
        RecorderEntry(date: .now, state: SharedRecorderState())
    }

    func getSnapshot(in context: Context, completion: @escaping (RecorderEntry) -> Void) {
        completion(RecorderEntry(date: .now, state: context.isPreview ? SharedRecorderState() : SharedRecorderState.read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<RecorderEntry>) -> Void) {
        // The app reloads the timeline on every state change; nothing to schedule.
        completion(Timeline(entries: [RecorderEntry(date: .now, state: SharedRecorderState.read())], policy: .never))
    }
}

// MARK: - Home Screen

struct RecordWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SharedRecorderState.widgetKind, provider: RecorderProvider()) { entry in
            RecordWidgetView(state: entry.state)
        }
        .configurationDisplayName("Record")
        .description("Start and stop recordings.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct RecordWidgetView: View {
    var state: SharedRecorderState
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if state.isActive {
                activeView
            } else {
                StartButton(state: state)
            }
        }
        .containerBackground(for: .widget) {
            Color(uiColor: .systemBackground)
        }
    }

    @ViewBuilder
    private var activeView: some View {
        if family == .systemMedium {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    WidgetPhaseLabel(phase: state.phase)
                    WidgetDuration(state: state)
                        .font(.system(size: 34, weight: .light).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                Spacer(minLength: 0)
                if state.phase == .recording || state.phase == .paused || state.phase == .interrupted {
                    PauseResumeButton(phase: state.phase, size: 52)
                    WidgetIntentButton(intent: StopRecordingIntent(), systemImage: "stop.fill",
                                       label: "Stop and save recording", size: 52, tint: WidgetStyle.red)
                }
            }
            .padding(.horizontal, 4)
        } else {
            VStack(spacing: 10) {
                WidgetPhaseLabel(phase: state.phase)
                WidgetDuration(state: state)
                    .font(.system(size: 26, weight: .light).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if state.phase != .saving && state.phase != .starting {
                    WidgetIntentButton(intent: StopRecordingIntent(), systemImage: "stop.fill",
                                       label: "Stop and save recording", size: 50, tint: WidgetStyle.red)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Starts a recording. Runs the intent in the background when iOS allows it; otherwise (microphone
/// not yet allowed, Live Activities off, or a background start already failed on this build — see
/// `WidgetStartRoute`) opens Sonaro, which starts recording at once with no second tap.
private struct StartButton: View {
    var state: SharedRecorderState

    var body: some View {
        if state.startsInBackground {
            Button(intent: StartRecordingIntent()) { face }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Start recording"))
        } else {
            // The whole widget is the button (Link is ignored in small widgets).
            face
                .widgetURL(URL(string: "sonaro://record"))
                .accessibilityLabel(Text("Start recording"))
        }
    }

    private var face: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().strokeBorder(.primary.opacity(0.85), lineWidth: 3)
                Circle().fill(WidgetStyle.red).padding(7)
            }
            .frame(width: 66, height: 66)
            Text("Record")
                .font(.subheadline.weight(.semibold))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }
}

struct WidgetPhaseLabel: View {
    var phase: SharedRecorderState.Phase

    var body: some View {
        HStack(spacing: 6) {
            switch phase {
            case .recording:
                Circle().fill(WidgetStyle.red).frame(width: 8, height: 8)
                Text("Recording")
            case .paused, .interrupted:
                Image(systemName: "pause.fill")
                Text("Paused")
            case .saving:
                Text("Saving…")
            case .starting:
                Text("Starting…")
            case .idle:
                EmptyView()
            }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(phase == .recording ? WidgetStyle.red : .secondary)
        .lineLimit(1)
    }
}

/// Whole seconds only: widgets never show hundredths. While recording, the system timer counts
/// without waking the app.
struct WidgetDuration: View {
    var state: SharedRecorderState

    var body: some View {
        Group {
            if state.phase == .recording, let start = state.timerStart {
                Text(start, style: .timer)
            } else {
                Text(Duration.seconds(state.elapsed).formatted(.time(pattern: state.elapsed >= 3600 ? .hourMinuteSecond : .minuteSecond)))
            }
        }
        .multilineTextAlignment(.center)
        .environment(\.layoutDirection, .leftToRight)
    }
}

struct PauseResumeButton: View {
    var phase: SharedRecorderState.Phase
    var size: CGFloat

    var body: some View {
        if phase == .recording {
            WidgetIntentButton(intent: PauseRecordingIntent(), systemImage: "pause.fill", label: "Pause recording", size: size)
        } else {
            WidgetIntentButton(intent: ResumeRecordingIntent(), systemImage: "play.fill", label: "Resume recording", size: size)
        }
    }
}

struct WidgetIntentButton<Intent: AppIntent>: View {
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

// MARK: - Lock Screen

/// Lock Screen accessories open Sonaro, which starts recording at once (recording reveals no stored
/// data, so it never waits for Face ID). For one tap without opening the app, the Record control
/// can be placed on the Lock Screen instead.
struct LockScreenRecordWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SharedRecorderState.lockScreenKind, provider: RecorderProvider()) { entry in
            LockScreenRecordView(state: entry.state)
        }
        .configurationDisplayName("Record")
        .description("Open Sonaro and start recording.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct LockScreenRecordView: View {
    var state: SharedRecorderState
    @Environment(\.widgetFamily) private var family

    var body: some View {
        content
            .widgetURL(URL(string: state.isActive ? "sonaro://" : "sonaro://record"))
            .containerBackground(for: .widget) { Color.clear }
    }

    private var symbol: String { state.isActive ? "waveform" : "record.circle" }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                if state.phase == .recording, let start = state.timerStart {
                    VStack(spacing: 0) {
                        Image(systemName: "record.circle").font(.system(size: 14, weight: .semibold))
                        Text(start, style: .timer)
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .multilineTextAlignment(.center)
                            .minimumScaleFactor(0.6)
                    }
                    .widgetAccentable()
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 28, weight: .medium))
                        .widgetAccentable()
                }
            }
            .accessibilityLabel(state.isActive ? Text("Recording") : Text("Start recording"))
        case .accessoryRectangular:
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 30, weight: .medium))
                    .widgetAccentable()
                VStack(alignment: .leading, spacing: 1) {
                    if state.isActive {
                        Text(state.phase == .recording ? "Recording" : "Paused").font(.headline)
                        WidgetDuration(state: state)
                            .font(.body.monospacedDigit())
                            .multilineTextAlignment(.leading)
                    } else {
                        Text("Record").font(.headline)
                    }
                }
                Spacer(minLength: 0)
            }
        default:
            if state.phase == .recording, let start = state.timerStart {
                Text(start, style: .timer)
            } else {
                Label("Record", systemImage: "record.circle")
            }
        }
    }
}
