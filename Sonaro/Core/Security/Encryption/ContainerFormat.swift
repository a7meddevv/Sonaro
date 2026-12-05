import CryptoKit
import Foundation

/// Binary layout of an encrypted Sonaro segment file (`.snra`). See docs/SECURITY.md.
enum ContainerError: Error, Equatable {
    case badMagic
    case unsupportedVersion(UInt16)
    case malformedHeader
    case truncatedChunk(index: UInt64)
    case unexpectedChunkIndex(expected: UInt64, found: UInt64)
    case unknownChunkType(UInt8)
    case authenticationFailed(index: UInt64)
    case malformedPayload(index: UInt64)
    case segmentAlreadyFinalized
    case fileCreationFailed
}

enum ChunkType: UInt8, Sendable {
    case metadata = 1
    case audio = 2
    case event = 3
    case final = 0x7F
}

enum SampleEncoding: UInt8, Sendable {
    /// 32-bit IEEE float, little-endian, channels interleaved.
    case float32LittleEndianInterleaved = 1

    var bytesPerSample: Int { 4 }
}

/// The per-recording key, wrapped to the library public key.
struct WrappedKey: Equatable, Sendable {
    var ephemeralPublicKey: Data
    var sealedKey: Data
}

struct SegmentHeader: Equatable, Sendable {
    static let magic = Data("SNRA".utf8)
    static let currentVersion: UInt16 = 1
    /// magic + version + body length
    static let prefixLength = 4 + 2 + 4

    var recordingID: UUID
    var segmentIndex: UInt32
    /// Position of this segment's first frame on the recording timeline.
    var startFrame: UInt64
    var sampleRate: Double
    var channelCount: UInt32
    var encoding: SampleEncoding
    var wrappedKey: WrappedKey

    func encoded() -> Data {
        var body = ByteWriter()
        body.append(uuid: recordingID)
        body.append(segmentIndex)
        body.append(startFrame)
        body.append(sampleRate.bitPattern)
        body.append(channelCount)
        body.append(encoding.rawValue)
        body.appendBlob(wrappedKey.ephemeralPublicKey)
        body.appendBlob(wrappedKey.sealedKey)

        var out = ByteWriter()
        out.append(raw: Self.magic)
        out.append(Self.currentVersion)
        out.append(UInt32(body.data.count))
        out.append(raw: body.data)
        return out.data
    }

    /// Reads the body length from the fixed prefix.
    static func bodyLength(fromPrefix prefix: Data) throws -> Int {
        guard prefix.count >= prefixLength else { throw ContainerError.malformedHeader }
        var reader = ByteReader(prefix)
        let magic = try reader.readRaw(4)
        guard magic == Self.magic else { throw ContainerError.badMagic }
        let version = try reader.read(UInt16.self)
        guard version == currentVersion else { throw ContainerError.unsupportedVersion(version) }
        let length = Int(try reader.read(UInt32.self))
        guard length > 0, length < 64 * 1024 else { throw ContainerError.malformedHeader }
        return length
    }

    static func decode(_ data: Data) throws -> SegmentHeader {
        let bodyLength = try bodyLength(fromPrefix: data.prefix(prefixLength))
        guard data.count >= prefixLength + bodyLength else { throw ContainerError.malformedHeader }
        var reader = ByteReader(data.subdata(in: data.startIndex + prefixLength ..< data.startIndex + prefixLength + bodyLength))
        let id = try reader.readUUID()
        let segmentIndex = try reader.read(UInt32.self)
        let startFrame = try reader.read(UInt64.self)
        let sampleRate = Double(bitPattern: try reader.read(UInt64.self))
        let channels = try reader.read(UInt32.self)
        guard let encoding = SampleEncoding(rawValue: try reader.read(UInt8.self)) else {
            throw ContainerError.malformedHeader
        }
        let eph = try reader.readBlob()
        let sealed = try reader.readBlob()
        guard sampleRate.isFinite, sampleRate > 0, channels > 0, channels <= 64 else {
            throw ContainerError.malformedHeader
        }
        return SegmentHeader(recordingID: id, segmentIndex: segmentIndex, startFrame: startFrame,
                             sampleRate: sampleRate, channelCount: channels, encoding: encoding,
                             wrappedKey: WrappedKey(ephemeralPublicKey: eph, sealedKey: sealed))
    }
}

/// Sealing/opening of individual chunks.
enum ChunkCodec {
    /// type u8 + index u64 + sealed length u32
    static let frameHeaderLength = 1 + 8 + 4
    static let tagLength = 16
    /// Upper bound protects readers from absurd lengths in damaged files.
    static let maxSealedLength = 64 * 1024 * 1024

    static func nonce(segmentIndex: UInt32, chunkIndex: UInt64) -> AES.GCM.Nonce {
        var bytes = [UInt8](repeating: 0, count: 12)
        for i in 0..<4 { bytes[i] = UInt8(truncatingIfNeeded: segmentIndex >> (8 * (3 - i))) }
        for i in 0..<8 { bytes[4 + i] = UInt8(truncatingIfNeeded: chunkIndex >> (8 * (7 - i))) }
        // A 12-byte value is always a valid GCM nonce.
        return try! AES.GCM.Nonce(data: bytes)
    }

