import Foundation
import Testing
@testable import Sonaro

@Suite("Ring buffer")
struct RingBufferTests {
    @Test func interleavesAndPreservesOrderAcrossWrap() {
        let ring = SampleRingBuffer(channelCount: 2, capacityFrames: 5)
        var left: [Float] = [1, 2, 3]
        var right: [Float] = [-1, -2, -3]
        let ok = left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                let pointers = [l.baseAddress!, r.baseAddress!]
                return pointers.withUnsafeBufferPointer { ring.write(channels: $0.baseAddress!, frames: 3) }
            }
        }
        #expect(ok)
        var out = [Float](repeating: 0, count: 10)
        #expect(ring.read(into: &out, maxSamples: 4) == 4)
        #expect(Array(out.prefix(4)) == [1, -1, 2, -2])

        // Wraps around the end of storage.
        let more: [Float] = [4, -4, 5, -5, 6, -6]
        #expect(more.withUnsafeBufferPointer { ring.write(interleaved: $0.baseAddress!, frames: 3) })
        #expect(ring.read(into: &out, maxSamples: 10) == 8)
        #expect(Array(out.prefix(8)) == [3, -3, 4, -4, 5, -5, 6, -6])
        #expect(ring.takeDrops()?.frames == nil)
    }

    @Test func overflowIsRecordedNotHidden() {
        let ring = SampleRingBuffer(channelCount: 1, capacityFrames: 4)
        let samples: [Float] = [1, 2, 3]
        #expect(samples.withUnsafeBufferPointer { ring.write(interleaved: $0.baseAddress!, frames: 3) })
        #expect(!samples.withUnsafeBufferPointer { ring.write(interleaved: $0.baseAddress!, frames: 3) })
        let drops = ring.takeDrops()
        #expect(drops?.frames == 3)
        #expect(drops?.atFrame == 3)
        #expect(ring.takeDrops()?.frames == nil)
        #expect(ring.availableToRead == 3)
    }

    @Test func readsOnlyWholeFrames() {
        let ring = SampleRingBuffer(channelCount: 2, capacityFrames: 8)
        let samples: [Float] = [1, 2, 3, 4]
        _ = samples.withUnsafeBufferPointer { ring.write(interleaved: $0.baseAddress!, frames: 2) }
        var out = [Float](repeating: 0, count: 3)
        #expect(ring.read(into: &out, maxSamples: 3) == 2)
    }
}

@Suite("Recorder state machine")
struct RecorderStateTests {
    @Test func legalPath() {
        let path: [RecorderState] = [.idle, .preparing, .recording, .paused, .recording, .interrupted, .recording, .finalizing, .idle]
        for (from, to) in zip(path, path.dropFirst()) {
            #expect(from.canTransition(to: to), "\(from) → \(to)")
        }
    }

    @Test func conflictingCommandsAreRejected() {
        #expect(!RecorderState.recording.canTransition(to: .preparing)) // second start while recording
        #expect(!RecorderState.idle.canTransition(to: .finalizing))     // stop with nothing recording
        #expect(!RecorderState.idle.canTransition(to: .recording))      // resume with nothing recording
        #expect(!RecorderState.finalizing.canTransition(to: .recording))
        #expect(!RecorderState.preparing.canTransition(to: .preparing)) // double tap on start
    }

    @Test func activeStates() {
        #expect(RecorderState.recording.isActive)
        #expect(RecorderState.interrupted.isActive)
        #expect(!RecorderState.idle.isActive)
        #expect(!RecorderState.failed(.noInputAvailable).isActive)
    }
}

@Suite("Level monitor")
struct LevelMonitorTests {
    @Test func measuresRealPeaksAndClipping() {
        let monitor = LevelMonitor()
        var left: [Float] = [0, 0.5, -0.25, 0]
        var right: [Float] = [0, 1.0, -1.0, 0]
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                let pointers = [l.baseAddress!, r.baseAddress!]
                pointers.withUnsafeBufferPointer { monitor.process(channels: $0.baseAddress!, channelCount: 2, frames: 4, barFrames: 4) }
            }
        }
        let snapshot = monitor.snapshot()
        #expect(abs(snapshot.peakDBFS[0] - 20 * log10(0.5)) < 0.001)
        #expect(abs(snapshot.peakDBFS[1]) < 0.001)
        #expect(snapshot.clipCount == 1)
        #expect(snapshot.waveform == [1.0])
        #expect(snapshot.hasSignal)
    }

    /// Bars span buffer boundaries, so their count follows the recorded frames exactly (the live
    /// waveform scrolls in step with the timer), and each bar is the true peak of its frames.
    @Test func barsCarryAcrossBuffers() {
        let monitor = LevelMonitor()
        var samples = [Float](repeating: 0, count: 500)
        for buffer in 0..<5 {
            samples[0] = buffer == 2 ? 0.75 : 0.1 // buffer 2 starts at frame 1000, inside bar 0
            samples.withUnsafeMutableBufferPointer { m in
                [m.baseAddress!].withUnsafeBufferPointer {
                    monitor.process(channels: $0.baseAddress!, channelCount: 1, frames: 500, barFrames: 1200)
                }
            }
        }
        let snapshot = monitor.snapshot()
        #expect(snapshot.totalBars == 2)        // 2500 frames = 2 bars of 1200 + 100 pending
        #expect(snapshot.pendingFrames == 100)
        #expect(snapshot.waveform == [0.75, 0.1])
    }

    @Test func silenceDrawsSilence() {
        let monitor = LevelMonitor()
        var samples = [Float](repeating: 0, count: 4800)
        samples.withUnsafeMutableBufferPointer { m in
            [m.baseAddress!].withUnsafeBufferPointer {
                monitor.process(channels: $0.baseAddress!, channelCount: 1, frames: 4800, barFrames: 1200)
            }
        }
        let snapshot = monitor.snapshot()
        #expect(snapshot.waveform == [0, 0, 0, 0])
        #expect(!snapshot.hasSignal)
    }
}
