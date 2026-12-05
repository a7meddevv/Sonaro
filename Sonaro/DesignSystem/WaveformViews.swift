import Accelerate
import SwiftUI

/// Shared look of every waveform: thin rounded bars at a fixed pitch, vertically symmetric.
enum WaveformStyle {
    static let barWidth: CGFloat = 2.5
    static let pitch: CGFloat = 5
    static let minimumHeight: CGFloat = 2
    /// Level range shown, in dB below full scale. Quieter than this draws the minimum height.
    static let floorDB: Float = -50

    /// Converts linear peaks (0…1) to bar heights (0…1) on a dB scale, with vDSP.
    static func levels(_ peaks: [Float]) -> [Float] {
        guard !peaks.isEmpty else { return [] }
        var clipped = peaks.map { max($0, 1e-6) }
        var db = [Float](repeating: 0, count: clipped.count)
        vDSP.convert(amplitude: clipped, toDecibels: &db, zeroReference: 1)
        clipped = db.map { min(1, max(0, ($0 - floorDB) / -floorDB)) }
        return clipped
    }
}

/// Live waveform of the last seconds, from peaks of the captured samples (`LevelMonitor`).
///
/// Every bar is a real 25 ms peak; nothing is invented: silence draws silence, no input draws
/// nothing. The strip scrolls continuously: its position is the number of bars captured plus the
/// fraction the capture clock allows between input callbacks, drawn a fixed ~100 ms behind so
/// buffers that arrive in bursts never leave a gap. Smoothing is display-only (a quick decay after
/// each peak, never above it). Redraws only inside its own `TimelineView`; paused, it stops.
struct LiveWaveformView: View {
    var engine: ProfessionalAudioEngine
    var color: Color
    var isRunning: Bool

    @State private var position = WaveformScrollState()

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: !isRunning)) { _ in
            Canvas { context, size in
                draw(in: &context, size: size)
            }
        }
        .environment(\.layoutDirection, .leftToRight) // time flows left to right in every language
        .accessibilityHidden(true)
    }

    /// How far behind the newest captured bar the strip is drawn.
    private static let lagBars = 4.0

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let snapshot = engine.monitor.snapshot()
        let barFrames = Double(max(1, snapshot.barFrames))
        let extra = engine.displayExtrapolation() * engine.captureSampleRate
        let raw = Double(snapshot.totalBars) + (Double(snapshot.pendingFrames) + extra) / barFrames - Self.lagBars
        let head = position.advance(to: max(0, raw), barsAvailable: snapshot.totalBars)

        let mid = size.height / 2
        let pitch = WaveformStyle.pitch
        let visible = Int(size.width / pitch) + 2
        let newestComplete = Int(head.rounded(.down)) - 1 // bar index whose right edge has entered
        guard newestComplete >= 0, !snapshot.waveform.isEmpty else {
            baseline(in: &context, size: size)
            return
        }
        let firstBarInBuffer = snapshot.totalBars - snapshot.waveform.count
        let oldest = max(firstBarInBuffer, newestComplete - visible)
        let count = newestComplete - oldest + 1
        guard count > 0 else { return }
        let slice = Array(snapshot.waveform[(oldest - firstBarInBuffer)...(newestComplete - firstBarInBuffer)])
        let levels = smoothed(WaveformStyle.levels(slice))
        let fraction = CGFloat(head - head.rounded(.down))
        for (offset, level) in levels.enumerated() {
            let index = oldest + offset
            // Bar `index` ends at position index+1; the right edge of the view is `head`.
            let distance = CGFloat(newestComplete - index) + fraction
            let x = size.width - distance * pitch - WaveformStyle.barWidth
            guard x > -pitch else { continue }
            let height = max(WaveformStyle.minimumHeight, CGFloat(level) * size.height)
            let rect = CGRect(x: x, y: mid - height / 2, width: WaveformStyle.barWidth, height: height)
            context.fill(Path(roundedRect: rect, cornerRadius: WaveformStyle.barWidth / 2), with: .color(color))
        }
    }

    private func baseline(in context: inout GraphicsContext, size: CGSize) {
        // Before the first bar: nothing captured yet, so nothing is drawn but the resting line.
        let mid = size.height / 2
        var x = size.width - WaveformStyle.barWidth
        while x > 0 {
            let rect = CGRect(x: x, y: mid - WaveformStyle.minimumHeight / 2, width: WaveformStyle.barWidth,
                              height: WaveformStyle.minimumHeight)
            context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(color.opacity(0.35)))
            x -= WaveformStyle.pitch
        }
    }

    /// Display-only peak-preserving smoothing: a bar never drops below 70 % of the previous one,
    /// so short dips don't flicker; every real peak is drawn at its full height.
    private func smoothed(_ levels: [Float]) -> [Float] {
        var result = levels
        guard result.count > 1 else { return result }
        for i in 1..<result.count {
            result[i] = max(result[i], result[i - 1] * 0.7)
        }
        return result
    }
}

