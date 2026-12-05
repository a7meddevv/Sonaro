import SwiftUI

/// Draws peak values that came from real captured samples. Empty input draws a flat baseline —
/// never synthetic motion.
struct LiveWaveformView: View {
    var peaks: [Float]
    var capacity: Int = LevelMonitor.waveformLength
    var color: Color = .primary

    var body: some View {
        Canvas { context, size in
            let barWidth = max(1.5, size.width / CGFloat(capacity) * 0.6)
            let step = size.width / CGFloat(capacity)
            let mid = size.height / 2
            // Newest sample at the trailing edge.
            let startIndex = capacity - peaks.count
            for (i, peak) in peaks.enumerated() {
                // Perceptual scaling: show quiet signals without exaggerating loud ones.
                let level = CGFloat(min(1, sqrt(max(0, peak))))
                let height = max(2, level * size.height * 0.95)
                let x = CGFloat(startIndex + i) * step
                let rect = CGRect(x: x, y: mid - height / 2, width: barWidth, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2), with: .color(color.opacity(peak >= LevelMonitor.clipThreshold ? 1 : 0.85)))
            }
            if peaks.isEmpty {
                context.fill(Path(CGRect(x: 0, y: mid - 0.5, width: size.width, height: 1)), with: .color(color.opacity(0.25)))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Horizontal dBFS meter per channel with clip indication (text + colour, not colour alone).
struct LevelMetersView: View {
    var snapshot: LevelMonitor.Snapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(snapshot.peakDBFS.enumerated()), id: \.offset) { index, peak in
                HStack(spacing: 8) {
                    Text(channelLabel(index))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .frame(width: 14)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.fill.tertiary)
                            Capsule()
                                .fill(peak > -1 ? Theme.record : Color.primary.opacity(0.7))
                                .frame(width: geo.size.width * normalized(peak))
                        }
                    }
                    .frame(height: 5)
                    Text(dbText(peak))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
            }
            if snapshot.clipCount > 0 {
                Label("Clipping detected — move the mic away or lower the source.", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Theme.record)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func channelLabel(_ index: Int) -> String {
        guard snapshot.peakDBFS.count == 2 else { return "\(index + 1)" }
        return index == 0 ? "L" : "R"
    }

    private func normalized(_ db: Float) -> CGFloat {
        guard db.isFinite else { return 0 }
        return CGFloat(max(0, min(1, (db + 60) / 60)))
    }

    private func dbText(_ db: Float) -> String {
        db.isFinite ? db.formatted(.number.precision(.fractionLength(1))) : "−∞"
    }
}
