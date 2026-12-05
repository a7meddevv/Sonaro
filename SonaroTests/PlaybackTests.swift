import AVFAudio
import CryptoKit
import Foundation
import Testing
@testable import Sonaro

/// Regression tests for "recordings could not be opened or played after saving". They cover the
/// whole path from capture to the samples the playback graph renders, without the audio hardware.
@Suite("Playback path")
struct PlaybackTests {
    /// Deinterleaves a whole recording from the source, chunk by chunk.
    private func decodeAll(_ source: PlaybackSource) throws -> [[Float]] {
        let channels = Int(source.segments[0].format.channelCount)
        var out = [[Float]](repeating: [], count: channels)
        for (s, segment) in source.segments.enumerated() {
            for c in segment.audio.indices {
                let buffer = try source.buffer(segment: s, chunk: c)
                let data = try #require(buffer.floatChannelData)
                for ch in 0..<channels {
                    out[ch].append(contentsOf: UnsafeBufferPointer(start: data[ch], count: Int(buffer.frameLength)))
                }
            }
        }
        return out
    }

    private func deinterleave(_ chunks: [[Float]], channels: Int) -> [[Float]] {
        var out = [[Float]](repeating: [], count: channels)
        for chunk in chunks {
            for (i, v) in chunk.enumerated() { out[i % channels].append(v) }
        }
        return out
    }

    private func bitsEqual(_ a: [Float], _ b: [Float]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { $0.bitPattern == $1.bitPattern }
    }

    @Test func sourceDecodesBitExact() throws {
        let fx = try Fixture()
        let id = UUID()
        let key = SymmetricKey(size: .bits256)
        let written = try fx.writeSegment(id: id, key: key, chunks: 6, framesPerChunk: 1000, channels: 2)
        let source = try PlaybackSource(id: id, store: fx.store, privateKey: fx.libraryKey)
        #expect(abs(source.duration - 6000.0 / 48_000) < 1e-9)
        let decoded = try decodeAll(source)
        let expected = deinterleave(written, channels: 2)
        #expect(bitsEqual(decoded[0], expected[0]))
        #expect(bitsEqual(decoded[1], expected[1]))
    }

    @Test func multiSegmentDurationAndLocate() throws {
        let fx = try Fixture()
        let id = UUID()
        let key = SymmetricKey(size: .bits256)
        try fx.writeSegment(id: id, segment: 0, key: key, chunks: 4, framesPerChunk: 1200, channels: 1, complete: false)
        try fx.writeSegment(id: id, segment: 1, key: key, chunks: 2, framesPerChunk: 2400, channels: 1)
        let source = try PlaybackSource(id: id, store: fx.store, privateKey: fx.libraryKey)
        #expect(source.segments.count == 2)
        #expect(abs(source.duration - 9600.0 / 48_000) < 1e-9)
        let first = 4800.0 / 48_000
        let inSecond = source.locate(first + 0.06)
        #expect(inSecond.segment == 1)
        #expect(inSecond.chunk == 1)
        #expect(abs(inSecond.frameOffset - 480) <= 1) // seconds → frames may round by one
        let inFirst = source.locate(0.03)
        #expect(inFirst.segment == 0 && inFirst.chunk == 1)
        #expect(abs(inFirst.frameOffset - 240) <= 1)
        #expect(source.locate(source.duration + 5).segment == 1)
    }

    @Test func capturePathRoundTrip() async throws {
        let fx = try Fixture()
        let id = UUID()
        let format = CaptureWriter.Format(sampleRate: 48_000, channelCount: 2)
        let writer = try CaptureWriter(recordingID: id, store: fx.store, publicKey: fx.libraryKey.publicKey,
                                       format: format,
                                       metadata: RecordingMetadata(createdAt: Date(), name: "Capture", mode: .maximumQuality,
                                                                   inputName: "Mic", inputPortType: "MicrophoneBuiltIn"))
        let ring = writer.currentRing
        var written: [[Float]] = []
        for block in 0..<60 { // 60 × 1024 frames ≈ 1.28 s, as the input tap would deliver it
            let samples = Fixture.testSignal(frames: 1024, channels: 2, seed: block)
            let accepted = samples.withUnsafeBufferPointer { ring.write(interleaved: $0.baseAddress!, frames: 1024) }
            #expect(accepted)
            written.append(samples)
        }
        await withCheckedContinuation { continuation in
            writer.finish { continuation.resume() }
        }

        let summary = RecordingLoader.load(id, store: fx.store, privateKey: fx.libraryKey)
        #expect(summary.integrity == .complete)
        #expect(abs(summary.duration - 61_440.0 / 48_000) < 1e-6)
        #expect(summary.metadata.name == "Capture")

        let source = try PlaybackSource(id: id, store: fx.store, privateKey: fx.libraryKey)
        let decoded = try decodeAll(source)
        let expected = deinterleave(written, channels: 2)
        #expect(bitsEqual(decoded[0], expected[0]))
        #expect(bitsEqual(decoded[1], expected[1]))
    }

