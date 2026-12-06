#if DEBUG
import Foundation

/// UI-test support, Debug builds only (this whole file is compiled out of Release, TestFlight and
/// App Store builds). The CI Simulator's microphone input is silent, so with the launch argument
/// `-SonaroUITestSyntheticLevels` the live waveform is fed from a generated speech-like tone instead
/// of the silent input, so screenshots and the UI test can show the waveform moving.
/// Only the meter sees it: the recorded audio is still the real (silent) input, untouched.
final class DebugSyntheticMeter: @unchecked Sendable {
    static let isRequested = ProcessInfo.processInfo.arguments.contains("-SonaroUITestSyntheticLevels")

    private let samples: UnsafeMutablePointer<Float>
    private let length: Int
    /// Touched only by the audio thread.
    private var position = 0

    /// Two seconds of a 220 Hz tone shaped into syllables of different loudness, generated once.
    init(sampleRate: Double) {
        length = max(16_384, Int(sampleRate * 2))
        samples = .allocate(capacity: length)
        let syllable = sampleRate * 0.18
        for i in 0..<length {
            let t = Double(i)
            let word = Int(t / syllable)
            let loudness = [0.6, 0.15, 0.9, 0.35, 0.02, 0.7, 0.25, 0.5, 0.01, 0.8, 0.4][word % 11]
            let envelope = sin(.pi * (t.truncatingRemainder(dividingBy: syllable)) / syllable)
            samples[i] = Float(loudness * envelope * sin(2 * .pi * 220 * t / sampleRate))
        }
    }

    deinit { samples.deallocate() }

    /// Meters `frames` synthetic samples. Allocation-free; called from the tap instead of metering
    /// the silent Simulator input.
    func meter(into monitor: LevelMonitor, frames: Int, barFrames: Int) {
        guard frames <= length else { return }
        if position + frames > length { position = 0 }
        monitor.process(interleaved: samples + position, channelCount: 1, frames: frames, barFrames: barFrames)
        position += frames
    }
}
#endif
