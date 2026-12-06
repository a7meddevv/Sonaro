import CryptoKit
import Foundation
import SwiftUI

/// UI-test support, compiled into Debug builds only. With the launch argument `-SonaroUITestSeed`
/// the Simulator library is replaced by a few synthetic recordings (generated tones, written through
/// the normal encrypted `SegmentWriter`), so CI can open, play and screenshot every screen.
/// Release builds (TestFlight, App Store) contain none of this: `isActive` is always false there.
enum DebugSeed {
    #if DEBUG
    static let isActive = ProcessInfo.processInfo.arguments.contains("-SonaroUITestSeed")
    /// Seeds the library with Face ID on and shows the lock screen instead of unlocking at launch.
    static let startsLocked = ProcessInfo.processInfo.arguments.contains("-SonaroUITestLocked")
    #else
    static let isActive = false
    static let startsLocked = false
    #endif

    /// `-SonaroUITestDark` / `-SonaroUITestLight` force the appearance for screenshots.
    static var forcedColorScheme: ColorScheme? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-SonaroUITestDark") { return .dark }
        if args.contains("-SonaroUITestLight") { return .light }
        #endif
        return nil
    }

    /// The Simulator in CI has no passcode or biometrics to satisfy the lock policy. Only a Debug
    /// Simulator build launched by the UI tests skips authentication; device and Release builds never do.
    static var skipsAuthentication: Bool {
        #if DEBUG && targetEnvironment(simulator)
        isActive
        #else
        false
        #endif
    }

    static func prepare(store: RecordingStore, keyStore: LibraryKeyStore, indexStore: LibraryIndexStore,
                        keyringStore: LibraryKeyringStore) {
        #if DEBUG
        guard isActive else { return }
        // Each UI-test launch starts like a first launch for the one-time share notice.
        UserDefaults.standard.removeObject(forKey: "share.unprotectedNoticeShown")
        do {
            try? FileManager.default.removeItem(at: keyringStore.url)
            for slot in LibraryKeySlot.allCases { keyStore.delete(slot) }
            if startsLocked {
                _ = try keyStore.create(.protected)
                try keyStore.activate(.protected)
            }
            try seed(store: store, keyStore: keyStore, indexStore: indexStore)
        } catch {
            // Never crash: the UI tests then fail on the missing recordings and say why.
            print("UI-test seed failed: \(error)")
        }
        #endif
    }

    #if DEBUG
    private struct Sample {
        var name: String
        var seconds: Double
        var channels: Int
        var daysAgo: Double
        var favorite = false
        var folder: Int?
        /// Tags as written before 1.0 (8): kept in the index, never shown.
        var tags: [String] = []
        var deleted = false
        /// Flags (marker events), shown as marks under the player's waveform.
        var markers: [Double] = []
    }

    private static func seed(store: RecordingStore, keyStore: LibraryKeyStore, indexStore: LibraryIndexStore) throws {
        for id in store.recordingIDs() { try? store.delete(id) }
        try? FileManager.default.removeItem(at: indexStore.url)

        let publicKey = try keyStore.publicKey()
        let folders = [RecordingFolder(name: "Interviews"), RecordingFolder(name: "Music")]
        let baseSamples = [
            Sample(name: "Weekly planning", seconds: 74, channels: 1, daysAgo: 0.1, favorite: true,
                   tags: ["work"], markers: [12, 40]),
            Sample(name: "Interview with Sara", seconds: 48, channels: 1, daysAgo: 1.2, folder: 0, tags: ["podcast"]),
            Sample(name: "Guitar idea", seconds: 32, channels: 2, daysAgo: 3, favorite: true, folder: 1,
                   tags: ["demo"], markers: [8]),
            Sample(name: "Lecture — Acoustics", seconds: 96, channels: 1, daysAgo: 6),
            Sample(name: "Old voice memo", seconds: 15, channels: 1, daysAgo: 9, deleted: true),
        ]

        var samples = baseSamples
        // `-SonaroUITestManyRecordings`: a long list, for scrolling with an open player.
        if ProcessInfo.processInfo.arguments.contains("-SonaroUITestManyRecordings") {
            for n in 1...60 {
                samples.append(Sample(name: "Take \(n)", seconds: 3, channels: 1, daysAgo: 10 + Double(n) * 0.1))
            }
        }

        var index = LibraryIndex()
        index.folders = folders
        for sample in samples {
            let id = UUID()
            try write(sample, id: id, store: store, publicKey: publicKey)
            var info = RecordingUserInfo()
            info.isFavorite = sample.favorite
            info.folderID = sample.folder.map { folders[$0].id }
            info.tags = sample.tags
            info.deletedAt = sample.deleted ? Date().addingTimeInterval(-2 * 86_400) : nil
            index.entries[id] = info
        }
        try indexStore.save(index, publicKey: publicKey)
    }

    private static func write(_ sample: Sample, id: UUID, store: RecordingStore,
                              publicKey: P256.KeyAgreement.PublicKey) throws {
        let rate = 48_000.0
        let key = SymmetricKey(size: .bits256)
        _ = try store.createRecordingDirectory(id)
        let header = SegmentHeader(recordingID: id, segmentIndex: 0, startFrame: 0, sampleRate: rate,
                                   channelCount: UInt32(sample.channels), encoding: .float32LittleEndianInterleaved,
                                   wrappedKey: try KeyWrapping.wrap(key, for: publicKey, recordingID: id))
        let writer = try SegmentWriter(url: store.segmentURL(id, index: 0), header: header, key: key)
        try writer.appendMetadata(RecordingMetadata(createdAt: Date().addingTimeInterval(-sample.daysAgo * 86_400),
                                                    name: sample.name, mode: .maximumQuality,
                                                    inputName: "iPhone Microphone", inputPortType: "MicrophoneBuiltIn"))
        let totalFrames = Int(sample.seconds * rate)
        let chunkFrames = 4_800
        var buffer = [Float](repeating: 0, count: chunkFrames * sample.channels)
        var frame = 0
        while frame < totalFrames {
            let frames = min(chunkFrames, totalFrames - frame)
            for f in 0..<frames {
                let t = Double(frame + f) / rate
                // Speech-like: a tone with syllable and phrase envelopes, so the waveform has shape.
                let syllable = max(0, sin(2 * .pi * 3.1 * t))
                let phrase = 0.35 + 0.65 * max(0, sin(2 * .pi * 0.23 * t + 0.6))
                let value = Float(sin(2 * .pi * 220 * t) * syllable * phrase * 0.6)
                for c in 0..<sample.channels {
                    buffer[f * sample.channels + c] = c == 0 ? value : value * 0.8
                }
            }
            try buffer.withUnsafeBufferPointer { all in
                try writer.appendAudio(UnsafeBufferPointer(rebasing: all[0..<(frames * sample.channels)]))
            }
            frame += frames
        }
        for marker in sample.markers {
            try writer.appendEvent(RecordingEvent(kind: .marker, frame: UInt64(marker * rate), date: Date()))
        }
        try writer.finalize(recordingComplete: true)
    }
    #endif
}