    /// Renders the exact graph the player uses, offline, and checks that 1× playback delivers the
    /// decoded samples unchanged (time-pitch bypassed, unity mixer).
    @Test(arguments: [1, 2])
    func graphIsTransparentAtNormalSpeed(channels: Int) throws {
        let fx = try Fixture()
        let id = UUID()
        let key = SymmetricKey(size: .bits256)
        try fx.writeSegment(id: id, key: key, chunks: 3, framesPerChunk: 2048, channels: channels)
        let source = try PlaybackSource(id: id, store: fx.store, privateKey: fx.libraryKey)
        let format = source.segments[0].format

        let engine = AVAudioEngine()
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 1024)
        let nodes = PlaybackGraph.build(on: engine, format: format, rate: 1)
        #expect(nodes.timePitch?.bypass ?? true)
        try engine.start()
        for c in source.segments[0].audio.indices {
            nodes.player.scheduleBuffer(try source.buffer(segment: 0, chunk: c))
        }
        nodes.player.play()

        let total = 3 * 2048
        let out = try #require(AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 1024))
        var rendered = [[Float]](repeating: [], count: channels)
        while rendered[0].count < total {
            let status = try engine.renderOffline(1024, to: out)
            #expect(status == .success)
            let data = try #require(out.floatChannelData)
            for ch in 0..<channels {
                rendered[ch].append(contentsOf: UnsafeBufferPointer(start: data[ch], count: Int(out.frameLength)))
            }
        }
        engine.stop()

        let expected = try decodeAll(source)
        for ch in 0..<channels {
            let got = Array(rendered[ch].prefix(total))
            let maxError = zip(got, expected[ch]).map { abs($0 - $1) }.max() ?? 0
            #expect(maxError <= 1e-6, "channel \(ch): max error \(maxError)")
        }
    }

    @Test func overviewReflectsRealPeaks() throws {
        let fx = try Fixture()
        let id = UUID()
        let key = SymmetricKey(size: .bits256)
        try fx.writeSegment(id: id, key: key, chunks: 8, framesPerChunk: 1024, channels: 2)
        let source = try PlaybackSource(id: id, store: fx.store, privateKey: fx.libraryKey)
        let peaks = try source.overview(bins: 32)
        #expect(peaks.count == 32)
        #expect(peaks.allSatisfy { $0 >= 0 && $0 <= 1 })
        #expect(peaks.allSatisfy { $0 > 0.5 }) // the test signal is a 0.8 sine with louder spikes
        #expect(try source.overview(bins: 0).isEmpty)
        #expect(throws: CancellationError.self) { try source.overview(bins: 8) { true } }
    }
}

@Suite("Recording timer")
struct TimerTests {
    @Test func preciseClockFormat() {
        #expect(TimeInterval(0).preciseClockString == "00:00.00")
        #expect(TimeInterval(-3).preciseClockString == "00:00.00")
        #expect(TimeInterval(1.23).preciseClockString == "00:01.23")
        #expect(TimeInterval(59.999).preciseClockString == "00:59.99") // truncated, never ahead
        #expect(TimeInterval(61.5).preciseClockString == "01:01.50")
        #expect(TimeInterval(3599.999).preciseClockString == "59:59.99") // no hours under one hour
        #expect(TimeInterval(3600).preciseClockString == "01:00:00.00")
        #expect(TimeInterval(3723.456).preciseClockString == "01:02:03.45")
        #expect(TimeInterval(36_000).preciseClockString == "10:00:00.00")
        // Same width for every value under an hour, and for every value from one hour on.
        #expect(Set([0.0, 9.99, 61.5, 600, 3599.99].map { $0.preciseClockString.count }) == [8])
        #expect(Set([3600.0, 3723.456, 36_000, 359_999.99].map { $0.preciseClockString.count }) == [11])
        // Every hundredth in the first minutes formats in order (no skipped or repeated values).
        var previous = ""
        var inOrder = true
        for centis in 0..<12_000 {
            let text = (Double(centis) / 100).preciseClockString
            if centis > 0 && text <= previous { inOrder = false }
            previous = text
        }
        #expect(inOrder)
    }

    @Test func clockExtrapolatesAtMostOneBuffer() {
        let clock = CaptureClock()
        let rate = 48_000.0
        #expect(clock.extrapolation(sampleRate: rate) == 0)

        let host = mach_absolute_time()
        clock.didCapture(frames: 4800, at: AVAudioTime(hostTime: host))
        let buffer = 4800 / rate
        // Before the buffer has fully elapsed, nothing is added.
        #expect(clock.extrapolation(sampleRate: rate, now: host + AVAudioTime.hostTime(forSeconds: buffer / 2)) == 0)
        let mid = clock.extrapolation(sampleRate: rate, now: host + AVAudioTime.hostTime(forSeconds: buffer * 1.5))
        #expect(abs(mid - buffer / 2) < 0.002)
        // Long after (callbacks stopped): capped at one buffer.
        let late = clock.extrapolation(sampleRate: rate, now: host + AVAudioTime.hostTime(forSeconds: 30))
        #expect(abs(late - buffer) < 1e-9)

        clock.reset()
        #expect(clock.extrapolation(sampleRate: rate, now: host + AVAudioTime.hostTime(forSeconds: 1)) == 0)
    }
}
