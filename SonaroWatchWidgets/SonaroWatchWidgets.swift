import AppIntents
import SwiftUI
import WidgetKit

// Sonaro on the watch face, in the Smart Stack and in Control Center (1.0 (11)).
// They show only the recorder state the watch app last published (phase and the timer start), never
// names or recordings. A tap opens Sonaro on the watch: when idle it starts recording at once
// (sonaro://record), when recording it shows the recorder (so a stray tap never stops a recording).
// Controls (watchOS 26+) run the watch intents, which open Sonaro and act there (see
// WatchRecordingIntents.swift). No pause or resume on any of them.

@main
struct SonaroWatchWidgetBundle: WidgetBundle {
    var body: some Widget {
        SonaroComplication()
        SonaroSmartStackWidget()
        if #available(watchOS 26.0, *) {
            WatchRecordToggleControl()
            WatchStartRecordingControl()
            WatchStopRecordingControl()
        }
    }
}

struct WatchRecorderEntry: TimelineEntry {
    let date: Date
    let state: SharedRecorderState
    var relevance: TimelineEntryRelevance? {
        // Smart Stack: rise to the top while a recording runs, stay out of the way otherwise.
        state.isActive ? TimelineEntryRelevance(score: 100) : TimelineEntryRelevance(score: 0)
    }
}

struct WatchRecorderProvider: TimelineProvider {
    func placeholder(in context: Context) -> WatchRecorderEntry {
        WatchRecorderEntry(date: .now, state: SharedRecorderState())
    }

    func getSnapshot(in context: Context, completion: @escaping (WatchRecorderEntry) -> Void) {
        completion(WatchRecorderEntry(date: .now, state: context.isPreview ? SharedRecorderState() : SharedRecorderState.read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchRecorderEntry>) -> Void) {
        // The watch app reloads on every real state change; nothing is predicted here.
        completion(Timeline(entries: [WatchRecorderEntry(date: .now, state: SharedRecorderState.read())], policy: .never))
    }
}

// MARK: - Complications (watch face)

struct SonaroComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WatchWidgetKinds.complication, provider: WatchRecorderProvider()) { entry in
            WatchComplicationView(state: entry.state)
                .containerBackground(.clear, for: .widget)
                .widgetURL(entry.state.isActive ? WatchWidgetKinds.openURL : WatchWidgetKinds.recordURL)
        }
        .configurationDisplayName("Record")
        .description("Start a recording on Apple Watch.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct WatchComplicationView: View {
    var state: SharedRecorderState
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                RecordGlyph(isStop: state.phase == .recording, size: 34, red: SonaroPalette.record)
            }
            .accessibilityLabel(Text(state.isActive ? "Recording" : "Record"))
        case .accessoryCorner:
            RecordGlyph(isStop: state.phase == .recording, size: 26, red: SonaroPalette.record)
                .widgetLabel {
                    if state.phase == .recording, let start = state.timerStart {
                        Text(start, style: .timer)
                    } else {
                        Text(phaseText)
                    }
                }
                .accessibilityLabel(Text(state.isActive ? "Recording" : "Record"))
        case .accessoryInline:
            if state.phase == .recording, let start = state.timerStart {
                Label { Text(start, style: .timer) } icon: { Image(systemName: "record.circle.fill") }
            } else {
                Label { Text(phaseText) } icon: { Image(systemName: "record.circle") }
            }
        default:
            WatchRecorderRectangle(state: state)
        }
    }

    private var phaseText: LocalizedStringKey { WatchRecorderRectangle.phaseText(state.phase) }
}

/// Rectangular face: the record mark, the state, and the system-driven timer while recording.
struct WatchRecorderRectangle: View {
    var state: SharedRecorderState

