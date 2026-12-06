import AVFAudio
import CryptoKit
import Foundation
import Testing
@testable import Sonaro

/// Lossless export: every file is read back with AVAudioFile, so headers are proven valid, and the
/// samples are compared bit for bit with what was recorded.
@Suite("Lossless export")
struct ExportTests {
    private func root() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("export-tests-\(UUID().uuidString)")
    }

    /// Reads a file back as interleaved floats.
    private func readBack(_ url: URL) throws -> (format: AVAudioFormat, samples: [Float]) {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: true)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        let count = Int(buffer.frameLength) * Int(file.processingFormat.channelCount)
        let samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: count))
        return (file.fileFormat, samples)
    }

    private func bits(_ values: [Float]) -> [UInt32] { values.map(\.bitPattern) }

    @Test func stereoWavIsBitExact() throws {
        let fx = try Fixture()
        let id = UUID(), key = SymmetricKey(size: .bits256)
        let written = try fx.writeSegment(id: id, key: key, chunks: 5, framesPerChunk: 1000, channels: 2)
        let source = try PlaybackSource(id: id, store: fx.store, privateKey: fx.libraryKey)
        let dir = root()
        defer { AudioExporter.removeAll(in: dir) }
        let result = try AudioExporter.export(source, name: "Weekly planning", root: dir, availableBytes: .max)
        #expect(result.files.map(\.lastPathComponent) == ["Weekly planning.wav"])
        let (format, samples) = try readBack(result.files[0])
        #expect(format.sampleRate == 48_000)
        #expect(format.channelCount == 2)
        #expect(format.streamDescription.pointee.mBitsPerChannel == 32)
        #expect(format.streamDescription.pointee.mFormatFlags & kAudioFormatFlagIsFloat != 0)
        // Bit-exact, including -0, subnormal and values beyond full scale (nothing clipped or normalized).
        #expect(bits(samples) == bits(written.flatMap { $0 }))
    }

    @Test func monoWavKeepsDurationAndValues() throws {
        let fx = try Fixture()
        let id = UUID(), key = SymmetricKey(size: .bits256)
        let written = try fx.writeSegment(id: id, key: key, chunks: 3, framesPerChunk: 4800, channels: 1)
        let source = try PlaybackSource(id: id, store: fx.store, privateKey: fx.libraryKey)
        let dir = root()
        defer { AudioExporter.removeAll(in: dir) }
        let file = try AudioExporter.export(source, name: "Mono", root: dir, availableBytes: .max).files[0]
        let reader = try AVAudioFile(forReading: file)
        #expect(reader.length == 14_400)
        #expect(reader.fileFormat.channelCount == 1)
        #expect(bits(try readBack(file).samples) == bits(written.flatMap { $0 }))
    }

    @Test func multichannelWavUsesExtensibleFloat() throws {
        let fx = try Fixture()
        let id = UUID(), key = SymmetricKey(size: .bits256)
        let written = try fx.writeSegment(id: id, key: key, chunks: 2, framesPerChunk: 512, channels: 4)
        let source = try PlaybackSource(id: id, store: fx.store, privateKey: fx.libraryKey)
        let dir = root()
        defer { AudioExporter.removeAll(in: dir) }
        let file = try AudioExporter.export(source, name: "Four", root: dir, availableBytes: .max).files[0]
        let (format, samples) = try readBack(file)
        #expect(format.channelCount == 4)
        #expect(bits(samples) == bits(written.flatMap { $0 }))
    }

    @Test func cafHeaderReadsBack() throws {
        // CAF is used past WAV's 4 GB limit; written here directly to check the header.
        let fx = try Fixture()
        let id = UUID(), key = SymmetricKey(size: .bits256)
        let written = try fx.writeSegment(id: id, key: key, chunks: 2, framesPerChunk: 700, channels: 2)
        let source = try PlaybackSource(id: id, store: fx.store, privateKey: fx.libraryKey)
        var part = AudioExporter.plan(source)[0]
        part.container = .caf
        let dir = root()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { AudioExporter.removeAll(in: dir) }
        var data = AudioExporter.header(for: part)
        try source.forEachSampleBlock(segment: 0) { data.append(contentsOf: $0) }
        let url = dir.appendingPathComponent("x.caf")
        try data.write(to: url)
        let (format, samples) = try readBack(url)
        #expect(format.sampleRate == 48_000 && format.channelCount == 2)
        #expect(bits(samples) == bits(written.flatMap { $0 }))
    }

    @Test func largeRecordingsChooseCaf() throws {
        let fx = try Fixture()
        let id = UUID(), key = SymmetricKey(size: .bits256)
        try fx.writeSegment(id: id, key: key, chunks: 1, channels: 2)
        let source = try PlaybackSource(id: id, store: fx.store, privateKey: fx.libraryKey)
        #expect(AudioExporter.plan(source)[0].container == .wav)
        let fiveGB: Int64 = 5 * 1024 * 1024 * 1024
        #expect(AudioExporter.container(dataBytes: fiveGB, sampleRate: 48_000) == .caf)
        #expect(AudioExporter.container(dataBytes: 1_000, sampleRate: 44_100) == .wav)
        #expect(AudioExporter.container(dataBytes: 1_000, sampleRate: 22_050.5) == .caf)
    }

    @Test func differentFormatsBecomeSeparateFiles() throws {
        let fx = try Fixture()
        let id = UUID(), key = SymmetricKey(size: .bits256)
        let first = try fx.writeSegment(id: id, segment: 0, key: key, chunks: 2, framesPerChunk: 600, channels: 2)
        let second = try fx.writeSegment(id: id, segment: 1, key: key, chunks: 3, framesPerChunk: 600, channels: 1)
        let source = try PlaybackSource(id: id, store: fx.store, privateKey: fx.libraryKey)
        let dir = root()
        defer { AudioExporter.removeAll(in: dir) }
        let files = try AudioExporter.export(source, name: "Route change", root: dir, availableBytes: .max).files
        #expect(files.map(\.lastPathComponent) == ["Route change (1).wav", "Route change (2).wav"])
        #expect(bits(try readBack(files[0]).samples) == bits(first.flatMap { $0 }))
        #expect(try readBack(files[1]).format.channelCount == 1)
        #expect(bits(try readBack(files[1]).samples) == bits(second.flatMap { $0 }))
    }

    @Test func sameFormatSegmentsJoin() throws {
        let fx = try Fixture()
        let id = UUID(), key = SymmetricKey(size: .bits256)
        let a = try fx.writeSegment(id: id, segment: 0, key: key, chunks: 2, framesPerChunk: 300, channels: 2)
        let b = try fx.writeSegment(id: id, segment: 1, key: key, chunks: 2, framesPerChunk: 300, channels: 2)
        let source = try PlaybackSource(id: id, store: fx.store, privateKey: fx.libraryKey)
        let dir = root()
        defer { AudioExporter.removeAll(in: dir) }
        let files = try AudioExporter.export(source, name: "Joined", root: dir, availableBytes: .max).files
        #expect(files.count == 1)
        #expect(bits(try readBack(files[0]).samples) == bits((a + b).flatMap { $0 }))
    }

    @Test func originalIsUnchanged() throws {
        let fx = try Fixture()
        let id = UUID(), key = SymmetricKey(size: .bits256)
        try fx.writeSegment(id: id, key: key)
        let before = try fx.store.segmentURLs(id).map { try Data(contentsOf: $0) }
        let source = try PlaybackSource(id: id, store: fx.store, privateKey: fx.libraryKey)
        let dir = root()
        defer { AudioExporter.removeAll(in: dir) }
        _ = try AudioExporter.export(source, name: "Original", root: dir, availableBytes: .max)
        #expect(try fx.store.segmentURLs(id).map { try Data(contentsOf: $0) } == before)
        #expect(!FileManager.default.fileExists(atPath: fx.store.recordingDirectory(id).appendingPathComponent("Original.wav").path))
    }

    @Test func notEnoughSpaceWritesNothing() throws {
        let fx = try Fixture()
        let id = UUID(), key = SymmetricKey(size: .bits256)
        try fx.writeSegment(id: id, key: key)
        let source = try PlaybackSource(id: id, store: fx.store, privateKey: fx.libraryKey)
        let dir = root()
        defer { AudioExporter.removeAll(in: dir) }
        #expect(throws: AudioExporter.ExportError.self) {
            _ = try AudioExporter.export(source, name: "Big", root: dir, availableBytes: 1_000)
        }
        #expect((try? FileManager.default.contentsOfDirectory(atPath: dir.path))?.isEmpty ?? true)
    }

    @Test func cancelDeletesThePartialCopy() throws {
        let fx = try Fixture()
        let id = UUID(), key = SymmetricKey(size: .bits256)
        try fx.writeSegment(id: id, key: key, chunks: 6)
        let source = try PlaybackSource(id: id, store: fx.store, privateKey: fx.libraryKey)
        let dir = root()
        defer { AudioExporter.removeAll(in: dir) }
        var calls = 0
        #expect(throws: CancellationError.self) {
            _ = try AudioExporter.export(source, name: "Stop", root: dir, availableBytes: .max,
                                         isCancelled: { calls += 1; return calls > 2 })
        }
        #expect((try? FileManager.default.contentsOfDirectory(atPath: dir.path))?.isEmpty ?? true)
    }

    @Test func progressReachesTheEnd() throws {
        let fx = try Fixture()
        let id = UUID(), key = SymmetricKey(size: .bits256)
        try fx.writeSegment(id: id, key: key, chunks: 4)
        let source = try PlaybackSource(id: id, store: fx.store, privateKey: fx.libraryKey)
        let dir = root()
        defer { AudioExporter.removeAll(in: dir) }
        var values: [Double] = []
        _ = try AudioExporter.export(source, name: "P", root: dir, availableBytes: .max, progress: { values.append($0) })
        #expect(values == values.sorted())
        #expect(values.last == 1)
    }

    @Test func removeAllCleansUp() throws {
        let dir = root()
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("a"), withIntermediateDirectories: true)
        try Data([1]).write(to: dir.appendingPathComponent("a/x.wav"))
        AudioExporter.removeAll(in: dir)
        #expect(!FileManager.default.fileExists(atPath: dir.path))
    }

    @Test func exportFolderIsPrivateTemporary() {
        let root = AudioExporter.rootFolder.standardizedFileURL.path
        #expect(root.hasPrefix(FileManager.default.temporaryDirectory.standardizedFileURL.path))
        #expect(!root.contains(SharedRecorderState.appGroup))
        #expect(!root.contains("Application Support"))
    }

    @Test func fileNamesFollowTheRecordingName() {
        #expect(AudioExporter.sanitizedFileName("Weekly planning") == "Weekly planning")
        #expect(AudioExporter.sanitizedFileName("مقابلة سارة") == "مقابلة سارة")
        #expect(AudioExporter.sanitizedFileName("a/b:c?d*e\"f<g>h|i\\j") == "a-b-c-d-e-f-g-h-i-j")
        #expect(AudioExporter.sanitizedFileName("  ..hidden. ") == "hidden")
        #expect(AudioExporter.sanitizedFileName("line\nbreak") == "line-break")
        #expect(!AudioExporter.sanitizedFileName("   ").isEmpty)
        let long = AudioExporter.sanitizedFileName(String(repeating: "تسجيل ", count: 100))
        #expect(long.utf8.count <= 180)
    }

    @Test func wavHeaderFields() {
        let header = AudioExporter.wavHeader(sampleRate: 48_000, channels: 2, frames: 10)
        #expect(header.count == 58)
        #expect(String(decoding: header.prefix(4), as: UTF8.self) == "RIFF")
        func u32(_ at: Int) -> UInt32 { header.subdata(in: at..<at + 4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) } }
        func u16(_ at: Int) -> UInt16 { header.subdata(in: at..<at + 2).withUnsafeBytes { $0.loadUnaligned(as: UInt16.self) } }
        #expect(u32(4) == 50 + 80)        // RIFF size = file size - 8
        #expect(u16(20) == 3)             // IEEE float
        #expect(u32(24) == 48_000)
        #expect(u16(34) == 32)
        #expect(u32(54) == 80)            // data bytes
    }
}
