import Accelerate
import SwiftUI

/// Shared look of every waveform, in the style of a voice note: thin, fully rounded bars, closely
/// spaced, vertically symmetric, no frame, card, gradient, shadow or numbers. Silence is a dot.
enum WaveformStyle {
    static let barWidth: CGFloat = 3
    static let gap: CGFloat = 2.5
    static let pitch: CGFloat = barWidth + gap
    /// A bar never gets shorter than its width, so silence draws a round dot.
    static let minimumHeight: CGFloat = barWidth
    /// Level range shown, in dB below full scale. Quieter than this draws the minimum height.
    static let floorDB: Float = -50
    /// Display-only release: a bar drawn right after a louder one keeps at least this share of it, so
    /// speech reads as words rather than flicker. Attack is instant: every real peak is drawn in full.
    static let release: Float = 0.5

    /// Converts linear peaks (0…1) to bar heights (0…1) on a dB scale, with vDSP. Display only: the
    /// audio is never changed or normalized.
    static func levels(_ peaks: [Float]) -> [Float] {
        guard !peaks.isEmpty else { return [] }
        let amplitudes = peaks.map { max($0, 1e-6) }
        var db = [Float](repeating: 0, count: amplitudes.count)
        vDSP.convert(amplitude: amplitudes, toDecibels: &db, zeroReference: 1)
        // (db - floor) / -floor, clamped to 0…1.
        let shifted = vDSP.add(-floorDB, db)
        let scaled = vDSP.divide(shifted, -floorDB)
        return vDSP.clip(scaled, to: 0...1)
    }

    /// Peak-preserving release across neighbouring bars (see `release`). Never raises a bar above
    /// the loudest real peak before it, never lowers one.
    static func released(_ levels: [Float]) -> [Float] {
        var result = levels
        guard result.count > 1 else { return result }
        for i in 1..<result.count {
            result[i] = max(result[i], result[i - 1] * release)
        }
        return result
    }

    /// One bar centred on the vertical middle of a strip of the given height.
    static func barRect(x: CGFloat, level: Float, height: CGFloat) -> CGRect {
        let h = max(minimumHeight, min(height, CGFloat(level) * height))
        return CGRect(x: x, y: (height - h) / 2, width: barWidth, height: h)
    }

    static func barPath(_ rect: CGRect) -> Path {
        Path(roundedRect: rect, cornerRadius: barWidth / 2, style: .continuous)
    }
}

// MARK: - Live

/// What the live strip shows in one display frame. A value, recomputed for every tick of the
/// `TimelineView`, so the canvas is redrawn whenever it changes (a canvas whose drawing closure
/// depends on nothing that changes may never be redrawn: that was the cause of the static waveform
/// in 1.0 (5)).
struct LiveWaveformFrame: Equatable {
    /// Bar heights 0…1, oldest first; the last entry is the newest complete bar.
    var levels: [Float]
    /// How far (in bars, 0..<1) the strip has scrolled past the newest bar.
    var offset: Double
    /// Display time of this frame; makes every frame distinct.
    var date: Date

    static func empty(at date: Date) -> LiveWaveformFrame { LiveWaveformFrame(levels: [], offset: 0, date: date) }
}

enum LiveWaveformLayout {
    /// How far behind the newest captured bar the strip is drawn, so buffers that arrive in bursts
    /// never leave a gap at the right edge.
    static let lagBars = 4.0

    /// Scroll position in bars from a monitor snapshot: whole bars captured, plus the share of the
    /// unfinished bar, plus what the capture clock allows between input callbacks.
    static func head(totalBars: Int, pendingFrames: Int, barFrames: Int, extrapolatedFrames: Double) -> Double {
        let perBar = Double(max(1, barFrames))
        return max(0, Double(totalBars) + (Double(pendingFrames) + extrapolatedFrames) / perBar - lagBars)
    }