    var body: some View {
        HStack(spacing: 8) {
            RecordGlyph(isStop: state.phase == .recording, size: 36, red: SonaroPalette.record)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: "Sonaro")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(Self.phaseText(state.phase))
                    .font(.headline)
                    .foregroundStyle(state.phase == .recording ? SonaroPalette.record : .primary)
                    .widgetAccentable()
                if state.phase == .recording, let start = state.timerStart {
                    Text(start, style: .timer)
                        .font(.body.monospacedDigit())
                        .environment(\.layoutDirection, .leftToRight)
                } else if state.phase == .paused {
                    Text(Duration.seconds(state.elapsed), format: .time(pattern: .minuteSecond))
                        .font(.body.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    static func phaseText(_ phase: SharedRecorderState.Phase) -> LocalizedStringKey {
        switch phase {
        case .idle: "Record"
        case .starting: "Starting…"
        case .recording: "Recording"
        case .paused: "Paused"
        case .interrupted: "Interrupted"
        case .saving: "Saving…"
        }
    }
}

// MARK: - Smart Stack

struct SonaroSmartStackWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WatchWidgetKinds.smartStack, provider: WatchRecorderProvider()) { entry in
            SmartStackRecorderView(state: entry.state)
                .containerBackground(SonaroPalette.surface, for: .widget)
                .widgetURL(entry.state.isActive ? WatchWidgetKinds.openURL : WatchWidgetKinds.recordURL)
        }
        .configurationDisplayName("Sonaro Recorder")
        .description("Record or stop with one tap.")
        .supportedFamilies([.accessoryRectangular])
    }
}

/// Smart Stack: one button (record, or stop and save) beside the state and timer.
struct SmartStackRecorderView: View {
    var state: SharedRecorderState

    var body: some View {
        HStack(spacing: 10) {
            Button(intent: WatchToggleRecordingIntent()) {
                RecordGlyph(isStop: state.phase == .recording, size: 40, red: SonaroPalette.record)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(state.isActive ? "Stop and save recording" : "Record"))
            VStack(alignment: .leading, spacing: 1) {
                Text(WatchRecorderRectangle.phaseText(state.phase))
                    .font(.headline)
                    .foregroundStyle(state.phase == .recording ? SonaroPalette.record : .primary)
                if state.phase == .recording, let start = state.timerStart {
                    Text(start, style: .timer)
                        .font(.title3.monospacedDigit())
                        .environment(\.layoutDirection, .leftToRight)
                } else {
                    Text(verbatim: "Sonaro")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Control Center (watchOS 26+)

@available(watchOS 26.0, *)
struct WatchRecordToggleControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: WatchWidgetKinds.controlToggle, provider: WatchRecorderControlValue()) { isRecording in
            ControlWidgetToggle("Record", isOn: isRecording, action: WatchSetRecordingIntent()) { isOn in
                Label(isOn ? "Recording" : "Off", systemImage: isOn ? "stop.circle.fill" : "record.circle")
            }
            .tint(SonaroPalette.record)
        }
        .displayName("Record")
        .description("Starts a recording on Apple Watch, or stops and saves it.")
    }
}

@available(watchOS 26.0, *)
struct WatchStartRecordingControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: WatchWidgetKinds.controlStart) {
            ControlWidgetButton(action: WatchStartRecordingIntent()) {
                Label("Start Recording", systemImage: "record.circle")
            }
            .tint(SonaroPalette.record)
        }
        .displayName("Start Recording")
        .description("Starts a recording on Apple Watch.")
    }
}

@available(watchOS 26.0, *)
struct WatchStopRecordingControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: WatchWidgetKinds.controlStop) {
            ControlWidgetButton(action: WatchStopRecordingIntent()) {
                Label("Stop Recording", systemImage: "stop.circle")
            }
        }
        .displayName("Stop Recording")
        .description("Stops and saves the recording on Apple Watch.")
    }
}

@available(watchOS 26.0, *)
struct WatchRecorderControlValue: ControlValueProvider {
    var previewValue: Bool { false }

    func currentValue() async throws -> Bool {
        SharedRecorderState.read().isActive
    }
}