/// Keeps the scroll position moving forward only (bursty input never makes it jump back) and
/// resets for a new recording.
final class WaveformScrollState {
    private var last: Double = 0
    private var lastBars = 0

    func advance(to target: Double, barsAvailable: Int) -> Double {
        if barsAvailable < lastBars { last = 0 } // a new recording started
        lastBars = barsAvailable
        // Never past the newest real bar, never backwards.
        let bounded = min(target, Double(barsAvailable))
        last = max(last, bounded)
        return last
    }
}

/// Whole-recording waveform for the player. Played part in the accent colour, the rest neutral,
/// a thin playhead; drag or tap to scrub. Built from cached peak bins of the real audio, reduced
/// to the bars that fit (each bar keeps the loudest bin it covers).
struct OverviewWaveformView: View {
    var peaks: [Float]?
    var progress: Double
    var isEnabled: Bool
    var onScrub: (Double, Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let bars = Self.reduce(peaks, toBars: max(1, Int(geo.size.width / WaveformStyle.pitch)))
            Canvas { context, size in
                let mid = size.height / 2
                guard let bars, !bars.isEmpty else {
                    context.fill(Path(roundedRect: CGRect(x: 0, y: mid - 1, width: size.width, height: 2), cornerRadius: 1),
                                 with: .color(.secondary.opacity(0.3)))
                    return
                }
                let step = size.width / CGFloat(bars.count)
                let playedX = size.width * CGFloat(progress)
                for (i, level) in bars.enumerated() {
                    let x = CGFloat(i) * step + (step - WaveformStyle.barWidth) / 2
                    let height = max(WaveformStyle.minimumHeight, CGFloat(level) * size.height)
                    let rect = CGRect(x: x, y: mid - height / 2, width: WaveformStyle.barWidth, height: height)
                    let played = x + WaveformStyle.barWidth / 2 <= playedX
                    context.fill(Path(roundedRect: rect, cornerRadius: WaveformStyle.barWidth / 2),
                                 with: .color(played ? Theme.record : Color.secondary.opacity(0.35)))
                }
            }
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(Color.primary)
                    .frame(width: 2)
                    .offset(x: max(0, min(geo.size.width - 2, geo.size.width * CGFloat(progress) - 1)))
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

    /// Reduces cached bins to `count` bars (maximum of each group, so peaks survive) and maps them
    /// to heights.
    static func reduce(_ peaks: [Float]?, toBars count: Int) -> [Float]? {
        guard let peaks, !peaks.isEmpty else { return nil }
        guard peaks.count > count else { return WaveformStyle.levels(peaks) }
        var reduced = [Float](repeating: 0, count: count)
        for bar in 0..<count {
            let start = bar * peaks.count / count
            let end = max(start + 1, (bar + 1) * peaks.count / count)
            reduced[bar] = peaks[start..<end].max() ?? 0
        }
        return WaveformStyle.levels(reduced)
    }

    private func fraction(_ x: CGFloat, width: CGFloat) -> Double {
        guard width > 0 else { return 0 }
        return Double(max(0, min(1, x / width)))
    }
}
