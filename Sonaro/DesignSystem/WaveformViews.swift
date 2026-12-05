import SwiftUI

/// Perceptual height for a linear peak: shows quiet passages without exaggerating loud ones.
private func barLevel(_ peak: Float) -> CGFloat {
    CGFloat(min(1, sqrt(max(0, peak))))
}

/// Live waveform of the last few seconds, drawn from peaks measured on the captured samples.
/// Newest audio enters at the trailing edge; older bars fade. No input draws a flat line —
/// never synthetic motion.
struct LiveWaveformView: View {
    var peaks: [Float]
    var capacity: Int = LevelMonitor.waveformLength
    var color: Color = Theme.record

    var body: some View {
        Canvas { context, size in
            let mid = size.height / 2
            let step = size.width / CGFloat(capacity)
            let barWidth = max(1.5, step * 0.55)
            let startIndex = capacity - peaks.count
            context.fill(Path(CGRect(x: 0, y: mid - 0.5, width: size.width, height: 1)),
                         with: .color(color.opacity(0.18)))
            for (i, peak) in peaks.enumerated() {
                let position = CGFloat(startIndex + i)
                let height = max(2, barLevel(peak) * size.height)
                let rect = CGRect(x: position * step + (step - barWidth) / 2, y: mid - height / 2,
                                  width: barWidth, height: height)
                // Fade the oldest third so the eye follows the newest audio.
                let age = position / CGFloat(capacity)
                let opacity = peak >= LevelMonitor.clipThreshold ? 1 : 0.35 + 0.65 * min(1, age * 1.5)
                context.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2), with: .color(color.opacity(opacity)))
            }
        }
        .environment(\.layoutDirection, .leftToRight) // time flows left to right in every language
        .accessibilityHidden(true)
    }
}

/// Whole-recording waveform with a playhead. Drag or tap to scrub. Bars are the loudest sample of
/// each slice of the real decrypted audio; until they are computed a neutral baseline is shown.
struct OverviewWaveformView: View {
    var peaks: [Float]?
    var progress: Double
    var isEnabled: Bool
    var onScrub: (Double, Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            Canvas { context, size in
                let mid = size.height / 2
                guard let peaks, !peaks.isEmpty else {
                    context.fill(Path(roundedRect: CGRect(x: 0, y: mid - 1, width: size.width, height: 2), cornerRadius: 1),
                                 with: .color(.secondary.opacity(0.3)))
                    return
                }
                let step = size.width / CGFloat(peaks.count)
                let barWidth = max(1.5, step * 0.6)
                let playedX = size.width * CGFloat(progress)
                for (i, peak) in peaks.enumerated() {
                    let x = CGFloat(i) * step + (step - barWidth) / 2
                    let height = max(2, barLevel(peak) * size.height)
                    let rect = CGRect(x: x, y: mid - height / 2, width: barWidth, height: height)
                    let played = x + barWidth / 2 <= playedX
                    context.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2),
                                 with: .color(played ? Color.primary : Color.secondary.opacity(0.35)))
                }
            }
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(Theme.record)
                    .frame(width: 2.5)
                    .offset(x: max(0, min(geo.size.width - 2.5, geo.size.width * CGFloat(progress) - 1.25)))
                    .opacity(isEnabled ? 1 : 0)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard isEnabled else { return }
                        onScrub(fraction(value.location.x, width: geo.size.width), false)
                    }
                    .onEnded { value in
                        guard isEnabled else { return }
                        onScrub(fraction(value.location.x, width: geo.size.width), true)
                    }
            )
        }
        .environment(\.layoutDirection, .leftToRight)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: peaks == nil)
    }

    private func fraction(_ x: CGFloat, width: CGFloat) -> Double {
        guard width > 0 else { return 0 }
        return Double(max(0, min(1, x / width)))
    }
}

/// Horizontal dBFS meter per channel with clip indication (text + colour, not colour alone).
struct LevelMetersView: View {
    var snapshot: LevelMonitor.Snapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(snapshot.peakDBFS.enumerated()), id: \.offset) { index, peak in
                HStack(spacing: 10) {
                    Text(channelLabel(index))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .frame(width: 14)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.fill.tertiary)
                            Capsule()
                                .fill(peak > -1 ? Theme.record : Color.primary.opacity(0.75))
                                .frame(width: geo.size.width * normalized(peak))
                        }
                    }
                    .frame(height: 4)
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
        .environment(\.layoutDirection, .leftToRight)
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
