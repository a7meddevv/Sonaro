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

    let segments: [Segment]
    let duration: TimeInterval
    private let key: SymmetricKey

    init(id: UUID, store: RecordingStore, privateKey: any KeyAgreementPrivateKey) throws {
        var segments: [Segment] = []
        var elapsed: TimeInterval = 0
        var key: SymmetricKey?
        for url in store.segmentURLs(id) {
            guard let reader = try? SegmentReader(url: url), reader.header.recordingID == id else { break }
            if key == nil { key = try KeyWrapping.unwrap(reader.header.wrappedKey, recordingID: id, using: privateKey) }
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
