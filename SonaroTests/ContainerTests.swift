import CryptoKit
import Foundation
import Testing
@testable import Sonaro

/// Fixture: a temporary recording store and a software library key.
struct Fixture {
    let store: RecordingStore
    let libraryKey = P256.KeyAgreement.PrivateKey()

    init() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sonaro-tests-\(UUID().uuidString)")
        store = try RecordingStore(root: root)
    }

    func header(id: UUID, segment: UInt32 = 0, rate: Double = 48_000, channels: UInt32 = 2,
                key: SymmetricKey) throws -> SegmentHeader {
        SegmentHeader(recordingID: id, segmentIndex: segment, startFrame: 0, sampleRate: rate, channelCount: channels,
                      encoding: .float32LittleEndianInterleaved,
                      wrappedKey: try KeyWrapping.wrap(key, for: libraryKey.publicKey, recordingID: id))
    }

    /// Writes a segment with metadata + `chunks` audio chunks; returns the samples written per chunk.
    @discardableResult
    func writeSegment(id: UUID, segment: UInt32 = 0, key: SymmetricKey, chunks: Int = 4, framesPerChunk: Int = 1024,
                      channels: Int = 2, finalize: Bool = true, complete: Bool = true) throws -> [[Float]] {
        _ = try store.createRecordingDirectory(id)
        let writer = try SegmentWriter(url: store.segmentURL(id, index: segment),
                                       header: header(id: id, segment: segment, channels: UInt32(channels), key: key), key: key)
        if segment == 0 {
            try writer.appendMetadata(RecordingMetadata(createdAt: Date(timeIntervalSince1970: 1_000), name: "Test",
                                                        mode: .maximumQuality, inputName: "Mic", inputPortType: "MicrophoneBuiltIn"))
        }
        var written: [[Float]] = []
        for c in 0..<chunks {
            let samples = Self.testSignal(frames: framesPerChunk, channels: channels, seed: c)
            try samples.withUnsafeBufferPointer { try writer.appendAudio($0) }
            written.append(samples)
        }
        try writer.appendEvent(RecordingEvent(kind: .marker, frame: 10, date: Date()))
        if finalize { try writer.finalize(recordingComplete: complete) } else { writer.abandon() }
        return written
    }

    /// Deterministic signal including values that expose any precision loss: tiny, huge, negative zero, subnormal.
    static func testSignal(frames: Int, channels: Int, seed: Int) -> [Float] {
        var out: [Float] = []
        out.reserveCapacity(frames * channels)
        for f in 0..<frames {
            for ch in 0..<channels {
                let t = Float(f + seed * frames) / 48_000
                var v = sin(2 * .pi * (440 + Float(ch) * 110) * t) * 0.8
                switch (f + ch) % 97 {
                case 0: v = -0.0
                case 1: v = .leastNonzeroMagnitude
                case 2: v = 1.0000001
                case 3: v = -1.5
                default: break
                }
                out.append(v)
            }
        }
        return out
    }
}

@Suite("Encrypted container")
struct ContainerTests {
    @Test func headerRoundTrip() throws {
        let fx = try Fixture()
        let header = try fx.header(id: UUID(), segment: 7, rate: 96_000, channels: 4, key: SymmetricKey(size: .bits256))
        #expect(try SegmentHeader.decode(header.encoded()) == header)
    }

