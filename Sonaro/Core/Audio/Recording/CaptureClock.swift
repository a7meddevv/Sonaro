import AVFAudio
import Synchronization

/// Recorded duration from audio frames actually accepted into the capture ring.
///
/// The input tap stores the host time and length of each buffer it delivers (two atomic stores,
/// no locks). The display may advance past the last delivered buffer only by the time elapsed since
/// that buffer ended, and never by more than one buffer's length, so it stays smooth between
/// callbacks without ever running ahead of real audio by more than a few hundredths of a second.
/// While paused nothing is extrapolated.
final class CaptureClock: Sendable {
    private let lastHostTime = Atomic<UInt64>(0)
    private let lastBufferFrames = Atomic<Int>(0)

    /// Called from the input tap after a buffer was accepted.
    func didCapture(frames: Int, at time: AVAudioTime) {
        guard time.isHostTimeValid else { return }
        lastBufferFrames.store(frames, ordering: .relaxed)
        lastHostTime.store(time.hostTime, ordering: .releasing)
    }

    func reset() {
        lastHostTime.store(0, ordering: .releasing)
        lastBufferFrames.store(0, ordering: .relaxed)
    }

    /// Seconds to add to the exact captured duration for display at `now` (host time).
    func extrapolation(sampleRate: Double, now: UInt64 = mach_absolute_time()) -> TimeInterval {
        let host = lastHostTime.load(ordering: .acquiring)
        let frames = lastBufferFrames.load(ordering: .relaxed)
        guard host > 0, frames > 0, sampleRate > 0, now > host else { return 0 }
        let bufferSeconds = Double(frames) / sampleRate
        let sinceBufferEnd = AVAudioTime.seconds(forHostTime: now) - AVAudioTime.seconds(forHostTime: host) - bufferSeconds
        return min(max(sinceBufferEnd, 0), bufferSeconds)
    }
}
