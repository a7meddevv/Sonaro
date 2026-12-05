import AppIntents
import SwiftUI
import WidgetKit

/// Widgets never show recordings, names or state they cannot verify. The live state of a recording
/// is shown by the Live Activity, which the app updates from the real engine.
struct StaticEntry: TimelineEntry {
    let date: Date
}

struct StaticProvider: TimelineProvider {
    func placeholder(in context: Context) -> StaticEntry { StaticEntry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (StaticEntry) -> Void) { completion(StaticEntry(date: .now)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<StaticEntry>) -> Void) {
        completion(Timeline(entries: [StaticEntry(date: .now)], policy: .never))
    }
}

// MARK: - Home Screen

struct RecordWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.sonaro.recorder.widget.record", provider: StaticProvider()) { _ in
            RecordWidgetView()
        }
        .configurationDisplayName("Record")
        .description("Start an encrypted recording with one tap.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct RecordWidgetView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if family == .systemMedium {
                HStack(spacing: 14) {
                    recordButton
                    VStack(spacing: 10) {
                        Button(intent: AddMarkerIntent()) {
                            Label("Marker", systemImage: "flag.fill")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        Button(intent: StopRecordingIntent()) {
                            Label("Stop & Save", systemImage: "stop.fill")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                    }
                    .buttonStyle(.bordered)
                    .font(.subheadline.weight(.semibold))
                }
            } else {
                recordButton
            }
        }
        .containerBackground(for: .widget) {
            Color(uiColor: .systemBackground)
        }
    }

    private var recordButton: some View {
        Button(intent: StartRecordingIntent()) {
            VStack(spacing: 10) {
                ZStack {
                    Circle().strokeBorder(.primary.opacity(0.85), lineWidth: 3)
                    Circle().fill(WidgetStyle.red).padding(7)
                }
                .frame(width: 64, height: 64)
                Text("Record")
                    .font(.subheadline.weight(.semibold))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Start recording"))
    }
}

// MARK: - Lock Screen

/// Lock-screen accessories open the app (they cannot run audio intents); the app starts recording
/// immediately without waiting for Face ID, because recording reveals no stored data.
struct LockScreenRecordWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.sonaro.recorder.widget.lockscreen", provider: StaticProvider()) { _ in
            LockScreenRecordView()
        }
        .configurationDisplayName("Record")
        .description("Open Sonaro and start recording.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct LockScreenRecordView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        content
            .widgetURL(URL(string: "sonaro://record"))
            .containerBackground(for: .widget) { Color.clear }
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "record.circle")
                    .font(.system(size: 26, weight: .semibold))
            }
            .accessibilityLabel(Text("Start recording"))
        case .accessoryRectangular:
            HStack(spacing: 8) {
                Image(systemName: "record.circle").font(.title2)
                VStack(alignment: .leading) {
                    Text("Sonaro").font(.headline)
                    Text("Tap to record").font(.caption)
                }
            }
        default:
            Label("Record", systemImage: "record.circle")
        }
    }
}
