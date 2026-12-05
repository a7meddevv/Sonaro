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
                HStack(spacing: 16) {
                    recordButton
                    VStack(spacing: 8) {
                        WidgetPillButton(title: "Studio Pure", systemImage: "waveform.badge.magnifyingglass",
                                         intent: StartRecordingIntent(mode: .studioPure))
                        WidgetPillButton(title: "Add Marker", systemImage: "flag.fill", intent: AddMarkerIntent())
                    }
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
                .frame(width: 66, height: 66)
                VStack(spacing: 2) {
                    Text("Record")
                        .font(.subheadline.weight(.semibold))
                    Label("Encrypted", systemImage: "lock.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .labelStyle(.titleAndIcon)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Start recording"))
    }
}

/// Secondary action in the medium widget.
private struct WidgetPillButton<Intent: AppIntent>: View {
    var title: LocalizedStringKey
    var systemImage: String
    var intent: Intent

    var body: some View {
        Button(intent: intent) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 20)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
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
                    .font(.system(size: 28, weight: .medium))
                    .widgetAccentable()
            }
            .accessibilityLabel(Text("Start recording"))
        case .accessoryRectangular:
            HStack(spacing: 10) {
                Image(systemName: "record.circle")
                    .font(.system(size: 30, weight: .medium))
                    .widgetAccentable()
                VStack(alignment: .leading, spacing: 1) {
                    Text("Record").font(.headline)
                    Text("Encrypted on this iPhone").font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        default:
            Label("Record", systemImage: "record.circle")
        }
    }
}
