import CryptoKit
import Foundation
import Testing
@testable import Sonaro

@Suite("Library index")
struct LibraryIndexTests {
    let libraryKey = P256.KeyAgreement.PrivateKey()

    private func sample() -> LibraryIndex {
        let folder = RecordingFolder(name: "Interviews")
        var index = LibraryIndex()
        index.folders = [folder]
        index.entries[UUID()] = RecordingUserInfo(title: "Meeting · اجتماع", folderID: folder.id,
                                                  tags: ["work", "عربي"], isFavorite: true,
                                                  deletedAt: Date(timeIntervalSince1970: 1_700_000_000))
        return index
    }

    @Test func roundTripsThroughEncryption() throws {
        let index = sample()
        let sealed = try LibraryIndexStore.seal(index, to: libraryKey.publicKey)
        #expect(try LibraryIndexStore.open(sealed, privateKey: libraryKey) == index)
    }

    @Test func noPlaintextOnDisk() throws {
        let sealed = try LibraryIndexStore.seal(sample(), to: libraryKey.publicKey)
        for needle in ["Meeting", "Interviews", "work", "folderID", "title"] {
            #expect(sealed.range(of: Data(needle.utf8)) == nil)
        }
    }

    @Test func eachSaveUsesAFreshKey() throws {
        let index = sample()
        let a = try LibraryIndexStore.seal(index, to: libraryKey.publicKey)
        let b = try LibraryIndexStore.seal(index, to: libraryKey.publicKey)
        #expect(a != b)
    }

    @Test func wrongLibraryKeyIsUnreadable() throws {
        let sealed = try LibraryIndexStore.seal(sample(), to: libraryKey.publicKey)
        #expect(throws: LibraryIndexError.unreadable) {
            try LibraryIndexStore.open(sealed, privateKey: P256.KeyAgreement.PrivateKey())
        }
    }

    @Test func tamperingIsDetected() throws {
        let sealed = try LibraryIndexStore.seal(sample(), to: libraryKey.publicKey)
        var body = sealed
        body[body.count - 1] ^= 0x01
        #expect(throws: LibraryIndexError.unreadable) { try LibraryIndexStore.open(body, privateKey: libraryKey) }

        var header = sealed
        header[20] ^= 0x01 // inside the ephemeral public key
        #expect(throws: LibraryIndexError.unreadable) { try LibraryIndexStore.open(header, privateKey: libraryKey) }
    }

    @Test func rejectsForeignAndFutureFiles() throws {
        let sealed = try LibraryIndexStore.seal(sample(), to: libraryKey.publicKey)
        var foreign = sealed
        foreign[0] = UInt8(ascii: "X")
        #expect(throws: LibraryIndexError.malformed) { try LibraryIndexStore.open(foreign, privateKey: libraryKey) }

        var future = sealed
        future[4] = 2
        #expect(throws: LibraryIndexError.unsupportedVersion(2)) { try LibraryIndexStore.open(future, privateKey: libraryKey) }

        #expect(throws: LibraryIndexError.malformed) { try LibraryIndexStore.open(Data("SN".utf8), privateKey: libraryKey) }
    }

    @Test func storeSavesLoadsAndQuarantines() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sonaro-index-\(UUID().uuidString)")
        let store = try LibraryIndexStore(directory: dir)
        #expect(try store.load(privateKey: libraryKey) == nil)

        let index = sample()
        try store.save(index, publicKey: libraryKey.publicKey)
        #expect(try store.load(privateKey: libraryKey) == index)

        store.quarantine()
        #expect(!store.exists)
        let kept = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(kept.contains { $0.hasPrefix("index-unreadable-") })
    }

    @Test func recentlyDeletedExpiresAfterThirtyDays() {
        let now = Date()
        let old = UUID(), recent = UUID(), kept = UUID()
        var index = LibraryIndex()
        index.entries[old] = RecordingUserInfo(deletedAt: now.addingTimeInterval(-31 * 86_400))
        index.entries[recent] = RecordingUserInfo(deletedAt: now.addingTimeInterval(-29 * 86_400))
        index.entries[kept] = RecordingUserInfo(isFavorite: true)
        #expect(index.expired(now: now) == [old])
    }

    @Test func tagsAreTrimmedAndDeduplicated() {
        #expect(LibraryIndex.normalizedTags([" Work ", "work", "", "  ", "عربي", "Ideas"]) == ["Work", "عربي", "Ideas"])
    }

    @Test func searchMatchesTitleTagsAndFolder() {
        var summary = RecordingSummary(id: UUID(),
                                       metadata: RecordingMetadata(createdAt: Date(), name: "Recording 1", mode: .maximumQuality,
                                                                   inputName: "iPhone Microphone", inputPortType: "MicrophoneBuiltIn"),
                                       duration: 1, sampleRate: 48_000, channelCount: 2, segmentCount: 1, sizeBytes: 1,
                                       integrity: .complete, events: [])
        summary.info = RecordingUserInfo(title: "Lecture", tags: ["physics"])
        #expect(summary.title == "Lecture")
        #expect(summary.matches("lect", folderName: nil))
        #expect(summary.matches("PHYS", folderName: nil))
        #expect(summary.matches("uni", folderName: "University"))
        #expect(!summary.matches("Recording 1", folderName: nil))
    }
}
