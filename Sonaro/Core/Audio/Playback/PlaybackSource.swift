import Accelerate
import AVFAudio
import CryptoKit
import Foundation

/// Random access to the decrypted audio of one recording, chunk by chunk, entirely in memory.
/// Used only from the playback feeder queue.
final class PlaybackSource: @unchecked Sendable {
    struct Segment {
        let reader: SegmentReader
        let audio: [ChunkLocation]
        /// Start time of each audio chunk relative to the segment start.
        let chunkStarts: [TimeInterval]
        let format: AVAudioFormat
        let startSeconds: TimeInterval
        let duration: TimeInterval
    }

    enum SourceError: Error { case unsupportedFormat, noAudio }

    let id: UUID
    let segments: [Segment]
    let duration: TimeInterval
    private let key: SymmetricKey

    convenience init(id: UUID, store: RecordingStore, privateKey: any KeyAgreementPrivateKey) throws {
        try self.init(id: id, store: store, keys: RecordingKeys(privateKey))
    }

    init(id: UUID, store: RecordingStore, keys: RecordingKeys) throws {
        var segments: [Segment] = []
        var elapsed: TimeInterval = 0
        var key: SymmetricKey?
        for url in store.segmentURLs(id) {
            guard let reader = try? SegmentReader(url: url), reader.header.recordingID == id else { break }
            if key == nil { key = try keys.key(for: id, wrapped: reader.header.wrappedKey) }
            let scan = try reader.scan()
            let channels = Int(reader.header.channelCount)
            let rate = reader.header.sampleRate
            guard let format = Self.makeFormat(sampleRate: rate, channels: channels) else { throw SourceError.unsupportedFormat }
            var starts: [TimeInterval] = []
            var audio: [ChunkLocation] = []
            var t: TimeInterval = 0
            for location in scan.chunks where location.type == .audio {
                audio.append(location)
                starts.append(t)
                t += Double(AudioPayload.frameCount(sealedLength: location.sealedLength, channelCount: channels)) / rate
            }
            segments.append(Segment(reader: reader, audio: audio, chunkStarts: starts, format: format,
                                    startSeconds: elapsed, duration: t))
            elapsed += t
            if scan.damage != nil { break } // later segments may exist, but the timeline stops at damage
        }
        guard let key, !segments.isEmpty else { throw SourceError.noAudio }
        self.id = id
        self.key = key
        self.segments = segments
        self.duration = elapsed
    }

    /// Segment, chunk and frame offset for a position in seconds.
    func locate(_ seconds: TimeInterval) -> (segment: Int, chunk: Int, frameOffset: Int) {
        let target = max(0, min(seconds, duration))
        for (s, segment) in segments.enumerated() where target < segment.startSeconds + segment.duration || s == segments.count - 1 {
            let local = target - segment.startSeconds
            var chunk = 0
            for (i, start) in segment.chunkStarts.enumerated() where start <= local { chunk = i }
            let offset = Int(((local - (segment.chunkStarts.isEmpty ? 0 : segment.chunkStarts[chunk])) * segment.format.sampleRate).rounded(.down))
            return (s, chunk, max(0, offset))
        }
        return (0, 0, 0)
    }