    /// The bars visible at scroll position `head`, from the monitor's ring of linear peaks
    /// (`waveform`, oldest first, whose last entry is bar `totalBars - 1`).
    static func frame(waveform: [Float], totalBars: Int, head: Double, visibleBars: Int, date: Date) -> LiveWaveformFrame {
        let newest = Int(head.rounded(.down)) - 1 // the newest bar whose right edge has entered
        let firstInBuffer = totalBars - waveform.count
        guard newest >= firstInBuffer, newest >= 0, visibleBars > 0, !waveform.isEmpty else { return .empty(at: date) }
        let oldest = max(firstInBuffer, newest - visibleBars + 1)
        let slice = Array(waveform[(oldest - firstInBuffer)...(newest - firstInBuffer)])
        return LiveWaveformFrame(levels: WaveformStyle.released(WaveformStyle.levels(slice)),
                                 offset: head - head.rounded(.down),
                                 date: date)
    }
}

/// Live waveform of the last seconds, from peaks of the real captured samples (`LevelMonitor`,
/// one bar per 50 ms). Nothing is invented: silence draws dots, no input draws nothing but the
/// resting dots. Scrolls continuously at display rate (ProMotion included) while recording; stops
/// with the recording, when the app is not active (locked iPhone, background) and when off screen.
struct LiveWaveformView: View {
    var engine: ProfessionalAudioEngine
    var color: Color
    var isRunning: Bool

    @Environment(\.scenePhase) private var scenePhase
    @State private var position = WaveformScrollState()
    @State private var isVisible = false

    var body: some View {
        GeometryReader { geo in
            let visibleBars = Int(geo.size.width / WaveformStyle.pitch) + 2
            TimelineView(.animation(minimumInterval: nil, paused: !isRunning || !isVisible || scenePhase != .active)) { timeline in
                LiveWaveformCanvas(frame: currentFrame(visibleBars: visibleBars, date: timeline.date), color: color)
            }
        }
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
        .environment(\.layoutDirection, .leftToRight) // time flows left to right in every language
        .accessibilityElement()
        .accessibilityLabel(Text("Live waveform"))
        .accessibilityIdentifier("live-waveform")
    }

    private func currentFrame(visibleBars: Int, date: Date) -> LiveWaveformFrame {
        let snapshot = engine.monitor.waveformSnapshot()
        let extra = engine.displayExtrapolation() * engine.captureSampleRate
        let target = LiveWaveformLayout.head(totalBars: snapshot.totalBars, pendingFrames: snapshot.pendingFrames,
                                             barFrames: snapshot.barFrames, extrapolatedFrames: extra)
        let head = position.advance(to: target, barsAvailable: snapshot.totalBars)
        return LiveWaveformLayout.frame(waveform: snapshot.peaks, totalBars: snapshot.totalBars, head: head,
                                        visibleBars: visibleBars, date: date)
    }
}

/// Draws one `LiveWaveformFrame`. Its only inputs are the frame and the colour, both values, so it
/// is redrawn exactly when they change and nothing else on screen is invalidated.
private struct LiveWaveformCanvas: View, Equatable {
    var frame: LiveWaveformFrame
    var color: Color

    var body: some View {
        Canvas { [frame, color] context, size in
            Self.draw(frame, color: color, in: &context, size: size)
        }
    }