    static func additionalData(headerDigest: Data, segmentIndex: UInt32, type: ChunkType, chunkIndex: UInt64) -> Data {
        var writer = ByteWriter()
        writer.append(raw: headerDigest)
        writer.append(type.rawValue)
        writer.append(chunkIndex)
        writer.append(segmentIndex)
        return writer.data
    }

    /// Returns the complete on-disk frame: header followed by ciphertext and tag.
    static func seal(_ plaintext: Data, type: ChunkType, chunkIndex: UInt64, segmentIndex: UInt32,
                     headerDigest: Data, key: SymmetricKey) throws -> Data {
        let box = try AES.GCM.seal(plaintext, using: key,
                                   nonce: nonce(segmentIndex: segmentIndex, chunkIndex: chunkIndex),
                                   authenticating: additionalData(headerDigest: headerDigest, segmentIndex: segmentIndex,
                                                                  type: type, chunkIndex: chunkIndex))
        var frame = ByteWriter()
        frame.append(type.rawValue)
        frame.append(chunkIndex)
        frame.append(UInt32(box.ciphertext.count + tagLength))
        frame.append(raw: box.ciphertext)
        frame.append(raw: box.tag)
        return frame.data
    }

    static func open(sealed: Data, type: ChunkType, chunkIndex: UInt64, segmentIndex: UInt32,
                     headerDigest: Data, key: SymmetricKey) throws -> Data {
        guard sealed.count >= tagLength else { throw ContainerError.truncatedChunk(index: chunkIndex) }
        do {
            let ciphertext = sealed.prefix(sealed.count - tagLength)
            let tag = sealed.suffix(tagLength)
            let box = try AES.GCM.SealedBox(nonce: nonce(segmentIndex: segmentIndex, chunkIndex: chunkIndex),
                                            ciphertext: ciphertext, tag: tag)
            return try AES.GCM.open(box, using: key,
                                    authenticating: additionalData(headerDigest: headerDigest, segmentIndex: segmentIndex,
                                                                   type: type, chunkIndex: chunkIndex))
        } catch {
            throw ContainerError.authenticationFailed(index: chunkIndex)
        }
    }
}

/// Audio chunk plaintext: firstFrame u64 | frameCount u32 | interleaved float32 LE samples.
enum AudioPayload {
    static let headerLength = 8 + 4

    static func encode(firstFrame: UInt64, samples: UnsafeBufferPointer<Float>, channelCount: Int) -> Data {
        let frames = samples.count / channelCount
        var data = Data(capacity: headerLength + samples.count * 4)
        var writer = ByteWriter(reserving: 0)
        writer.append(firstFrame)
        writer.append(UInt32(frames))
        data.append(writer.data)
        // iOS devices are little-endian; floats are stored as-is (bit-exact).
        let used = UnsafeBufferPointer(rebasing: samples[0 ..< frames * channelCount])
        data.append(contentsOf: UnsafeRawBufferPointer(used))
        return data
    }

    static func decodeHeader(_ plaintext: Data, chunkIndex: UInt64) throws -> (firstFrame: UInt64, frameCount: Int) {
        var reader = ByteReader(plaintext.prefix(headerLength))
        do {
            let first = try reader.read(UInt64.self)
            let count = Int(try reader.read(UInt32.self))
            return (first, count)
        } catch {
            throw ContainerError.malformedPayload(index: chunkIndex)
        }
    }

    /// Frames in an audio chunk can be derived from its sealed length without decrypting.
    static func frameCount(sealedLength: Int, channelCount: Int) -> Int {
        max(0, (sealedLength - ChunkCodec.tagLength - headerLength) / (4 * channelCount))
    }
}

// MARK: - Byte helpers

struct ByteWriter {
    private(set) var data: Data

    init(reserving capacity: Int = 64) { data = Data(capacity: capacity) }

    mutating func append<T: FixedWidthInteger>(_ value: T) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    mutating func append(raw: Data) { data.append(raw) }

    mutating func append(uuid: UUID) {
        withUnsafeBytes(of: uuid.uuid) { data.append(contentsOf: $0) }
    }

    mutating func appendBlob(_ blob: Data) {
        append(UInt16(blob.count))
        data.append(blob)
    }
}

struct ByteReader {
    private let bytes: [UInt8]
    private(set) var offset = 0

    init(_ data: Data) { bytes = [UInt8](data) }

    mutating func read<T: FixedWidthInteger>(_: T.Type) throws -> T {
        let size = MemoryLayout<T>.size
        guard offset + size <= bytes.count else { throw ContainerError.malformedHeader }
        var value: T = 0
        for i in 0..<size { value |= T(bytes[offset + i]) << (8 * i) }
        offset += size
        return value
    }

    mutating func readRaw(_ count: Int) throws -> Data {
        guard count >= 0, offset + count <= bytes.count else { throw ContainerError.malformedHeader }
        defer { offset += count }
        return Data(bytes[offset ..< offset + count])
    }

    mutating func readBlob() throws -> Data {
        let length = Int(try read(UInt16.self))
        return try readRaw(length)
    }

    mutating func readUUID() throws -> UUID {
        let raw = try readRaw(16)
        let b = [UInt8](raw)
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                           b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}

extension UUID {
    var bytes: Data { withUnsafeBytes(of: uuid) { Data($0) } }
}