    /// Decrypts and authenticates one audio chunk into a non-interleaved float buffer.
    func buffer(segment s: Int, chunk c: Int) throws -> AVAudioPCMBuffer {
        let segment = segments[s]
        let location = segment.audio[c]
        let plaintext = try segment.reader.open(location, key: key)
        let channels = Int(segment.format.channelCount)
        let frames = (plaintext.count - AudioPayload.headerLength) / (4 * channels)
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: segment.format, frameCapacity: AVAudioFrameCount(frames)),
              let destination = buffer.floatChannelData else {
            throw ContainerError.malformedPayload(index: location.index)
        }
        buffer.frameLength = AVAudioFrameCount(frames)
        plaintext.withUnsafeBytes { raw in
            let base = AudioPayload.headerLength
            for frame in 0..<frames {
                for channel in 0..<channels {
                    destination[channel][frame] = raw.loadUnaligned(fromByteOffset: base + (frame * channels + channel) * 4,
                                                                    as: Float.self)
                }
            }
        }
        return buffer
    }

    /// Loudest sample per time slice across the whole recording (linear, 0…1), for the overview
    /// waveform. Decrypts every audio chunk in memory, one at a time; nothing is written to disk.
    /// Use a separate source from the one feeding the player (readers are not thread-safe).
    func overview(bins: Int, isCancelled: () -> Bool = { false }) throws -> [Float] {
        guard bins > 0, duration > 0 else { return [] }
        var peaks = [Float](repeating: 0, count: bins)
        let binSeconds = duration / Double(bins)
        for segment in segments {
            let channels = Int(segment.format.channelCount)
            let rate = segment.format.sampleRate
            for (c, location) in segment.audio.enumerated() {
                if isCancelled() { throw CancellationError() }
                let plaintext = try segment.reader.open(location, key: key)
                let chunkStart = segment.startSeconds + segment.chunkStarts[c]
                let frames = (plaintext.count - AudioPayload.headerLength) / (4 * channels)
                guard frames > 0 else { continue }
                plaintext.withUnsafeBytes { raw in
                    guard let base = raw.baseAddress?.advanced(by: AudioPayload.headerLength) else { return }
                    // Data storage is malloc-aligned and the header is 12 bytes, so floats are 4-byte aligned.
                    let samples = base.assumingMemoryBound(to: Float.self)
                    var frame = 0
                    while frame < frames {
                        let t = chunkStart + Double(frame) / rate
                        let bin = min(bins - 1, Int(t / binSeconds))
                        let binEnd = Double(bin + 1) * binSeconds
                        let endFrame = min(frames, max(frame + 1, Int(((binEnd - chunkStart) * rate).rounded(.up))))
                        var peak: Float = 0
                        vDSP_maxmgv(samples + frame * channels, 1, &peak, vDSP_Length((endFrame - frame) * channels))
                        peaks[bin] = max(peaks[bin], min(peak, 1))
                        frame = endFrame
                    }
                }
            }
        }
        return peaks
    }

    // MARK: - Export

    /// Frames stored in one segment (from the authenticated chunk lengths).
    func frameCount(segment s: Int) -> Int {
        let channels = Int(segments[s].format.channelCount)
        return segments[s].audio.reduce(0) { $0 + AudioPayload.frameCount(sealedLength: $1.sealedLength, channelCount: channels) }
    }

    /// Groups of consecutive segments that share sample rate and channel count. A route change to an
    /// input with another format starts a new group; groups are exported as separate files, because
    /// joining them would need resampling or channel conversion.
    var formatRuns: [Range<Int>] {
        var runs: [Range<Int>] = []
        var start = 0
        for s in segments.indices.dropFirst() {
            let a = segments[s - 1].format, b = segments[s].format
            if a.sampleRate != b.sampleRate || a.channelCount != b.channelCount {
                runs.append(start..<s)
                start = s
            }
        }
        if !segments.isEmpty { runs.append(start..<segments.count) }
        return runs
    }

    /// Decrypts the audio chunks of one segment in order, one at a time, and passes each chunk's
    /// interleaved little-endian Float32 samples exactly as recorded. Only one chunk is in memory at
    /// a time.
    func forEachSampleBlock(segment s: Int, isCancelled: () -> Bool = { false },
                            _ body: (UnsafeRawBufferPointer) throws -> Void) throws {
        let segment = segments[s]
        let channels = Int(segment.format.channelCount)
        for location in segment.audio {
            if isCancelled() { throw CancellationError() }
            let plaintext = try segment.reader.open(location, key: key)
            let frames = (plaintext.count - AudioPayload.headerLength) / (4 * channels)
            guard frames > 0 else { continue }
            try plaintext.withUnsafeBytes { raw in
                try body(UnsafeRawBufferPointer(rebasing: raw[AudioPayload.headerLength ..< AudioPayload.headerLength + frames * channels * 4]))
            }
        }
    }

    // MARK: - Encrypted waveform cache

    /// Bins kept for the player waveform: enough for any screen width, reduced when drawn.
    static let overviewBins = 1_200
    private static let overviewAAD = Data("Sonaro overview v1".utf8)

    /// The waveform peaks saved next to the recording, sealed with the recording's own key
    /// (AES-256-GCM, recording ID authenticated). Nil if missing, from another duration, or damaged.
    func cachedOverview(store: RecordingStore) -> [Float]? {
        guard let sealed = try? Data(contentsOf: store.overviewURL(id)),
              let box = try? AES.GCM.SealedBox(combined: sealed),
              let plain = try? AES.GCM.open(box, using: key, authenticating: Self.overviewAAD + id.bytes),
              plain.count >= 12 else { return nil }
        let storedDuration = plain.prefix(8).withUnsafeBytes { $0.loadUnaligned(as: Double.self) }
        let count = Int(plain.dropFirst(8).prefix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
        guard abs(storedDuration - duration) < 0.001, plain.count == 12 + count * 4 else { return nil }
        return plain.dropFirst(12).withUnsafeBytes { raw in
            (0..<count).map { raw.loadUnaligned(fromByteOffset: $0 * 4, as: Float.self) }
        }
    }

    /// Saves the peaks encrypted; plaintext never touches the disk.
    func storeOverview(_ peaks: [Float], store: RecordingStore) {
        var plain = Data()
        withUnsafeBytes(of: duration) { plain.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(peaks.count)) { plain.append(contentsOf: $0) }
        peaks.withUnsafeBytes { plain.append(contentsOf: $0) }
        guard let sealed = try? AES.GCM.seal(plain, using: key, authenticating: Self.overviewAAD + id.bytes).combined else { return }
        try? sealed.write(to: store.overviewURL(id), options: [.atomic, .completeFileProtection])
    }

    /// Cached peaks, or computed from the audio (and then cached).
    func loadOverview(store: RecordingStore, isCancelled: () -> Bool) throws -> [Float] {
        if let cached = cachedOverview(store: store) { return cached }
        let peaks = try overview(bins: Self.overviewBins, isCancelled: isCancelled)
        storeOverview(peaks, store: store)
        return peaks
    }

    static func makeFormat(sampleRate: Double, channels: Int) -> AVAudioFormat? {
        if channels <= 2 {
            return AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
                                 channels: AVAudioChannelCount(channels), interleaved: false)
        }
        guard let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | UInt32(channels)) else {
            return nil
        }
        return AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, interleaved: false, channelLayout: layout)
    }
}
