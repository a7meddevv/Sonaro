import Foundation
import Testing
@testable import Sonaro

/// The live waveform from known sample levels to the bars drawn: the regression for the static
/// waveform of 1.0 (5). Pure logic; the Simulator UI test `testLiveWaveformMoves` checks the screen.
@Suite("Live waveform")
struct LiveWaveformTests {
    /// Feeds `bars` bars of a constant-amplitude square wave per entry (one channel, 1200 frames a bar).
    private func feed(_ monitor: LevelMonitor, amplitudes: [Float], barFrames: Int = 1200, channels: Int = 1,
                      interleaved: Bool = false) {
        for amplitude in amplitudes {
            var samples = [Float](repeating: 0, count: barFrames * channels)
            for i in samples.indices { samples[i] = i % 2 == 0 ? amplitude : -amplitude }
            samples.withUnsafeMutableBufferPointer { buffer in
                if interleaved {
                    monitor.process(interleaved: buffer.baseAddress!, channelCount: channels, frames: barFrames, barFrames: barFrames)
                } else {
                    let pointers = (0..<channels).map { buffer.baseAddress! + $0 * barFrames }
                    pointers.withUnsafeBufferPointer {
                        monitor.process(channels: $0.baseAddress!, channelCount: channels, frames: barFrames, barFrames: barFrames)
                    }
                }
            }
        }
    }

    @Test func knownLevelsBecomeKnownBars() {
        let monitor = LevelMonitor()
        feed(monitor, amplitudes: [0.1, 0.5, 1.0])
        let snapshot = monitor.waveformSnapshot()
        #expect(snapshot.totalBars == 3)
        #expect(snapshot.peaks == [0.1, 0.5, 1.0])
        let frame = LiveWaveformLayout.frame(waveform: snapshot.peaks, totalBars: 3, head: 3, visibleBars: 50, date: .now)
        #expect(frame.levels.count == 3)
        #expect(abs(frame.levels[0] - 0.6) < 0.001)                       // -20 dBFS
        #expect(abs(frame.levels[1] - (1 + 20 * log10(0.5) / 50)) < 0.001) // -6 dBFS
        #expect(frame.levels[2] == 1)                                     // full scale
    }

    @Test func louderAndQuieterBarsDiffer() {
        let monitor = LevelMonitor()
        feed(monitor, amplitudes: [0.02, 0.6, 0.02, 0.02, 0.3, 0.001])
        let s = monitor.waveformSnapshot()
        let frame = LiveWaveformLayout.frame(waveform: s.peaks, totalBars: s.totalBars, head: 6, visibleBars: 50, date: .now)
        #expect(Set(frame.levels).count > 3, "bars follow the signal, never uniform")
        #expect(frame.levels[1] > frame.levels[0])
        #expect(frame.levels[4] > frame.levels[3])
    }

    @Test func interleavedInputDrawsTheSameBars() {
        let a = LevelMonitor(), b = LevelMonitor()
        feed(a, amplitudes: [0.2, 0.7, 0.05], channels: 2, interleaved: false)
        feed(b, amplitudes: [0.2, 0.7, 0.05], channels: 2, interleaved: true)
        #expect(a.waveformSnapshot().peaks == b.waveformSnapshot().peaks)
        #expect(b.waveformSnapshot().totalBars == 3)
    }

    @Test func everyTickIsANewFrame() {
        // Same audio, later display time: still a different value, so the canvas is redrawn.
        let peaks: [Float] = [0.1, 0.2]
        let first = LiveWaveformLayout.frame(waveform: peaks, totalBars: 2, head: 2, visibleBars: 10, date: Date(timeIntervalSince1970: 1))
        let second = LiveWaveformLayout.frame(waveform: peaks, totalBars: 2, head: 2, visibleBars: 10, date: Date(timeIntervalSince1970: 1.008))
        #expect(first != second)
    }

    @Test func stripScrollsWithTheCapturedFrames() {
        let monitor = LevelMonitor()
        var heads: [Double] = []
        let position = WaveformScrollState()
        for _ in 0..<8 {
            feed(monitor, amplitudes: [0.3])
            let s = monitor.waveformSnapshot()
            let target = LiveWaveformLayout.head(totalBars: s.totalBars, pendingFrames: s.pendingFrames,
                                                 barFrames: s.barFrames, extrapolatedFrames: 0)
            heads.append(position.advance(to: target, barsAvailable: s.totalBars))
        }
        #expect(heads == [0, 0, 0, 0, 1, 2, 3, 4]) // drawn `lagBars` behind, then one bar per 50 ms
        let frame = LiveWaveformLayout.frame(waveform: monitor.waveformSnapshot().peaks, totalBars: 8,
                                             head: 4.25, visibleBars: 50, date: .now)
        #expect(frame.levels.count == 4)
        #expect(abs(frame.offset - 0.25) < 1e-9)
    }

    @Test func pausedRecordingFreezesTheStrip() {
        let monitor = LevelMonitor()
        feed(monitor, amplitudes: [0.3, 0.4, 0.5, 0.6, 0.7, 0.8])
        let before = monitor.waveformSnapshot()
        // No buffers arrive while paused: nothing changes, nothing is invented.
        let after = monitor.waveformSnapshot()
        #expect(before == after)
    }

    @Test func onlyVisibleBarsAreDrawn() {
        let peaks = [Float](repeating: 0.5, count: 200)
        let frame = LiveWaveformLayout.frame(waveform: peaks, totalBars: 200, head: 200, visibleBars: 70, date: .now)
        #expect(frame.levels.count == 70)
    }

    @Test func ringKeepsTheNewestBarsInOrder() {
        let monitor = LevelMonitor()
        let count = LevelMonitor.waveformLength + 37
        feed(monitor, amplitudes: (0..<count).map { Float($0 % 100) / 100 })
        let s = monitor.waveformSnapshot()
        #expect(s.totalBars == count)
        #expect(s.peaks.count == LevelMonitor.waveformLength)
        #expect(s.peaks.last == Float((count - 1) % 100) / 100)
        #expect(s.peaks.first == Float(37 % 100) / 100)
    }

    @Test func sampleRateChangeKeepsCounting() {
        // A route change to an input at another rate changes the bar length; bars keep counting.
        let monitor = LevelMonitor()
        feed(monitor, amplitudes: [0.2, 0.2], barFrames: 2400)
        feed(monitor, amplitudes: [0.4, 0.4, 0.4], barFrames: 2205)
        let s = monitor.waveformSnapshot()
        #expect(s.totalBars == 5)
        #expect(s.barFrames == 2205)
    }

    @Test func releaseNeverLowersARealPeak() {
        let levels: [Float] = [1, 0, 0.9, 0.1, 0.1]
        let released = WaveformStyle.released(levels)
        for i in levels.indices { #expect(released[i] >= levels[i]) }
        #expect(released[1] == 0.5)   // display-only release after a loud bar
        #expect(released[2] == 0.9)   // attack is instant
    }

    @Test func barsAreRoundAndCentred() {
        let silent = WaveformStyle.barRect(x: 0, level: 0, height: 44)
        #expect(silent.width == silent.height)    // silence is a dot
        let loud = WaveformStyle.barRect(x: 0, level: 1, height: 44)
        #expect(loud.height == 44 && loud.minY == 0)
        let half = WaveformStyle.barRect(x: 0, level: 0.5, height: 44)
        #expect(half.midY == 22)                   // vertically symmetric
    }
}
