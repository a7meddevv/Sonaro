import CryptoKit
import Foundation
import Testing
@testable import Sonaro

/// Apple Watch ↔ iPhone (1.0 (11)): commands are short-lived and never run twice; a recording moved
/// from the watch is accepted only when every sample decrypts and matches what the watch measured.
@Suite("Watch link")
struct WatchLinkTests {
    // MARK: Commands

    @Test func freshCommandIsValid() {
        let now = Date()
        let command = WatchLink.Command(action: .start, now: now)
        #expect(command.validity(now: now) == .valid)
        #expect(command.validity(now: now.addingTimeInterval(WatchLink.commandLifetime)) == .valid)
    }

    @Test func oldCommandExpires() {
        let now = Date()
        let command = WatchLink.Command(action: .start, now: now)
        let late = now.addingTimeInterval(WatchLink.commandLifetime + WatchLink.clockTolerance + 0.1)
        #expect(command.validity(now: late) == .expired)
        // An hour later it can never start a recording.
        #expect(command.validity(now: now.addingTimeInterval(3600)) == .expired)
    }

    @Test func commandFromTheFutureIsRefused() {
        let now = Date()
        let command = WatchLink.Command(action: .start, now: now.addingTimeInterval(WatchLink.clockTolerance + 1))
        #expect(command.validity(now: now) == .clockMismatch)
    }

    @Test func ledgerRejectsRepeats() {
        var ledger = WatchCommandLedger(capacity: 4)
        let id = UUID()
        let first = ledger.admit(id)
        let repeated = ledger.admit(id)
        #expect(first)
        #expect(!repeated)
        var others: [Bool] = []
        for _ in 0..<3 { others.append(ledger.admit(UUID())) }
        #expect(others == [true, true, true])
        let stillKnown = ledger.admit(id)
        #expect(!stillKnown)
    }

    @Test func ledgerKeepsOnlyRecentIDs() {
        var ledger = WatchCommandLedger(capacity: 2)
        let first = UUID()
        var results: [Bool] = []
        results.append(ledger.admit(first))
        results.append(ledger.admit(UUID()))
        results.append(ledger.admit(UUID()))
        // Pushed out of the ledger; by then the command has long expired anyway.
        results.append(ledger.admit(first))
        #expect(results == [true, true, true, true])
    }

    @Test func messagesRoundTrip() {
        let command = WatchLink.Command(action: .marker)
        let decoded = WatchLink.decode(WatchLink.Command.self, from: WatchLink.encode(command))
        #expect(decoded == command)
        let reply = WatchLink.Reply(commandID: command.id, outcome: .failed,
                                    status: .init(phase: .idle, seconds: 0, sentAt: Date()), message: "No")
        #expect(WatchLink.decode(WatchLink.Reply.self, from: WatchLink.encode(reply)) == reply)
        #expect(WatchLink.decode(WatchLink.Command.self, from: ["other": 1]) == nil)
    }

    @Test func staleStatusIsNotShownAsLive() {
        let now = Date()
        let status = WatchLink.Status(phase: .recording, seconds: 10, sentAt: now)
        #expect(status.isFresh(now: now.addingTimeInterval(WatchLink.statusFreshness)))
        #expect(!status.isFresh(now: now.addingTimeInterval(WatchLink.statusFreshness + 0.5)))
        #expect(status.displaySeconds(now: now.addingTimeInterval(2)) == 12)
        let paused = WatchLink.Status(phase: .paused, seconds: 10, sentAt: now)
        #expect(paused.displaySeconds(now: now.addingTimeInterval(2)) == 10)
    }

    // MARK: Moving a recording to the iPhone

    private struct Move {
        let fx: Fixture
        let id = UUID()
        let watchKey = P256.KeyAgreement.PrivateKey()
        let phoneKey = P256.KeyAgreement.PrivateKey()
        let manifest: RecordingTransferManifest

