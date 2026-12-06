import Foundation

/// Lossless export of a recording for sharing. Writes the recorded Float32 samples bit for bit into
/// a standard file: same sample rate, same channels, same precision, same duration. No lossy
/// encoding, resampling, channel conversion, normalization, dithering or any other processing.
///
/// This is the only place where Sonaro writes decrypted audio to disk, and only because the person
/// asked to share a recording. The copy goes to an app-private temporary folder (`tmp/Export`,
/// never the App Group or the recordings folder), with complete file protection and excluded from
/// backup, and is deleted after sharing, on cancel or failure, and at every launch. Once shared,
/// the copy is outside Sonaro's protection (see docs/SECURITY.md).
///
/// Format: WAV (IEEE float, 32-bit) while the file fits WAV's 4 GB limit and the rate is a whole
/// number; otherwise CAF (64-bit sizes). Segments recorded with different formats (a route change
/// to another input) become separate files, because joining them would need conversion.
enum AudioExporter {
    enum Container: String {
        case wav
        case caf
    }

    struct Part: Equatable {
        var segments: Range<Int>
        var sampleRate: Double
        var channels: Int
        var frames: Int
        var container: Container
        var dataBytes: Int64 { Int64(frames) * Int64(channels) * 4 }
    }

    enum ExportError: Error, Equatable {
        case notEnoughSpace(needed: Int64)
        case noAudio
    }

    /// Room kept free beyond the export itself.
    static let spaceMargin: Int64 = 50 * 1024 * 1024
    /// Largest data chunk a WAV file can describe (RIFF sizes are 32-bit).
    static let wavDataLimit: Int64 = Int64(UInt32.max) - 1024

    // MARK: - Temporary folder

