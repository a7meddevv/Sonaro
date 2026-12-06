import AVFAudio
import CryptoKit
import Foundation
import LocalAuthentication
import Testing
@testable import Sonaro

/// The one-time moves to the `open` library key: from the Face ID key of builds before 1.0 (9)
/// (Face ID is removed) and from the original always-protected key.
/// Runs against the real keychain of the Simulator test host (software keys there; the Secure
/// Enclave and the Face ID prompt itself need a device). Each test uses its own keychain service.
@MainActor
@Suite("Library key modes", .serialized)
struct KeyModeTests {
    struct Library {
        let store: RecordingStore
        let indexStore: LibraryIndexStore
        let keyringStore: LibraryKeyringStore
        let keyStore: LibraryKeyStore

        init() throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("sonaro-keys-\(UUID().uuidString)")
            store = try RecordingStore(root: root.appendingPathComponent("Recordings"))
            indexStore = try LibraryIndexStore(directory: root.appendingPathComponent("Library"))
            keyringStore = try LibraryKeyringStore(directory: root.appendingPathComponent("Library"))
            keyStore = LibraryKeyStore(service: "com.sonaro.tests.\(UUID().uuidString)", secureEnclave: false)
        }

        @MainActor
        func open() -> RecordingLibrary {
            RecordingLibrary(store: store, keyStore: keyStore, indexStore: indexStore, keyringStore: keyringStore)
        }

        /// Writes a short recording wrapped to `publicKey`; returns its samples.
        @discardableResult
        func record(_ id: UUID, name: String, to publicKey: P256.KeyAgreement.PublicKey) throws -> [Float] {
            let key = SymmetricKey(size: .bits256)
            _ = try store.createRecordingDirectory(id)
            let header = SegmentHeader(recordingID: id, segmentIndex: 0, startFrame: 0, sampleRate: 48_000, channelCount: 1,
                                       encoding: .float32LittleEndianInterleaved,
                                       wrappedKey: try KeyWrapping.wrap(key, for: publicKey, recordingID: id))
            let writer = try SegmentWriter(url: store.segmentURL(id, index: 0), header: header, key: key)
            try writer.appendMetadata(RecordingMetadata(createdAt: Date(), name: name, mode: .maximumQuality,
                                                        inputName: "Mic", inputPortType: "MicrophoneBuiltIn"))
            let samples = Fixture.testSignal(frames: 2048, channels: 1, seed: name.count)
            try samples.withUnsafeBufferPointer { try writer.appendAudio($0) }
            try writer.finalize(recordingComplete: true)
            return samples
        }

