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
                // The app's surface colour (full-colour mode); tinted and clear modes replace it.
                SonaroPalette.surface
            }
    }
}

/// The widget's face for one size (also rendered by the widget snapshot tests).
/// Idle: the record mark alone. Active: state, the system timer and the stop mark. No pause or
/// resume on widgets (both stay in the app, the Live Activity, Shortcuts and Siri); a recording
/// paused in the app shows Paused and its recorded length, never as recording.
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

    private var timerColor: Color { state.phase == .recording ? SonaroPalette.textPrimary : SonaroPalette.textSecondary }

    /// Reading order by importance: the state (small, one line), the time (large, fixed-width digits so
    /// it never shifts), then the stop mark, centred where the thumb lands.
    private var smallActive: some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetPhaseLabel(phase: state.phase)
            WidgetDuration(state: state)
                .font(.system(size: 34, weight: .light).monospacedDigit())
                .foregroundStyle(timerColor)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 2)
            Spacer(minLength: 4)
            WidgetStopButton(phase: state.phase, size: 56)
                .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// State and time on the leading side, aligned on one edge; the stop mark on the trailing side.
    private var mediumActive: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                WidgetPhaseLabel(phase: state.phase)
                WidgetDuration(state: state)
                    .font(.system(size: 48, weight: .light).monospacedDigit())
                    .foregroundStyle(timerColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            WidgetStopButton(phase: state.phase, size: 80)
        }
        .padding(.horizontal, 4)
    }
}

/// Stop & save: the record mark in its stop form (white ring, red rounded square), as in the app.
/// While starting or saving there is nothing to stop yet: the mark shows the disc, not as a button.
struct WidgetStopButton: View {
    var phase: SharedRecorderState.Phase
    var size: CGFloat

    var body: some View {
        if phase == .recording || phase == .paused || phase == .interrupted {
            Button(intent: StopRecordingIntent()) {
                RecordGlyph(isStop: true, size: size, red: WidgetStyle.red)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Stop and save recording"))
        } else {
            RecordGlyph(isStop: false, size: size, red: WidgetStyle.red)
                .opacity(0.5)
                .accessibilityHidden(true)
        }
    }
}

/// Starts a recording. Runs the intent in the background when iOS allows it; otherwise (microphone
/// not yet allowed, Live Activities off, or a background start already failed on this build — see
/// `WidgetStartRoute`) opens Sonaro, which starts recording at once with no second tap.
/// Only the face changed in 1.0 (7) and 1.0 (8); the route logic is the one confirmed on device in 1.0 (6).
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

    /// The record mark is the face. Small: the mark, with one word under it. Medium: the mark, and
    /// beside it the app name above the action, on one leading edge.
    @ViewBuilder
    private var face: some View {
        Group {
            if wide {
                HStack(spacing: 18) {
                    RecordGlyph(isStop: false, size: 84, red: WidgetStyle.red)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "Sonaro")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text("Record")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 6)
            } else {
                VStack(spacing: 8) {
                    RecordGlyph(isStop: false, size: 86, red: WidgetStyle.red)
                    Text("Record")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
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
                    .font(.caption.weight(.bold))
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