    @Test func keyWrapRoundTripAndWrongRecipientFails() throws {
        let id = UUID()
        let key = SymmetricKey(size: .bits256)
        let owner = P256.KeyAgreement.PrivateKey()
        let wrapped = try KeyWrapping.wrap(key, for: owner.publicKey, recordingID: id)
        let unwrapped = try KeyWrapping.unwrap(wrapped, recordingID: id, using: owner)
        #expect(unwrapped.withUnsafeBytes { Data($0) } == key.withUnsafeBytes { Data($0) })
        #expect(throws: (any Error).self) {
            try KeyWrapping.unwrap(wrapped, recordingID: id, using: P256.KeyAgreement.PrivateKey())
        }
        #expect(throws: (any Error).self) {
            try KeyWrapping.unwrap(wrapped, recordingID: UUID(), using: owner)
        }
    }

    @Test func samplesAreBitExactAfterDecryption() throws {
        let fx = try Fixture()
        let id = UUID()
        let key = SymmetricKey(size: .bits256)
        let written = try fx.writeSegment(id: id, key: key)

        let reader = try SegmentReader(url: fx.store.segmentURL(id, index: 0))
        let scan = try reader.scan()
        #expect(scan.damage == nil)
        #expect(scan.hasFinal)
        #expect(scan.audioFrames == 4 * 1024)

        let audio = scan.chunks.filter { $0.type == .audio }
        #expect(audio.count == written.count)
        for (location, expected) in zip(audio, written) {
            let plaintext = try reader.open(location, key: key)
            let samples = plaintext.dropFirst(AudioPayload.headerLength).withUnsafeBytes { raw in
                (0..<(raw.count / 4)).map { raw.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self) }
            }
            #expect(samples == expected.map(\.bitPattern))
        }
    }

    @Test func tamperedChunkIsRejected() throws {
        let fx = try Fixture()
        let id = UUID()
        let key = SymmetricKey(size: .bits256)
        try fx.writeSegment(id: id, key: key)
        let url = fx.store.segmentURL(id, index: 0)
        let audio = try SegmentReader(url: url).scan().chunks.first { $0.type == .audio }!

        var bytes = try Data(contentsOf: url)
        bytes[Int(audio.sealedOffset) + 100] ^= 0x01
        try bytes.write(to: url)

        let reader = try SegmentReader(url: url)
        #expect(throws: ContainerError.authenticationFailed(index: audio.index)) {
            try reader.open(audio, key: key)
        }
    }

    @Test func reorderedChunksAreDetected() throws {
        let fx = try Fixture()
        let id = UUID()
        let key = SymmetricKey(size: .bits256)
        try fx.writeSegment(id: id, key: key)
        let url = fx.store.segmentURL(id, index: 0)
        let reader = try SegmentReader(url: url)
        let chunks = try reader.scan().chunks
        let a = chunks[1], b = chunks[2] // two audio chunks of equal size
        #expect(a.sealedLength == b.sealedLength)

        let data = try Data(contentsOf: url)
        let frameA = Int(a.sealedOffset) - ChunkCodec.frameHeaderLength
        let frameB = Int(b.sealedOffset) - ChunkCodec.frameHeaderLength
        let length = ChunkCodec.frameHeaderLength + a.sealedLength
        var swapped = data
        swapped.replaceSubrange(frameA..<frameA + length, with: data[frameB..<frameB + length])
        swapped.replaceSubrange(frameB..<frameB + length, with: data[frameA..<frameA + length])
        try swapped.write(to: url)

        let scan = try SegmentReader(url: url).scan()
        #expect(scan.damage == .unexpectedChunkIndex(expected: 1, found: 2))
    }

    @Test func renumberedChunkFailsAuthentication() throws {
        // An attacker who also rewrites the index in the frame header is caught by the AAD/nonce.
        let fx = try Fixture()
        let id = UUID()
        let key = SymmetricKey(size: .bits256)
        try fx.writeSegment(id: id, key: key)
        let url = fx.store.segmentURL(id, index: 0)
        let audio = try SegmentReader(url: url).scan().chunks[1]
        let forged = ChunkLocation(type: .audio, index: 2, sealedOffset: audio.sealedOffset, sealedLength: audio.sealedLength)
        #expect(throws: ContainerError.authenticationFailed(index: 2)) {
            try SegmentReader(url: url).open(forged, key: key)
        }
    }

    @Test func truncatedSegmentIsPartialButValidPrefixPlays() throws {
        let fx = try Fixture()
        let id = UUID()
        let key = SymmetricKey(size: .bits256)
        try fx.writeSegment(id: id, key: key)
        let url = fx.store.segmentURL(id, index: 0)
        let chunks = try SegmentReader(url: url).scan().chunks
        let cut = Int(chunks[3].sealedOffset) + 50 // inside the third audio chunk
        try Data(contentsOf: url).prefix(cut).write(to: url)

        let reader = try SegmentReader(url: url)
        let scan = try reader.scan()
        #expect(!scan.hasFinal)
        #expect(scan.damage == .truncatedChunk(index: 3))
        #expect(scan.chunks.count == 3)
        _ = try reader.open(scan.chunks[2], key: key)
    }

    @Test func chunkFromAnotherRecordingIsRejected() throws {
        let fx = try Fixture()
        let idA = UUID(), idB = UUID()
        let keyA = SymmetricKey(size: .bits256)
        let keyB = SymmetricKey(size: .bits256)
        try fx.writeSegment(id: idA, key: keyA)
        try fx.writeSegment(id: idB, key: keyB)
        let urlA = fx.store.segmentURL(idA, index: 0)
        let urlB = fx.store.segmentURL(idB, index: 0)
        let a = try SegmentReader(url: urlA).scan().chunks[1]
        let b = try SegmentReader(url: urlB).scan().chunks[1]
        #expect(a.sealedLength == b.sealedLength)

        var dataB = try Data(contentsOf: urlB)
        let dataA = try Data(contentsOf: urlA)
        dataB.replaceSubrange(Int(b.sealedOffset)..<Int(b.sealedOffset) + b.sealedLength,
                              with: dataA[Int(a.sealedOffset)..<Int(a.sealedOffset) + a.sealedLength])
        try dataB.write(to: urlB)
        #expect(throws: ContainerError.authenticationFailed(index: b.index)) {
            try SegmentReader(url: urlB).open(b, key: keyB)
        }
    }

    @Test func noncesAreUniqueAcrossSegmentsAndChunks() {
        var seen = Set<Data>()
        for segment in UInt32(0)..<4 {
            for chunk in UInt64(0)..<512 {
                let nonce = ChunkCodec.nonce(segmentIndex: segment, chunkIndex: chunk).withUnsafeBytes { Data($0) }
                #expect(seen.insert(nonce).inserted)
            }
        }
    }
}