        func cleanUp() { keyStore.removeAllForTesting() }
    }

    private func readable(_ library: RecordingLibrary) -> [String] {
        library.recordings.filter { $0.integrity == .complete }.map(\.metadata.name).sorted()
    }

    @Test func newLibraryStartsWithFaceIDOff() throws {
        let lib = try Library()
        defer { lib.cleanUp() }
        #expect(lib.keyStore.activeSlot() == nil)
        _ = try lib.keyStore.publicKey()
        #expect(lib.keyStore.activeSlot() == .open)
        #expect(!lib.keyStore.activeRequiresUserPresence)
    }

    @Test func legacyKeyMigratesToFaceIDOffWithoutLosingAnything() async throws {
        let lib = try Library()
        defer { lib.cleanUp() }
        let legacy = try lib.keyStore.createLegacyForTesting(userPresence: true)
        #expect(lib.keyStore.activeSlot() == .legacy)
        #expect(lib.keyStore.activeRequiresUserPresence)
        let a = UUID(), b = UUID()
        let samplesA = try lib.record(a, name: "Old A", to: legacy)
        try lib.record(b, name: "Old B", to: legacy)
        var index = LibraryIndex()
        let folder = RecordingFolder(name: "Kept")
        index.folders = [folder]
        var info = RecordingUserInfo()
        info.title = "Renamed A"
        info.isFavorite = true
        info.folderID = folder.id
        index.entries[a] = info
        try lib.indexStore.save(index, publicKey: legacy)

        // First launch of the new build: one authentication, then the migration.
        let library = lib.open()
        await library.reload(context: LAContext(), contextIsAuthenticated: true, excluding: nil)
        #expect(readable(library) == ["Old A", "Old B"])
        try await library.switchKey(to: .open, context: LAContext())
        #expect(lib.keyStore.activeSlot() == .open)
        #expect(!lib.keyStore.exists(.legacy))
        #expect(!lib.keyStore.activeRequiresUserPresence)

        // Next launch: no authentication at all, everything still there.
        let reopened = lib.open()
        await reopened.reload(context: LAContext(), contextIsAuthenticated: false, excluding: nil)
        #expect(!reopened.loadFailed)
        #expect(readable(reopened) == ["Old A", "Old B"])
        #expect(reopened.recording(a)?.title == "Renamed A")
        #expect(reopened.recording(a)?.info.isFavorite == true)
        #expect(reopened.folders.map(\.name) == ["Kept"])
        // Old recordings still play bit-exact.
        let source = try await reopened.playbackSource(for: a, context: LAContext())
        #expect(try decodeMono(source) == samplesA)
    }

    private func decodeMono(_ source: PlaybackSource) throws -> [Float] {
        var out: [Float] = []
        for (s, segment) in source.segments.enumerated() {
            for c in segment.audio.indices {
                let buffer = try source.buffer(segment: s, chunk: c)
                let data = try #require(buffer.floatChannelData)
                out.append(contentsOf: UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)))
            }
        }
        return out
    }

    /// A library set up with Face ID on in an earlier build (built here with `switchKey(to: .protected)`,
    /// the path those builds used) moves to the open key with every recording and its name.
    @Test func faceIDKeyOfEarlierBuildsMovesToOpenKeyWithoutLosingAnything() async throws {
        let lib = try Library()
        defer { lib.cleanUp() }
        let open = try lib.keyStore.publicKey()
        let first = UUID(), second = UUID()
        try lib.record(first, name: "Made with Face ID off", to: open)

        let library = lib.open()
        await library.reload(context: LAContext(), contextIsAuthenticated: false, excluding: nil)
        library.rename(first, to: "Interview")

        // On: the open key is deleted; recordings made with it are reachable only through the keyring,
        // which only the protected key opens.
        try await library.switchKey(to: .protected, context: LAContext())
        #expect(lib.keyStore.activeSlot() == .protected)
        #expect(!lib.keyStore.exists(.open))
        #expect(lib.keyStore.activeRequiresUserPresence)
        try lib.record(second, name: "Made with Face ID on", to: try lib.keyStore.publicKey())

        // Only the Face ID key is left. (That using it needs Face ID is enforced by the Secure
        // Enclave on a device; the Simulator's software key cannot show it.)
        #expect(lib.keyStore.existingSlots() == [.protected])
        #expect(lib.keyStore.availablePrivateKeys(context: LAContext(), contextIsAuthenticated: false).map { $0.0 } == [.protected])

        let unlocked = lib.open()
        await unlocked.reload(context: LAContext(), contextIsAuthenticated: true, excluding: nil)
        #expect(readable(unlocked) == ["Made with Face ID off", "Made with Face ID on"])
        #expect(unlocked.recording(first)?.title == "Interview")

        // The 1.0 (9) move (after one authentication): both recordings, no authentication afterwards.
        try await unlocked.switchKey(to: .open, context: LAContext())
        #expect(!lib.keyStore.exists(.protected))
        let reopened = lib.open()
        await reopened.reload(context: LAContext(), contextIsAuthenticated: false, excluding: nil)
        #expect(readable(reopened) == ["Made with Face ID off", "Made with Face ID on"])
        #expect(reopened.recording(first)?.title == "Interview")
    }

    @Test func interruptedSwitchIsRecoveredOnNextUnlock() async throws {
        let lib = try Library()
        defer { lib.cleanUp() }
        let legacy = try lib.keyStore.createLegacyForTesting(userPresence: true)
        let id = UUID()
        try lib.record(id, name: "Before", to: legacy)
        // Simulate a crash after the new key was created and before it became active.
        _ = try lib.keyStore.create(.open)
        #expect(lib.keyStore.activeSlot() == .legacy)

        let library = lib.open()
        await library.reload(context: LAContext(), contextIsAuthenticated: true, excluding: nil)
        #expect(readable(library) == ["Before"])
        try await library.switchKey(to: .open, context: LAContext())
        #expect(lib.keyStore.existingSlots() == [.open])
        let reopened = lib.open()
        await reopened.reload(context: LAContext(), contextIsAuthenticated: false, excluding: nil)
        #expect(readable(reopened) == ["Before"])
    }

    @Test func keyringIsSealedAndBoundToTheLibraryKey() throws {
        let owner = P256.KeyAgreement.PrivateKey()
        var keyring = LibraryKeyring()
        let id = UUID()
        let key = SymmetricKey(size: .bits256)
        keyring.set(key, for: id)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sonaro-keyring-\(UUID().uuidString)")
        let store = try LibraryKeyringStore(directory: dir)
        try store.save(keyring, publicKey: owner.publicKey)
        let raw = try Data(contentsOf: store.url)
        // The raw recording key never appears in the file.
        #expect(raw.range(of: key.withUnsafeBytes { Data($0) }) == nil)
        #expect(try store.load(privateKeys: [owner]) == keyring)
        #expect(throws: LibraryIndexError.unreadable) { try store.load(privateKeys: [P256.KeyAgreement.PrivateKey()]) }
        var tampered = raw
        tampered[tampered.count - 1] ^= 1
        try tampered.write(to: store.url)
        #expect(throws: LibraryIndexError.unreadable) { try store.load(privateKeys: [owner]) }
    }

    @Test func overviewCacheIsEncryptedAndChecked() throws {
        let fx = try Fixture()
        let id = UUID()
        try fx.writeSegment(id: id, key: SymmetricKey(size: .bits256), chunks: 3, framesPerChunk: 4800, channels: 1)
        let source = try PlaybackSource(id: id, store: fx.store, privateKey: fx.libraryKey)
        #expect(source.cachedOverview(store: fx.store) == nil)
        let peaks = try source.loadOverview(store: fx.store) { false }
        #expect(peaks.count == PlaybackSource.overviewBins)
        #expect(source.cachedOverview(store: fx.store) == peaks)
        let raw = try Data(contentsOf: fx.store.overviewURL(id))
        // No float run of the peaks is stored in the clear.
        #expect(raw.range(of: peaks.prefix(8).withUnsafeBytes { Data($0) }) == nil)
        var tampered = raw
        tampered[20] ^= 0xFF
        try tampered.write(to: fx.store.overviewURL(id))
        #expect(source.cachedOverview(store: fx.store) == nil)
        #expect(!fx.store.segmentURLs(id).contains(fx.store.overviewURL(id)))
    }
}

