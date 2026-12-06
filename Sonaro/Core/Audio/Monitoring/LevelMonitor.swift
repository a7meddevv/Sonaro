import Accelerate
import os

/// Real-time level metering from the actual captured samples (vDSP). Fixed-size state; the
/// producer side performs no allocation and never waits: if the UI is reading at that instant,
/// the meter skips that buffer (the audio itself is unaffected). The UI polls `snapshot()`.
final class LevelMonitor: @unchecked Sendable {
    static let maxChannels = 8
    static let waveformLength = 240
    /// 0 dBFS within float rounding — treated as clipping.
    static let clipThreshold: Float = 0.9999

    struct Snapshot: Equatable {
        var peakDBFS: [Float]
        var rmsDBFS: [Float]
        var peakHoldDBFS: Float
        var clipCount: Int
        /// Linear peak values (0…1), oldest first. Each entry covers `barFrames` frames (50 ms).
        var waveform: [Float]
        var hasSignal: Bool
        /// Bars completed since the recording started; the last entry of `waveform` is bar `totalBars - 1`.
        var totalBars: Int = 0
        /// Frames already counted toward the next, unfinished bar.
        var pendingFrames: Int = 0
        var barFrames: Int = 1024

        static let silent = Snapshot(peakDBFS: [], rmsDBFS: [], peakHoldDBFS: -.infinity,
                                     clipCount: 0, waveform: [], hasSignal: false)
    }

    private struct State {
        var channelCount = 0
        var peak = [Float](repeating: 0, count: LevelMonitor.maxChannels)
        var rms = [Float](repeating: 0, count: LevelMonitor.maxChannels)
        var peakHold: Float = 0
        var clipCount = 0
        var waveform = [Float](repeating: 0, count: LevelMonitor.waveformLength)
        var waveformWrite = 0
        var waveformFilled = 0
        var totalBars = 0
        var barFrames = 1024
        /// The unfinished bar carries over between buffers, so every bar covers exactly
        /// `barFrames` frames and bars stay in step with the recorded duration.
        var pendingPeak: Float = 0
        var pendingFrames = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func reset() {
        state.withLock { $0 = State() }
    }

    /// Called from the input tap with non-interleaved channel data. Never blocks.
    func process(channels: UnsafePointer<UnsafeMutablePointer<Float>>, channelCount: Int, frames: Int,
                 barFrames: Int = 1024) {
        let count = min(channelCount, Self.maxChannels)
        process(count: count, frames: frames, barFrames: barFrames) { c in (UnsafePointer(channels[c]), 1) }
    }

    /// Called from the input tap with interleaved data (some external interfaces deliver it).
    /// Same result as the non-interleaved form: every captured buffer reaches the waveform.
    func process(interleaved data: UnsafePointer<Float>, channelCount: Int, frames: Int, barFrames: Int = 1024) {
        let count = min(channelCount, Self.maxChannels)
        process(count: count, frames: frames, barFrames: barFrames) { c in (data + c, channelCount) }
    }

    /// `channel(c)` gives the first sample of channel `c` and the distance between its samples.
    private func process(count: Int, frames: Int, barFrames: Int,
                         channel: (Int) -> (UnsafePointer<Float>, Int)) {
        guard frames > 0, count > 0 else { return }
        let block = max(1, barFrames)
        _ = state.withLockIfAvailable { s in
            s.channelCount = count
            var bufferPeak: Float = 0
            for c in 0..<count {
                let (base, stride) = channel(c)
                var peak: Float = 0
                var rms: Float = 0
                vDSP_maxmgv(base, vDSP_Stride(stride), &peak, vDSP_Length(frames))
                vDSP_rmsqv(base, vDSP_Stride(stride), &rms, vDSP_Length(frames))
                s.peak[c] = peak
                s.rms[c] = rms
                bufferPeak = max(bufferPeak, peak)
            }
            s.peakHold = max(s.peakHold, bufferPeak)
            if bufferPeak >= Self.clipThreshold { s.clipCount += 1 }
            // One waveform bar per `block` frames: the loudest sample of any channel in that span.
            if s.barFrames != block {
                s.barFrames = block
                s.pendingFrames = 0
                s.pendingPeak = 0
            }
            var start = 0
            while start < frames {
                let length = min(block - s.pendingFrames, frames - start)
                var spanPeak: Float = 0
                for c in 0..<count {
                    let (base, stride) = channel(c)
                    var peak: Float = 0
                    vDSP_maxmgv(base + start * stride, vDSP_Stride(stride), &peak, vDSP_Length(length))
                    spanPeak = max(spanPeak, peak)
                }
                s.pendingPeak = max(s.pendingPeak, spanPeak)
                s.pendingFrames += length
                start += length
                if s.pendingFrames == block {
                    s.waveform[s.waveformWrite] = s.pendingPeak
                    s.waveformWrite = (s.waveformWrite + 1) % Self.waveformLength
                    s.waveformFilled = min(s.waveformFilled + 1, Self.waveformLength)
                    s.totalBars += 1
                    s.pendingFrames = 0
                    s.pendingPeak = 0
                }
            }
        }
    }

    func snapshot() -> Snapshot {
        state.withLock { s in
            let n = s.channelCount
            var wave: [Float] = []
            wave.reserveCapacity(s.waveformFilled)
            let start = (s.waveformWrite - s.waveformFilled + Self.waveformLength) % Self.waveformLength
            for i in 0..<s.waveformFilled { wave.append(s.waveform[(start + i) % Self.waveformLength]) }
            return Snapshot(peakDBFS: (0..<n).map { Self.dbfs(s.peak[$0]) },
                            rmsDBFS: (0..<n).map { Self.dbfs(s.rms[$0]) },
                            peakHoldDBFS: Self.dbfs(s.peakHold),
                            clipCount: s.clipCount,
                            waveform: wave,
                            hasSignal: (0..<n).contains { s.peak[$0] > 0.0001 },
                            totalBars: s.totalBars,
                            pendingFrames: s.pendingFrames,
                            barFrames: s.barFrames)
        }
    }

    /// Only what the live waveform needs, for every display frame. The copy is made into memory
    /// allocated before the lock is taken, so the audio thread is never kept waiting by an allocation
    /// and never has to copy the ring itself.
    struct WaveformSnapshot: Equatable {
        /// Linear peaks (0…1), oldest first; the last entry is bar `totalBars - 1`.
        var peaks: [Float]
        var totalBars: Int
        var pendingFrames: Int
        var barFrames: Int
    }

    func waveformSnapshot() -> WaveformSnapshot {
        var peaks = [Float](repeating: 0, count: Self.waveformLength)
        let (filled, total, pending, bar) = peaks.withUnsafeMutableBufferPointer { destination in
            state.withLock { s in
                let start = (s.waveformWrite - s.waveformFilled + Self.waveformLength) % Self.waveformLength
                s.waveform.withUnsafeBufferPointer { source in
                    for i in 0..<s.waveformFilled { destination[i] = source[(start + i) % Self.waveformLength] }
                }
                return (s.waveformFilled, s.totalBars, s.pendingFrames, s.barFrames)
            }
        }
        peaks.removeLast(Self.waveformLength - filled)
        return WaveformSnapshot(peaks: peaks, totalBars: total, pendingFrames: pending, barFrames: bar)
    }

    static func dbfs(_ linear: Float) -> Float {
        linear > 0 ? 20 * log10(linear) : -.infinity
    }
}
