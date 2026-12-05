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
        /// Linear peak values (0…1), oldest first. Each entry covers about 25 ms of audio.
        var waveform: [Float]
        var hasSignal: Bool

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
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func reset() {
        state.withLock { $0 = State() }
    }

    /// Called from the input tap with non-interleaved channel data. Never blocks.
    func process(channels: UnsafePointer<UnsafeMutablePointer<Float>>, channelCount: Int, frames: Int,
                 barFrames: Int = 1024) {
        guard frames > 0 else { return }
        let count = min(channelCount, Self.maxChannels)
        let block = max(1, barFrames)
        _ = state.withLockIfAvailable { s in
            s.channelCount = count
            var bufferPeak: Float = 0
            for c in 0..<count {
                var peak: Float = 0
                var rms: Float = 0
                vDSP_maxmgv(channels[c], 1, &peak, vDSP_Length(frames))
                vDSP_rmsqv(channels[c], 1, &rms, vDSP_Length(frames))
                s.peak[c] = peak
                s.rms[c] = rms
                bufferPeak = max(bufferPeak, peak)
            }
            s.peakHold = max(s.peakHold, bufferPeak)
            if bufferPeak >= Self.clipThreshold { s.clipCount += 1 }
            // One waveform bar per `block` frames: the loudest sample of any channel in that span.
            var start = 0
            while start < frames {
                let length = min(block, frames - start)
                var barPeak: Float = 0
                for c in 0..<count {
                    var peak: Float = 0
                    vDSP_maxmgv(channels[c] + start, 1, &peak, vDSP_Length(length))
                    barPeak = max(barPeak, peak)
                }
                s.waveform[s.waveformWrite] = barPeak
                s.waveformWrite = (s.waveformWrite + 1) % Self.waveformLength
                s.waveformFilled = min(s.waveformFilled + 1, Self.waveformLength)
                start += length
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
                            hasSignal: (0..<n).contains { s.peak[$0] > 0.0001 })
        }
    }

    static func dbfs(_ linear: Float) -> Float {
        linear > 0 ? 20 * log10(linear) : -.infinity
    }
}
