import CryptoKit
import Foundation

/// Appends authenticated encrypted chunks to one segment file. Not thread-safe:
/// owned by the capture writer's serial queue. Plaintext never touches the disk.
final class SegmentWriter {
    let header: SegmentHeader
    let url: URL
    private let headerDigest: Data
    private let key: SymmetricKey
    private let handle: FileHandle
    private let channelCount: Int
    private(set) var nextChunkIndex: UInt64 = 0
    private(set) var framesWritten: UInt64 = 0
    private(set) var isClosed = false

    init(url: URL, header: SegmentHeader, key: SymmetricKey,
         protection: FileProtectionType = .completeUnlessOpen) throws {
        let headerData = header.encoded()
        guard !FileManager.default.fileExists(atPath: url.path),
              FileManager.default.createFile(atPath: url.path, contents: nil,
                                             attributes: [.protectionKey: protection]) else {
            throw ContainerError.fileCreationFailed
        }
        self.url = url
        self.header = header
        self.key = key
        self.channelCount = Int(header.channelCount)
        self.headerDigest = Data(SHA256.hash(data: headerData))
        self.handle = try FileHandle(forWritingTo: url)
        try handle.write(contentsOf: headerData)
    }

    deinit {
        if !isClosed { try? handle.close() }
    }

    func appendMetadata(_ metadata: RecordingMetadata) throws {
        try append(.metadata, plaintext: try Self.encoder.encode(metadata))
    }

    func appendEvent(_ event: RecordingEvent) throws {
        try append(.event, plaintext: try Self.encoder.encode(event))
    }

    /// `samples` are interleaved; count must be a multiple of the channel count.
    func appendAudio(_ samples: UnsafeBufferPointer<Float>) throws {
        let frames = samples.count / channelCount
        guard frames > 0 else { return }
        let payload = AudioPayload.encode(firstFrame: header.startFrame + framesWritten,
                                          samples: samples, channelCount: channelCount)
        try append(.audio, plaintext: payload)
        framesWritten += UInt64(frames)
    }

    /// Durably flushes everything written so far (checkpoint).
    func synchronize() throws {
        guard !isClosed else { return }
        try handle.synchronize()
    }

    /// Writes the final chunk, flushes and closes.
    func finalize(recordingComplete: Bool) throws {
        guard !isClosed else { throw ContainerError.segmentAlreadyFinalized }
        let final = SegmentFinal(segmentFrames: framesWritten, chunkCount: nextChunkIndex + 1,
                                 endedAt: Date(), recordingComplete: recordingComplete)
        try append(.final, plaintext: try Self.encoder.encode(final))
        try handle.synchronize()
        try handle.close()
        isClosed = true
    }

    /// Closes without a final chunk (used only when the disk is failing). The segment reads as partial.
    func abandon() {
        guard !isClosed else { return }
        try? handle.synchronize()
        try? handle.close()
        isClosed = true
    }

    private func append(_ type: ChunkType, plaintext: Data) throws {
        guard !isClosed else { throw ContainerError.segmentAlreadyFinalized }
        let frame = try ChunkCodec.seal(plaintext, type: type, chunkIndex: nextChunkIndex,
                                        segmentIndex: header.segmentIndex, headerDigest: headerDigest, key: key)
        try handle.write(contentsOf: frame)
        nextChunkIndex += 1
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .millisecondsSince1970
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .millisecondsSince1970
        return d
    }()
}