@Suite("Library loading")
struct LoaderTests {
    @Test func completeRecordingWithTwoSegments() throws {
        let fx = try Fixture()
        let id = UUID()
        let key = SymmetricKey(size: .bits256)
        try fx.writeSegment(id: id, segment: 0, key: key, chunks: 2, framesPerChunk: 48_000, complete: false)
        try fx.writeSegment(id: id, segment: 1, key: key, chunks: 1, framesPerChunk: 48_000, channels: 1, complete: true)

        let summary = RecordingLoader.load(id, store: fx.store, privateKey: fx.libraryKey)
        #expect(summary.integrity == .complete)
        #expect(summary.metadata.name == "Test")
        #expect(abs(summary.duration - 3.0) < 0.0001)
        #expect(summary.segmentCount == 2)
        #expect(summary.events.count == 2)
        // Flags land on the recording's own timeline: segment 1 starts after segment 0's two seconds.
        let flags = summary.events.filter { $0.event.kind == .marker }.map(\.seconds).sorted()
        #expect(flags.count == 2)
        #expect(abs(flags[0] - 10.0 / 48_000) < 0.0001)
        #expect(abs(flags[1] - (2.0 + 10.0 / 48_000)) < 0.0001)
    }

    @Test func unfinishedRecordingIsReportedAsRecovered() throws {
        let fx = try Fixture()
        let id = UUID()
        let key = SymmetricKey(size: .bits256)
        try fx.writeSegment(id: id, key: key, chunks: 3, framesPerChunk: 4_800, finalize: false)

        let summary = RecordingLoader.load(id, store: fx.store, privateKey: fx.libraryKey)
        #expect(summary.integrity == .recovered)
        #expect(abs(summary.duration - 0.3) < 0.0001)
    }

    @Test func wrongLibraryKeyMakesRecordingUnreadable() throws {
        let fx = try Fixture()
        let id = UUID()
        try fx.writeSegment(id: id, key: SymmetricKey(size: .bits256))
        let summary = RecordingLoader.load(id, store: fx.store, privateKey: P256.KeyAgreement.PrivateKey())
        #expect(summary.integrity == .unreadable)
    }

    @Test func playbackSourceDecodesBitExactBuffers() throws {
        let fx = try Fixture()
        let id = UUID()
        let key = SymmetricKey(size: .bits256)
        let written = try fx.writeSegment(id: id, key: key, chunks: 2, framesPerChunk: 256)
        let source = try PlaybackSource(id: id, store: fx.store, privateKey: fx.libraryKey)
        let buffer = try source.buffer(segment: 0, chunk: 1)
        let channels = buffer.floatChannelData!
        for frame in 0..<256 {
            #expect(channels[0][frame].bitPattern == written[1][frame * 2].bitPattern)
            #expect(channels[1][frame].bitPattern == written[1][frame * 2 + 1].bitPattern)
        }
        #expect(abs(source.duration - 512.0 / 48_000) < 1e-9)
    }
}