    static var rootFolder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Export", isDirectory: true)
    }

    /// Deletes every exported copy. Called at launch and after each share.
    static func removeAll(in root: URL = rootFolder) {
        try? FileManager.default.removeItem(at: root)
    }

    static func remove(_ folder: URL) {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - Planning

    static func plan(_ source: PlaybackSource) -> [Part] {
        source.formatRuns.compactMap { run in
            let format = source.segments[run.lowerBound].format
            let frames = run.reduce(0) { $0 + source.frameCount(segment: $1) }
            guard frames > 0 else { return nil }
            let channels = Int(format.channelCount)
            let bytes = Int64(frames) * Int64(channels) * 4
            return Part(segments: run, sampleRate: format.sampleRate, channels: channels, frames: frames,
                        container: container(dataBytes: bytes, sampleRate: format.sampleRate))
        }
    }

    /// WAV when it can describe the file exactly; CAF otherwise.
    static func container(dataBytes: Int64, sampleRate: Double) -> Container {
        let wholeRate = sampleRate == sampleRate.rounded() && sampleRate > 0 && sampleRate < Double(UInt32.max)
        return dataBytes <= wavDataLimit && wholeRate ? .wav : .caf
    }

    static func requiredBytes(_ parts: [Part]) -> Int64 {
        parts.reduce(0) { $0 + $1.dataBytes + 4096 }
    }

    /// File names from the recording's current name: Arabic and English kept, characters that are
    /// not allowed in file names replaced, length limited. Several parts are numbered.
    static func fileNames(for name: String, parts: [Part]) -> [String] {
        let base = sanitizedFileName(name)
        return parts.enumerated().map { i, part in
            let suffix = parts.count > 1 ? " (\(i + 1))" : ""
            return "\(base)\(suffix).\(part.container.rawValue)"
        }
    }

    static func sanitizedFileName(_ name: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        var cleaned = String(name.unicodeScalars.map { forbidden.contains($0) ? "-" : Character($0) })
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        // Keep well under the 255-byte file name limit (Arabic letters take two bytes each).
        while cleaned.utf8.count > 180 { cleaned.removeLast() }
        cleaned = cleaned.trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? String(localized: "Recording") : cleaned
    }

    // MARK: - Writing

    /// Writes every part into a new folder under `root`. Streams one decrypted chunk at a time;
    /// memory use does not grow with the recording's length. On any error or cancel, the folder is
    /// deleted before the error is thrown.
    static func export(_ source: PlaybackSource, name: String, root: URL = rootFolder,
                       availableBytes: Int64? = nil,
                       progress: (Double) -> Void = { _ in },
                       isCancelled: () -> Bool = { false }) throws -> (folder: URL, files: [URL]) {
        let parts = plan(source)
        guard !parts.isEmpty else { throw ExportError.noAudio }
        let needed = requiredBytes(parts) + spaceMargin
        if let available = availableBytes ?? freeSpace(near: root), available < needed {
            throw ExportError.notEnoughSpace(needed: needed)
        }
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.protectionKey: FileProtectionType.complete])
            var excluded = URLResourceValues()
            excluded.isExcludedFromBackup = true
            var rootURL = root
            try? rootURL.setResourceValues(excluded)

            let total = Double(parts.reduce(0) { $0 + $1.frames })
            var done = 0
            var files: [URL] = []
            for (part, fileName) in zip(parts, fileNames(for: name, parts: parts)) {
                let url = folder.appendingPathComponent(fileName)
                guard FileManager.default.createFile(atPath: url.path, contents: nil,
                                                     attributes: [.protectionKey: FileProtectionType.complete]) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                let handle = try FileHandle(forWritingTo: url)
                defer { try? handle.close() }
                try handle.write(contentsOf: header(for: part))
                var written: Int64 = 0
                for s in part.segments {
                    try source.forEachSampleBlock(segment: s, isCancelled: isCancelled) { block in
                        try handle.write(contentsOf: block)
                        written += Int64(block.count)
                        done += block.count / (4 * part.channels)
                        progress(min(1, Double(done) / max(1, total)))
                    }
                }
                guard written == part.dataBytes else { throw ExportError.noAudio }
                try handle.synchronize()
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                var fileURL = url
                try? fileURL.setResourceValues(values)
                files.append(url)
            }
            return (folder, files)
        } catch {
            remove(folder)
            throw error
        }
    }

    static func freeSpace(near url: URL) -> Int64? {
        // The folder may not exist yet; the volume is the same as the app's temporary directory.
        let values = try? FileManager.default.temporaryDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    // MARK: - Headers

    static func header(for part: Part) -> Data {
        switch part.container {
        case .wav: wavHeader(sampleRate: UInt32(part.sampleRate), channels: part.channels, frames: part.frames)
        case .caf: cafHeader(sampleRate: part.sampleRate, channels: part.channels, dataBytes: part.dataBytes)
        }
    }

    /// RIFF/WAVE, IEEE float 32-bit, little-endian. Mono and stereo use format 3 (the most widely
    /// read form); more channels use WAVE_FORMAT_EXTENSIBLE with the float sub-format.
    static func wavHeader(sampleRate: UInt32, channels: Int, frames: Int) -> Data {
        let dataBytes = UInt32(frames * channels * 4)
        let extensible = channels > 2
        var fmt = LittleEndianWriter()
        fmt.u16(extensible ? 0xFFFE : 3)
        fmt.u16(UInt16(channels))
        fmt.u32(sampleRate)
        fmt.u32(sampleRate * UInt32(channels) * 4)
        fmt.u16(UInt16(channels * 4))
        fmt.u16(32)
        if extensible {
            fmt.u16(22)
            fmt.u16(32)          // valid bits per sample
            fmt.u32(0)           // channel mask: discrete channels, in recorded order
            fmt.bytes([0x03, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10, 0x00,
                       0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71]) // KSDATAFORMAT_SUBTYPE_IEEE_FLOAT
        } else {
            fmt.u16(0)
        }
        var out = LittleEndianWriter()
        out.ascii("RIFF")
        out.u32(4 + (8 + UInt32(fmt.data.count)) + (8 + 4) + (8 + dataBytes))
        out.ascii("WAVE")
        out.ascii("fmt ")
        out.u32(UInt32(fmt.data.count))
        out.bytes(fmt.data)
        out.ascii("fact")
        out.u32(4)
        out.u32(UInt32(frames))
        out.ascii("data")
        out.u32(dataBytes)
        return Data(out.data)
    }

    /// Core Audio Format: 'desc' (linear PCM, float, little-endian samples, 32-bit) and 'data'.
    /// CAF header fields are big-endian; the samples themselves are flagged little-endian.
    static func cafHeader(sampleRate: Double, channels: Int, dataBytes: Int64) -> Data {
        var out = BigEndianWriter()
        out.ascii("caff")
        out.u16(1)                       // file version
        out.u16(0)                       // flags
        out.ascii("desc")
        out.u64(32)
        out.u64(sampleRate.bitPattern)
        out.ascii("lpcm")
        out.u32(1 | 2)                   // kCAFLinearPCMFormatFlagIsFloat | IsLittleEndian
        out.u32(UInt32(channels * 4))    // bytes per packet
        out.u32(1)                       // frames per packet
        out.u32(UInt32(channels))
        out.u32(32)
        out.ascii("data")
        out.u64(UInt64(dataBytes + 4))   // includes the edit count
        out.u32(0)                       // edit count
        return Data(out.data)
    }
}

private struct LittleEndianWriter {
    var data: [UInt8] = []
    mutating func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
    mutating func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
    mutating func ascii(_ s: String) { data.append(contentsOf: Array(s.utf8)) }
    mutating func bytes(_ b: [UInt8]) { data.append(contentsOf: b) }
}

private struct BigEndianWriter {
    var data: [UInt8] = []
    mutating func u16(_ v: UInt16) { withUnsafeBytes(of: v.bigEndian) { data.append(contentsOf: $0) } }
    mutating func u32(_ v: UInt32) { withUnsafeBytes(of: v.bigEndian) { data.append(contentsOf: $0) } }
    mutating func u64(_ v: UInt64) { withUnsafeBytes(of: v.bigEndian) { data.append(contentsOf: $0) } }
    mutating func ascii(_ s: String) { data.append(contentsOf: Array(s.utf8)) }
}