@Suite("Waveform display")
struct WaveformDisplayTests {
    @Test func levelsFollowRealPeaks() {
        let levels = WaveformStyle.levels([0, 1e-7, 0.003_162_3, 0.1, 1, 2])
        #expect(levels[0] == 0 && levels[1] == 0)          // silence is silence
        #expect(abs(levels[2] - 0) < 0.001)                 // -50 dBFS: floor
        #expect(abs(levels[3] - 0.6) < 0.001)               // -20 dBFS
        #expect(levels[4] == 1 && levels[5] == 1)           // full scale (and above) is full height
    }

    @Test func reductionKeepsPeaks() {
        var peaks = [Float](repeating: 0.01, count: 1200)
        peaks[777] = 1
        let bars = OverviewWaveformView.reduce(peaks, toBars: 70)!
        #expect(bars.count == 70)
        #expect(bars.filter { $0 == 1 }.count == 1)
    }

    @Test func scrollPositionNeverGoesBackOrAhead() {
        let state = WaveformScrollState()
        #expect(state.advance(to: 3.5, barsAvailable: 10) == 3.5)
        #expect(state.advance(to: 3.2, barsAvailable: 10) == 3.5) // never backwards
        #expect(state.advance(to: 12, barsAvailable: 10) == 10)   // never past real bars
        #expect(state.advance(to: 0.5, barsAvailable: 1) == 0.5)  // new recording resets
    }
}