    private static func draw(_ frame: LiveWaveformFrame, color: Color, in context: inout GraphicsContext, size: CGSize) {
        let pitch = WaveformStyle.pitch
        guard !frame.levels.isEmpty else {
            // Nothing captured yet: resting dots only.
            var x = size.width - WaveformStyle.barWidth
            var path = Path()
            while x > -pitch {
                path.addPath(WaveformStyle.barPath(WaveformStyle.barRect(x: x, level: 0, height: size.height)))
                x -= pitch
            }
            context.fill(path, with: .color(color.opacity(0.35)))
            return
        }
        // The newest bar's right edge sits `offset` bars left of the view's right edge.
        let right = size.width - CGFloat(frame.offset) * pitch
        let count = frame.levels.count
        var path = Path()
        for (i, level) in frame.levels.enumerated() {
            let x = right - CGFloat(count - 1 - i) * pitch - WaveformStyle.barWidth
            guard x > -pitch else { continue }
            path.addPath(WaveformStyle.barPath(WaveformStyle.barRect(x: x, level: level, height: size.height)))
        }
        // Older dots to the left of the first bar: the resting line before the recording's start.
        var x = right - CGFloat(count) * pitch - WaveformStyle.barWidth
        var resting = Path()
        while x > -pitch {
            resting.addPath(WaveformStyle.barPath(WaveformStyle.barRect(x: x, level: 0, height: size.height)))
            x -= pitch
        }
        context.fill(resting, with: .color(color.opacity(0.35)))
        context.fill(path, with: .color(color))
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

// MARK: - Player

/// Whole-recording waveform for the player, in the same style. The played part is red and the
/// rest neutral; the boundary moves through a bar smoothly (the bar is split, not switched). Tap
/// or drag anywhere to seek. Built from cached peak bins of the real audio, reduced to the bars
/// that fit (each bar keeps the loudest bin it covers).
struct OverviewWaveformView: View {
    var peaks: [Float]?
    var progress: Double
    var isEnabled: Bool
    var onScrub: (Double, Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    /// Bars are reduced once per width, not on every playback tick.
    @State private var cache = OverviewBarCache()

    var body: some View {
        GeometryReader { geo in
            let bars = cache.bars(peaks, count: max(1, Int((geo.size.width + WaveformStyle.gap) / WaveformStyle.pitch)))
            let played = Theme.record
            let remaining = Color.secondary.opacity(contrast == .increased ? 0.6 : 0.32)
            Canvas { [bars, progress] context, size in
                guard let bars, !bars.isEmpty else {
                    var x: CGFloat = 0
                    var path = Path()
                    while x + WaveformStyle.barWidth <= size.width {
                        path.addPath(WaveformStyle.barPath(WaveformStyle.barRect(x: x, level: 0, height: size.height)))
                        x += WaveformStyle.pitch
                    }
                    context.fill(path, with: .color(remaining))
                    return
                }
                let path = Self.path(bars, size: size)
                context.fill(path, with: .color(remaining))
                let playedWidth = size.width * CGFloat(max(0, min(1, progress)))
                guard playedWidth > 0 else { return }
                context.clip(to: Path(CGRect(x: 0, y: 0, width: playedWidth, height: size.height)))
                context.fill(path, with: .color(played))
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

    /// All bars, spread evenly across the width.
    static func path(_ bars: [Float], size: CGSize) -> Path {
        let step = bars.count > 1 ? (size.width - WaveformStyle.barWidth) / CGFloat(bars.count - 1) : 0
        var path = Path()
        for (i, level) in bars.enumerated() {
            path.addPath(WaveformStyle.barPath(WaveformStyle.barRect(x: CGFloat(i) * step, level: level, height: size.height)))
        }
        return path
    }

    /// Reduces cached bins to `count` bars (maximum of each group, so peaks survive) and maps them
    /// to heights.
    static func reduce(_ peaks: [Float]?, toBars count: Int) -> [Float]? {
        guard let peaks, !peaks.isEmpty else { return nil }
        guard peaks.count > count else { return WaveformStyle.levels(peaks) }
        var reduced = [Float](repeating: 0, count: count)
        peaks.withUnsafeBufferPointer { source in
            for bar in 0..<count {
                let start = bar * source.count / count
                let end = max(start + 1, (bar + 1) * source.count / count)
                var peak: Float = 0
                vDSP_maxv(source.baseAddress! + start, 1, &peak, vDSP_Length(end - start))
                reduced[bar] = peak
            }
        }
        return WaveformStyle.levels(reduced)
    }

    private func fraction(_ x: CGFloat, width: CGFloat) -> Double {
        guard width > 0 else { return 0 }
        return Double(max(0, min(1, x / width)))
    }
}

/// Remembers the last reduction, so the player waveform does no per-frame work beyond drawing.
final class OverviewBarCache {
    private var peaks: [Float]?
    private var count = 0
    private var bars: [Float]?

    func bars(_ peaks: [Float]?, count: Int) -> [Float]? {
        if count == self.count, peaks == self.peaks { return bars }
        self.peaks = peaks
        self.count = count
        bars = OverviewWaveformView.reduce(peaks, toBars: count)
        return bars
    }
}
