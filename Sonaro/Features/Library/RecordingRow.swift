import SwiftUI

/// One recording in a list: title first, then when and how long. Everything else is secondary.
struct RecordingRow: View {
    var recording: RecordingSummary
    var folderName: String?
    var erasureDate: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(recording.title)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                if recording.info.isFavorite {
                    Image(systemName: "star.fill")
                        .font(.caption2)
                        .foregroundStyle(Theme.favorite)
                        .accessibilityLabel(Text("Favorite"))
                }
            }
            HStack(alignment: .firstTextBaseline) {
                subtitle
                Spacer(minLength: 8)
                Text(recording.duration.clockString)
                    .monospacedDigit()
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            if hasBadges {
                badges
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var subtitle: some View {
        if let erasureDate {
            Text("Erased \(erasureDate, format: .relative(presentation: .named))")
        } else {
            Text(recording.metadata.createdAt, format: .dateTime.day().month(.abbreviated).year().hour().minute())
        }
    }

    private var hasBadges: Bool {
        folderName != nil || recording.integrity != .complete || !recording.info.tags.isEmpty
    }

    private var badges: some View {
        HStack(spacing: 10) {
            if let folderName {
                Label(folderName, systemImage: "folder")
            }
            switch recording.integrity {
            case .recovered:
                Label("Recovered", systemImage: "bandage")
            case .unreadable:
                Label("Unreadable", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Theme.record)
            case .complete:
                EmptyView()
            }
            if !recording.info.tags.isEmpty {
                Text(recording.info.tags.map { "#" + $0 }.joined(separator: " "))
                    .foregroundStyle(.tint)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .labelStyle(.titleAndIcon)
        .lineLimit(1)
    }
}