        init(title: String? = "Lecture") throws {
            fx = try Fixture()
            let key = SymmetricKey(size: .bits256)
            // The watch's recording, wrapped to the watch's own library key.
            _ = try fx.store.createRecordingDirectory(id)
            let header = SegmentHeader(recordingID: id, segmentIndex: 0, startFrame: 0, sampleRate: 48_000, channelCount: 1,
                                       encoding: .float32LittleEndianInterleaved,
                                       wrappedKey: try KeyWrapping.wrap(key, for: watchKey.publicKey, recordingID: id))
            let writer = try SegmentWriter(url: fx.store.segmentURL(id, index: 0), header: header, key: key)
            try writer.appendMetadata(RecordingMetadata(createdAt: Date(), name: "Watch", mode: .maximumQuality,
                                                        inputName: "Mic", inputPortType: "MicrophoneBuiltIn"))
            for c in 0..<3 {
                let samples = Fixture.testSignal(frames: 800, channels: 1, seed: c)
                try samples.withUnsafeBufferPointer { try writer.appendAudio($0) }
            }
            try writer.finalize(recordingComplete: true)
            manifest = try RecordingTransfer.prepare(id: id, store: fx.store, keys: RecordingKeys(watchKey),
                                                     recipient: phoneKey.publicKey, title: title)
        }

        var urls: [URL] { fx.store.segmentURLs(id) }
    }

    @Test func movedRecordingVerifiesOnThePhone() throws {
        let move = try Move()
        #expect(move.manifest.audioFrames == 2_400)
        #expect(move.manifest.segmentCount == 1)
        let verified = try RecordingTransfer.verify(manifest: move.manifest, segmentURLs: move.urls,
                                                    privateKeys: [move.phoneKey])
        #expect(verified.title == "Lecture")
        #expect(verified.digest == move.manifest.audioDigest)
        // The same key the watch used: the files travel unchanged and stay readable.
        let watchKey = try RecordingKeys(move.watchKey).key(for: move.id,
                                                            wrapped: SegmentReader(url: move.urls[0]).header.wrappedKey)
        #expect(verified.key == watchKey)
    }

    @Test func manifestCarriesNoPlainKeyOrTitle() throws {
        let move = try Move(title: "Secret meeting")
        let data = try JSONEncoder().encode(move.manifest)
        #expect(data.range(of: Data("Secret meeting".utf8)) == nil)
    }

    @Test func wrongPhoneKeyIsRefused() throws {
        let move = try Move()
        #expect(throws: RecordingTransferError.keyUnavailable) {
            try RecordingTransfer.verify(manifest: move.manifest, segmentURLs: move.urls,
                                         privateKeys: [P256.KeyAgreement.PrivateKey()])
        }
    }

    @Test func missingSegmentIsRefused() throws {
        let move = try Move()
        #expect(throws: RecordingTransferError.missingSegments) {
            try RecordingTransfer.verify(manifest: move.manifest, segmentURLs: [], privateKeys: [move.phoneKey])
        }
    }

    @Test func digestMismatchIsRefused() throws {
        let move = try Move()
        var manifest = move.manifest
        manifest.audioDigest = Data(repeating: 0, count: 32)
        #expect(throws: RecordingTransferError.digestMismatch) {
            try RecordingTransfer.verify(manifest: manifest, segmentURLs: move.urls, privateKeys: [move.phoneKey])
        }
        var frames = move.manifest
        frames.audioFrames += 1
        #expect(throws: RecordingTransferError.digestMismatch) {
            try RecordingTransfer.verify(manifest: frames, segmentURLs: move.urls, privateKeys: [move.phoneKey])
        }
    }

    @Test func damagedFileIsRefused() throws {
        let move = try Move()
        let url = move.urls[0]
        var bytes = try Data(contentsOf: url)
        bytes[bytes.count / 2] ^= 0x01  // inside the audio chunks
        try bytes.write(to: url)
        #expect(throws: (any Error).self) {
            try RecordingTransfer.verify(manifest: move.manifest, segmentURLs: [url], privateKeys: [move.phoneKey])
        }
    }
}
