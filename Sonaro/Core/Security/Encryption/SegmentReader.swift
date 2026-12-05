import CryptoKit
import Foundation

struct ChunkLocation: Equatable, Sendable {
    var type: ChunkType
    var index: UInt64
    /// Offset of the sealed bytes (after the frame header).
    var sealedOffset: UInt64
    var sealedLength: Int
}

struct SegmentScan: Sendable {
    var chunks: [ChunkLocation]
    /// Set when scanning stopped before the end of the file (truncated or damaged tail).
    var damage: ContainerError?
    var hasFinal: Bool { chunks.last?.type == .final }
    var audioFrames: Int
}

/// Reads one segment file. Structural scanning needs no key; opening chunks does.
final class SegmentReader {
    let url: URL
    let header: SegmentHeader
    let headerLength: Int
    private let headerDigest: Data
    private let handle: FileHandle

    init(url: URL) throws {
        self.url = url
        handle = try FileHandle(forReadingFrom: url)
        let prefix = try handle.read(upToCount: SegmentHeader.prefixLength) ?? Data()
        let bodyLength = try SegmentHeader.bodyLength(fromPrefix: prefix)
        let body = try handle.read(upToCount: bodyLength) ?? Data()
        guard body.count == bodyLength else { throw ContainerError.malformedHeader }
        let headerData = prefix + body
        header = try SegmentHeader.decode(headerData)
        headerLength = headerData.count
        headerDigest = Data(SHA256.hash(data: headerData))
    }

    deinit { try? handle.close() }

    /// Walks the frame headers, validating strict index order. Stops at the first damage.
    func scan() throws -> SegmentScan {
        let fileSize = try handle.seekToEnd()
        var offset = UInt64(headerLength)
        var expected: UInt64 = 0
        var chunks: [ChunkLocation] = []
        var frames = 0
        var damage: ContainerError?
        let channels = Int(header.channelCount)

        while offset < fileSize {
            try handle.seek(toOffset: offset)
            guard let frameHeader = try handle.read(upToCount: ChunkCodec.frameHeaderLength),
                  frameHeader.count == ChunkCodec.frameHeaderLength else {
                damage = .truncatedChunk(index: expected); break
            }
            var reader = ByteReader(frameHeader)
            let rawType = try reader.read(UInt8.self)
            let index = try reader.read(UInt64.self)
            let length = Int(try reader.read(UInt32.self))
            guard let type = ChunkType(rawValue: rawType) else { damage = .unknownChunkType(rawType); break }
            guard index == expected else { damage = .unexpectedChunkIndex(expected: expected, found: index); break }
            guard length >= ChunkCodec.tagLength, length <= ChunkCodec.maxSealedLength else {
                damage = .malformedPayload(index: index); break
            }
            let sealedOffset = offset + UInt64(ChunkCodec.frameHeaderLength)
            guard sealedOffset + UInt64(length) <= fileSize else { damage = .truncatedChunk(index: index); break }

            chunks.append(ChunkLocation(type: type, index: index, sealedOffset: sealedOffset, sealedLength: length))
            if type == .audio { frames += AudioPayload.frameCount(sealedLength: length, channelCount: channels) }
            offset = sealedOffset + UInt64(length)
            expected += 1
            if type == .final {
                if offset < fileSize { damage = .malformedPayload(index: index + 1) }
                break
            }
        }
        return SegmentScan(chunks: chunks, damage: damage, audioFrames: frames)
    }

    /// Decrypts and authenticates one chunk.
    func open(_ location: ChunkLocation, key: SymmetricKey) throws -> Data {
        try handle.seek(toOffset: location.sealedOffset)
        guard let sealed = try handle.read(upToCount: location.sealedLength),
              sealed.count == location.sealedLength else {
            throw ContainerError.truncatedChunk(index: location.index)
        }
        return try ChunkCodec.open(sealed: sealed, type: location.type, chunkIndex: location.index,
                                   segmentIndex: header.segmentIndex, headerDigest: headerDigest, key: key)
    }

    func decode<T: Decodable>(_ type: T.Type, at location: ChunkLocation, key: SymmetricKey) throws -> T {
        let plaintext = try open(location, key: key)
        do {
            return try SegmentWriter.decoder.decode(T.self, from: plaintext)
        } catch {
            throw ContainerError.malformedPayload(index: location.index)
        }
    }
}
