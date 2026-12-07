import CryptoKit
import Foundation
import LocalAuthentication
import Observation

/// The recordings kept on Apple Watch: encrypted segment files (same container as the iPhone) and
/// titles in the encrypted library index. Decrypted names exist in memory only.
@MainActor
@Observable
final class WatchLibrary {
    enum TransferState: Equatable {
        case sending
        case failed
    }

    private(set) var recordings: [RecordingSummary] = []
    private(set) var isLoaded = false
    private(set) var transfers: [UUID: TransferState] = [:]

    @ObservationIgnored private var index = LibraryIndex()
    @ObservationIgnored private var indexLoaded = false
    @ObservationIgnored private var keys: RecordingKeys?
    @ObservationIgnored private let store: RecordingStore
    @ObservationIgnored private let keyStore: LibraryKeyStore
    @ObservationIgnored private let indexStore: LibraryIndexStore

    init(store: RecordingStore, keyStore: LibraryKeyStore, indexStore: LibraryIndexStore) {
        self.store = store
        self.keyStore = keyStore
        self.indexStore = indexStore
    }

    private struct Loaded: @unchecked Sendable {
        var summaries: [RecordingSummary]
        var index: LibraryIndex
        var keys: RecordingKeys?
    }

    /// Reads every recording. Recordings that did not close cleanly (the watch restarted or the app
    /// ended while recording) are listed as recovered: every chunk written before is playable.
    func reload(excluding active: UUID?) async {
        let store = store
        let keyStore = keyStore
        let indexStore = indexStore
        let loaded = await Task.detached(priority: .userInitiated) { () -> Loaded in
            guard !store.recordingIDs().isEmpty, keyStore.activeSlot() != nil,
                  let privateKey = try? keyStore.privateKey(context: LAContext()) else {
                return Loaded(summaries: [], index: LibraryIndex(), keys: nil)
            }
            let keys = RecordingKeys(privateKey)
            let index = (try? indexStore.load(privateKey: privateKey)) ?? nil
            let summaries = RecordingLoader.loadAll(store: store, keys: keys, excluding: active)
            return Loaded(summaries: summaries, index: index ?? LibraryIndex(), keys: keys)
        }.value
        keys = loaded.keys
        index = loaded.index
        indexLoaded = true
        recordings = loaded.summaries.map { summary in
            var summary = summary
            summary.info = index.entries[summary.id] ?? RecordingUserInfo()
            return summary
        }
        isLoaded = true
    }

    func rename(_ id: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard indexLoaded, !trimmed.isEmpty, let position = recordings.firstIndex(where: { $0.id == id }) else { return }
        let original = recordings[position].metadata.name
        index.entries[id, default: RecordingUserInfo()].title = trimmed == original ? nil : trimmed
        if index.entries[id] == RecordingUserInfo() { index.entries[id] = nil }
        recordings[position].info = index.entries[id] ?? RecordingUserInfo()
        persist()
    }

    /// Erases the files and with them the only copy of the recording key.
    func delete(_ id: UUID) {
        try? store.delete(id)
        recordings.removeAll { $0.id == id }
        index.entries[id] = nil
        transfers[id] = nil
        persist()
    }

    func playbackSource(for id: UUID) async throws -> PlaybackSource {
        guard let keys else { throw KeyStoreError.inconsistentKeyState }
        let store = store
        return try await Task.detached(priority: .userInitiated) {
            try PlaybackSource(id: id, store: store, keys: keys)
        }.value
    }

    // MARK: - Sending to iPhone (only on the person's tap)

    /// Prepares the files and the manifest (key wrapped to the iPhone's public key, digest of the
    /// decrypted audio). The files themselves stay encrypted as they are.
    func prepareTransfer(_ id: UUID, to recipient: P256.KeyAgreement.PublicKey) async throws -> (RecordingTransferManifest, [URL]) {
        guard let keys else { throw KeyStoreError.inconsistentKeyState }
        let store = store
        let title = recordings.first { $0.id == id }?.info.title
        transfers[id] = .sending
        do {
            let manifest = try await Task.detached(priority: .userInitiated) {
                try RecordingTransfer.prepare(id: id, store: store, keys: keys, recipient: recipient, title: title)
            }.value
            return (manifest, store.segmentURLs(id))
        } catch {
            transfers[id] = .failed
            throw error
        }
    }

    func transferFailed(_ id: UUID) {
        transfers[id] = .failed
    }

    /// The iPhone confirmed a recording. The watch copy is deleted only if the iPhone accepted it AND
    /// the digest it computed from what it received equals the digest of the audio still here.
    func confirmTransfer(_ receipt: RecordingTransferReceipt) {
        let id = receipt.recordingID
        guard receipt.accepted, let digest = receipt.audioDigest, let keys,
              let first = store.segmentURLs(id).first, let reader = try? SegmentReader(url: first),
              let key = try? keys.key(for: id, wrapped: reader.header.wrappedKey),
              let local = try? RecordingDigest.compute(segmentURLs: store.segmentURLs(id), recordingID: id, key: key),
              local.digest == digest else {
            if recordings.contains(where: { $0.id == id }) { transfers[id] = .failed }
            return
        }
        delete(id)
        WatchServices.shared.notice = "Moved to iPhone"
    }

    private func persist() {
        guard indexLoaded else { return }
        let snapshot = index
        let indexStore = indexStore
        let keyStore = keyStore
        Task.detached(priority: .utility) {
            try? indexStore.save(snapshot, publicKey: try keyStore.publicKey())
        }
    }
}
