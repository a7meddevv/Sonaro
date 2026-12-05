import Foundation
import Testing
@testable import Sonaro

/// Measures the per-frame work of the recording screen on the CI Simulator (a Mac, not an iPhone:
/// the numbers bound the cost, they are not device timings). Budgets are generous fractions of one
/// 120 Hz frame (8.3 ms) so the tests catch regressions, not noise. Results are printed to the log.
@Suite("Per-frame cost")
struct PerformanceTests {
    private func measure(_ iterations: Int, _ body: () -> Void) -> Duration {
        let clock = ContinuousClock()
        body() // warm up
        let total = clock.measure { for _ in 0..<iterations { body() } }
        return total / iterations
    }

    private func microseconds(_ d: Duration) -> Double {
        Double(d.components.seconds) * 1e6 + Double(d.components.attoseconds) / 1e12
    }

    @Test func liveWaveformLevelsFitInAFrame() {
        // A wide iPhone strip shows ~90 bars; convert 200 to be safe.
        let peaks = (0..<200).map { Float(abs(sin(Double($0) * 0.37))) }
        let each = measure(2_000) { _ = WaveformStyle.levels(peaks) }
        print("PERF live waveform levels (200 bars): \(microseconds(each)) µs")
        #expect(microseconds(each) < 1_000)
    }

    @MainActor
    @Test func playerWaveformReductionFitsInAFrame() {
        let bins = (0..<PlaybackSource.overviewBins).map { Float(abs(sin(Double($0) * 0.11))) }
        let each = measure(500) { _ = OverviewWaveformView.reduce(bins, toBars: 70) }
        print("PERF player waveform reduce (1200 → 70): \(microseconds(each)) µs")
        #expect(microseconds(each) < 2_000)
    }

    @Test func timerFormattingFitsInAFrame() {
        var t = 0.0
        let each = measure(20_000) { t += 0.0083; _ = t.preciseClockString }
        print("PERF timer string: \(microseconds(each)) µs")
        #expect(microseconds(each) < 200)
    }

    @Test func monitorSnapshotFitsInAFrame() {
        let monitor = LevelMonitor()
        var samples = [Float](repeating: 0.25, count: 4_800)
        for _ in 0..<200 {
            samples.withUnsafeMutableBufferPointer { m in
                [m.baseAddress!].withUnsafeBufferPointer {
                    monitor.process(channels: $0.baseAddress!, channelCount: 1, frames: 4_800, barFrames: 1_200)
                }
            }
        }
        let each = measure(2_000) { _ = monitor.snapshot() }
        print("PERF level monitor snapshot: \(microseconds(each)) µs")
        #expect(microseconds(each) < 1_000)
    }
}
