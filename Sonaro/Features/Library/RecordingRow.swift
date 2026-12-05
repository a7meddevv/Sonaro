import SwiftUI

/// One recording in a list: name, then date and duration. Nothing technical. A badge appears only
/// for a real problem (a recovered or unreadable recording).
struct RecordingRow: View {
    var recording: RecordingSummary
    var erasureDate: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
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
                    .environment(\.layoutDirection, .leftToRight)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            problem
        }
        .padding(.vertical, 4)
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

    @ViewBuilder
    private var problem: some View {
        switch recording.integrity {
        case .recovered:
            Label("Recovered", systemImage: "bandage")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .unreadable:
            Label("Unreadable", systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(Theme.record)
        case .complete:
            EmptyView()
        }
    }
}
