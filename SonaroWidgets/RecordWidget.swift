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
        RecordWidgetContent(state: state, family: family)
            .containerBackground(for: .widget) {
                Color(uiColor: .systemBackground)
            }
    }
}

/// The widget's face for one size (also rendered by the widget snapshot tests).
struct RecordWidgetContent: View {
    var state: SharedRecorderState
    var family: WidgetFamily

    var body: some View {
        if state.isActive {
            if family == .systemMedium { mediumActive } else { smallActive }
        } else {
            StartButton(state: state, wide: family == .systemMedium)
        }
    }

    /// Phase, timer and the two controls, each in its own corner of the square.
    private var smallActive: some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetPhaseLabel(phase: state.phase)
            Spacer(minLength: 4)
            WidgetDuration(state: state)
                .font(.system(size: 34, weight: .light).monospacedDigit())
                .foregroundStyle(state.phase == .recording ? Color.primary : Color.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
                .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 4)
            WidgetControls(phase: state.phase, size: 44)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    /// Timer on the left, controls on the right.
    private var mediumActive: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                WidgetPhaseLabel(phase: state.phase)
                WidgetDuration(state: state)
                    .font(.system(size: 44, weight: .light).monospacedDigit())
                    .foregroundStyle(state.phase == .recording ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
            }
            Spacer(minLength: 0)
            WidgetControls(phase: state.phase, size: 56)
        }
        .padding(.horizontal, 4)
    }
}

/// Pause or resume, and stop & save. Hidden while starting or saving (nothing to control yet).
struct WidgetControls: View {
    var phase: SharedRecorderState.Phase
    var size: CGFloat

    var body: some View {
        HStack(spacing: size * 0.25) {
            if phase == .recording || phase == .paused || phase == .interrupted {
                PauseResumeButton(phase: phase, size: size)
                if size < 50 { Spacer(minLength: 0) }
                WidgetIntentButton(intent: StopRecordingIntent(), systemImage: "stop.fill",
                                   label: "Stop and save recording", size: size, tint: WidgetStyle.red)
            } else {
                // Starting or saving: nothing to control yet (widgets cannot animate a spinner).
                Color.clear.frame(width: size, height: size)
            }
        }
    }
}

/// Starts a recording. Runs the intent in the background when iOS allows it; otherwise (microphone
/// not yet allowed, Live Activities off, or a background start already failed on this build — see
/// `WidgetStartRoute`) opens Sonaro, which starts recording at once with no second tap.
/// Only the face changed in 1.0 (7); the route logic is the one confirmed on device in 1.0 (6).
struct StartButton: View {
    var state: SharedRecorderState
    var wide: Bool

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

    @ViewBuilder
    private var face: some View {
        Group {
            if wide {
                HStack(spacing: 18) {
                    WidgetRecordFace(size: 84)
                    Text("Record")
                        .font(.title2.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
            } else {
                WidgetRecordFace(size: 96)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }
}

/// The record button as drawn in the app: a red disc in a thin ring. Accentable, so it follows a
/// tinted or clear Home Screen.
struct WidgetRecordFace: View {
    var size: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(.secondary.opacity(0.35), lineWidth: max(2, size * 0.035))
            Circle()
                .fill(WidgetStyle.red)
                .padding(size * 0.1)
                .widgetAccentable()
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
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
                Image(systemName: "pause.circle.fill")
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
        .minimumScaleFactor(0.8)
        .widgetAccentable(phase == .recording)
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
                .font(.system(size: size * 0.36, weight: .semibold))
                .foregroundStyle(tint == nil ? Color.primary : Color.white)
                .frame(width: size, height: size)
                .background {
                    if let tint {
                        Circle().fill(tint).widgetAccentable()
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
        LockScreenRecordContent(state: state, family: family)
            .widgetURL(URL(string: state.isActive ? "sonaro://" : "sonaro://record"))
            .containerBackground(for: .widget) { Color.clear }
    }
}

/// Lock Screen accessory face for one family (also rendered by the widget snapshot tests).
struct LockScreenRecordContent: View {
    var state: SharedRecorderState
    var family: WidgetFamily

    var body: some View { content }

    /// A state symbol, never a waveform (the Lock Screen has no live levels to show).
    private var symbol: String {
        switch state.phase {
        case .recording, .starting, .saving: "record.circle.fill"
        case .paused, .interrupted: "pause.circle.fill"
        case .idle: "record.circle"
        }
    }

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
            .accessibilityLabel(state.phase == .paused || state.phase == .interrupted ? Text("Paused")
                                : state.isActive ? Text("Recording") : Text("Start recording"))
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
