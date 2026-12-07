import CryptoKit
import Foundation
import LocalAuthentication
import Observation

/// Decrypted view of the recording library. Exists in memory only while the app is unlocked.
/// Organisation (titles, folders, favourites, Recently Deleted) lives in the encrypted
/// library index; the recording files themselves are never rewritten.
@MainActor
@Observable
final class RecordingLibrary {
    /// Every readable recording, including those in Recently Deleted.
    private(set) var recordings: [RecordingSummary] = []
    private(set) var folders: [RecordingFolder] = []
    private(set) var isLoading = false
    private(set) var loadFailed = false
    /// The saved organisation could not be decrypted and was set aside; recordings are unaffected.
    var indexWasReset = false
    /// The last change to the organisation could not be saved.
    var saveFailed = false

    private var summaries: [RecordingSummary] = []
    private var index = LibraryIndex()
    /// Changes are saved only after the index has been read, so a failed read never overwrites it.
    private var indexLoaded = false
    /// The library index has been opened with the current keys.
    var isReady: Bool { indexLoaded }

    private let store: RecordingStore
    private let keyStore: LibraryKeyStore
    private let indexStore: LibraryIndexStore
    private let keyringStore: LibraryKeyringStore
    private let saveQueue = DispatchQueue(label: "com.sonaro.library-index", qos: .utility)

    init(store: RecordingStore, keyStore: LibraryKeyStore, indexStore: LibraryIndexStore, keyringStore: LibraryKeyringStore) {
        self.store = store
        self.keyStore = keyStore
        self.indexStore = indexStore
        self.keyringStore = keyringStore
    }

    // MARK: - Views of the library

    var active: [RecordingSummary] { recordings.filter { !$0.isDeleted } }

    var recentlyDeleted: [RecordingSummary] {
        recordings.filter(\.isDeleted).sorted { ($0.info.deletedAt ?? .distantPast) > ($1.info.deletedAt ?? .distantPast) }
    }

    func folder(_ id: UUID?) -> RecordingFolder? {
        guard let id else { return nil }
        return folders.first { $0.id == id }
    }

    func recording(_ id: UUID) -> RecordingSummary? {
        recordings.first { $0.id == id }
    }

    /// Date after which a recording in Recently Deleted is erased.
    func erasureDate(of recording: RecordingSummary) -> Date? {
        recording.info.deletedAt.map { $0.addingTimeInterval(LibraryIndex.retention) }
    }

    // MARK: - Loading

    private struct LoadResult: @unchecked Sendable {
        var summaries: [RecordingSummary]
        var index: LibraryIndex
        var indexWasReset: Bool
        var existingIDs: Set<UUID>
        var keys: RecordingKeys?
    }

    /// Keys for opening recordings; in memory only while unlocked.
    @ObservationIgnored private var keys: RecordingKeys?

    /// `contextIsAuthenticated`: the context has passed Face ID / passcode, so keys that need user
    /// presence may be used without another prompt.
    func reload(context: LAContext, contextIsAuthenticated: Bool, excluding active: UUID?) async {
        isLoading = true
        defer { isLoading = false }
        let store = store
        let keyStore = keyStore
        let indexStore = indexStore
        let keyringStore = keyringStore
        do {
            let result = try await Task.detached(priority: .userInitiated) { () throws -> LoadResult in
                let ids = store.recordingIDs()
                // A library that has never recorded or organised anything has no key yet.
                guard !ids.isEmpty || indexStore.exists else {
                    return LoadResult(summaries: [], index: LibraryIndex(), indexWasReset: false, existingIDs: [], keys: nil)
                }
                let available = keyStore.availablePrivateKeys(context: context, contextIsAuthenticated: contextIsAuthenticated)
                guard !available.isEmpty else { throw KeyStoreError.inconsistentKeyState }
                let privateKeys = available.map { $0.1 }
                var keyring = LibraryKeyring()
                do {
                    keyring = try keyringStore.load(privateKeys: privateKeys) ?? LibraryKeyring()
                } catch is LibraryIndexError {
                    // Never set the keyring aside: it may hold the only copy of recording keys.
                    keyring = LibraryKeyring()
                }
                let keys = RecordingKeys(keyring: keyring, privateKeys: available.map { (slot: $0.0, key: $0.1) })
                var index = LibraryIndex()
                var reset = false
                do {
                    index = try indexStore.load(privateKeys: privateKeys) ?? LibraryIndex()
                } catch is LibraryIndexError {
                    indexStore.quarantine()
                    reset = true
                }
                let summaries = RecordingLoader.loadAll(store: store, keys: keys, excluding: active)
                return LoadResult(summaries: summaries, index: index, indexWasReset: reset, existingIDs: Set(ids), keys: keys)
            }.value

            summaries = result.summaries
            index = result.index
            keys = result.keys
            indexLoaded = true
            if result.indexWasReset { indexWasReset = true }

            // Forget organisation of recordings whose files are gone.
            let orphans = index.entries.keys.filter { !result.existingIDs.contains($0) }
            for id in orphans { index.entries[id] = nil }
            apply()
            if !orphans.isEmpty || result.indexWasReset { persist() }

            // Recently Deleted keeps recordings for 30 days, then erases them.
            let expired = Set(index.expired()).intersection(result.existingIDs)
            if !expired.isEmpty { deletePermanently(expired) }
            loadFailed = false
        } catch {
            loadFailed = true
        }
    }

    func playbackSource(for id: UUID, context: LAContext) async throws -> PlaybackSource {
        let store = store
        guard let keys else { throw KeyStoreError.inconsistentKeyState }
        return try await Task.detached(priority: .userInitiated) {
            try PlaybackSource(id: id, store: store, keys: keys)
        }.value
    }

    /// A fresh source for exporting `id`, opened off the main actor. Only while the library is open
    /// (with Face ID on, that means after authentication).
    func exportSource(for id: UUID) async throws -> PlaybackSource {
        let store = store
        guard let keys else { throw KeyStoreError.inconsistentKeyState }
        return try await Task.detached(priority: .utility) {
            try PlaybackSource(id: id, store: store, keys: keys)
        }.value
    }

    /// Peaks for the player waveform: from the encrypted cache, or computed once from the audio.
    func overview(for id: UUID) async throws -> [Float] {
        let store = store
        guard let keys else { throw KeyStoreError.inconsistentKeyState }
        return try await Task.detached(priority: .utility) {
            let source = try PlaybackSource(id: id, store: store, keys: keys)
            return try source.loadOverview(store: store) { Task.isCancelled }
        }.value
    }

    // MARK: - Library key

    enum KeySwitchError: Error {
        case notLoaded
        /// The new keyring did not open with the new key, or lost a key: nothing old was deleted.
        case verificationFailed
    }

    /// Moves the library to the key in `target` (since 1.0 (9) always `.open`), or tidies up
    /// the current one (`target` == active slot: folds keys of inactive slots into the keyring).
    ///
    /// Order (each step is safe to interrupt; the next launch finishes or repeats it):
    /// 1. collect every recording key with all available private keys (and the old keyring);
    /// 2. create the new key pair (unless tidying up);
    /// 3. write keyring and index sealed to the new public key;
    /// 4. make the new slot active;
    /// 5. delete the old key pairs that were used in step 1 — they can open nothing that is not
    ///    now in the keyring.
    /// Runs on the index save queue, so no index save sealed to the old key can land after it.
    /// The caller must make sure no recording is in progress.
    func switchKey(to target: LibraryKeySlot, context: LAContext) async throws {
        guard indexLoaded else { throw KeySwitchError.notLoaded }
        let store = store
        let keyStore = keyStore
        let indexStore = indexStore
        let keyringStore = keyringStore
        let snapshot = index
        let newKeys: RecordingKeys = try await withCheckedThrowingContinuation { continuation in
            saveQueue.async {
                do {
                    let available = keyStore.availablePrivateKeys(context: context, contextIsAuthenticated: true)
                    let privateKeys = available.map { $0.1 }
                    // An unreadable keyring stops the switch: overwriting it could lose recording keys.
                    let oldKeyring = try keyringStore.load(privateKeys: privateKeys)
                    let oldKeys = RecordingKeys(keyring: oldKeyring ?? LibraryKeyring(),
                                                privateKeys: available.map { (slot: $0.0, key: $0.1) })
                    let collected = LibraryKeyCollector.collect(store: store, keys: oldKeys)
                    // Keep keys the files cannot provide any more (never drop a key we hold).
                    var keyring = collected.keyring
                    for (id, raw) in oldKeyring?.keys ?? [:] where keyring.keys[id] == nil && collected.missing.contains(id) {
                        keyring.keys[id] = raw
                    }
                    let active = keyStore.activeSlot()
                    let publicKey: P256.KeyAgreement.PublicKey
                    if target == active {
                        publicKey = try keyStore.publicKey(target)
                    } else {
                        publicKey = try keyStore.create(target)
                    }
                    try keyringStore.save(keyring, publicKey: publicKey)
                    try indexStore.save(snapshot, publicKey: publicKey)
                    let newPrivate = try keyStore.privateKey(target, context: context)
                    // Before anything old is deleted: the saved keyring must open with the new key and
                    // hold every collected key (an empty keyring is stored as no file).
                    let reopened = try keyringStore.load(privateKeys: [newPrivate]) ?? LibraryKeyring()
                    guard reopened == keyring else { throw KeySwitchError.verificationFailed }
                    try keyStore.activate(target)
                    // Every recording these keys could open is now in the keyring. Files none of them
                    // could open stay unreadable either way.
                    for (slot, _) in available where slot != target { keyStore.delete(slot) }
                    continuation.resume(returning: RecordingKeys(keyring: keyring,
                                                                 privateKeys: [(slot: target, key: newPrivate)]))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
        keys = newKeys
    }

    // MARK: - Organisation

    func rename(_ id: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let original = summaries.first { $0.id == id }?.metadata.name
        update([id]) { $0.title = trimmed == original ? nil : trimmed }
    }

    func setFavorite(_ ids: Set<UUID>, _ favorite: Bool) {
        update(ids) { $0.isFavorite = favorite }
    }

    func move(_ ids: Set<UUID>, to folderID: UUID?) {
        guard folderID == nil || folder(folderID) != nil else { return }
        update(ids) { $0.folderID = folderID }
    }

    /// Moves recordings to Recently Deleted. Nothing is erased yet.
    func moveToRecentlyDeleted(_ ids: Set<UUID>) {
        let now = Date()
        update(ids) { $0.deletedAt = now }
    }

    func restore(_ ids: Set<UUID>) {
        update(ids) { $0.deletedAt = nil }
    }

    /// Erases the audio files and with them the only copy of each recording key.
    func deletePermanently(_ ids: Set<UUID>) {
        for id in ids { try? store.delete(id) }
        summaries.removeAll { ids.contains($0.id) }
        for id in ids { index.entries[id] = nil }
        apply()
        persist()
    }

    @discardableResult
    func createFolder(named name: String) -> RecordingFolder? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard indexLoaded, !trimmed.isEmpty else { return nil }
        let folder = RecordingFolder(name: trimmed)
        index.folders.append(folder)
        apply()
        persist()
        return folder
    }

    func renameFolder(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard indexLoaded, !trimmed.isEmpty, let position = index.folders.firstIndex(where: { $0.id == id }) else { return }
        index.folders[position].name = trimmed
        apply()
        persist()
    }

    /// Removes the folder only; its recordings stay in the library.
    func deleteFolder(_ id: UUID) {
        guard indexLoaded else { return }
        index.folders.removeAll { $0.id == id }
        for (recordingID, info) in index.entries where info.folderID == id {
            index.entries[recordingID]?.folderID = nil
        }
        compact()
        apply()
        persist()
    }

    // MARK: - Recordings from Apple Watch (1.0 (11))

    enum ImportError: Error {
        case notLoaded
    }

    /// Adds a recording sent by the watch, after `RecordingTransfer.verify` passed: the files are
    /// moved into the library unchanged, the recording key joins the sealed keyring (wrapped to the
    /// library key; headers stay as the watch wrote them), and the watch's title is kept. Returns the
    /// digest the iPhone computed. A recording that is already here (a repeated transfer) is not
    /// copied again; its digest is still checked.
    func importFromWatch(manifest: RecordingTransferManifest, segmentURLs: [URL]) async throws -> Data {
        guard indexLoaded, let keys else { throw ImportError.notLoaded }
        let store = store
        let keyStore = keyStore
        let keyringStore = keyringStore
        let privateKeys = keys.privateKeys.map { $0.key }
        let id = manifest.recordingID
        let verified = try await Task.detached(priority: .utility) {
            try RecordingTransfer.verify(manifest: manifest, segmentURLs: segmentURLs, privateKeys: privateKeys)
        }.value

        if store.segmentURLs(id).isEmpty {
            _ = try store.createRecordingDirectory(id)
            for (position, url) in segmentURLs.enumerated() {
                try FileManager.default.moveItem(at: url, to: store.segmentURL(id, index: UInt32(position)))
            }
            store.upgradeProtection(id)
        }
        var keyring = keys.keyring
        keyring.set(verified.key, for: id)
        try keyringStore.save(keyring, publicKey: try keyStore.publicKey())
        let updated = RecordingKeys(keyring: keyring, privateKeys: keys.privateKeys)
        self.keys = updated

        let summary = await Task.detached(priority: .utility) {
            RecordingLoader.load(id, store: store, keys: updated)
        }.value
        summaries.removeAll { $0.id == id }
        summaries.append(summary)
        summaries.sort { $0.metadata.createdAt > $1.metadata.createdAt }
        if let title = verified.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty,
           title != summary.metadata.name {
            index.entries[id, default: RecordingUserInfo()].title = title
        }
        apply()
        persist()
        return verified.digest
    }

    /// Drops all decrypted data from memory (on lock).
    func clear() {
        recordings = []
        summaries = []
        folders = []
        index = LibraryIndex()
        keys = nil
        indexLoaded = false
    }

    // MARK: - Private

    private func update(_ ids: some Sequence<UUID>, _ change: (inout RecordingUserInfo) -> Void) {
        guard indexLoaded else { return }
        for id in ids where summaries.contains(where: { $0.id == id }) {
            change(&index.entries[id, default: RecordingUserInfo()])
        }
        compact()
        apply()
        persist()
    }

    /// Entries with nothing set are not stored.
    private func compact() {
        for (id, info) in index.entries where info == RecordingUserInfo() {
            index.entries[id] = nil
        }
    }

    private func apply() {
        folders = index.folders.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        recordings = summaries.map { summary in
            var summary = summary
            summary.info = index.entries[summary.id] ?? RecordingUserInfo()
            return summary
        }
    }

    private func persist() {
        guard indexLoaded else { return }
        let snapshot = index
        let indexStore = indexStore
        let keyStore = keyStore
        saveQueue.async { [weak self] in
            do {
                try indexStore.save(snapshot, publicKey: try keyStore.publicKey())
            } catch {
                Task { @MainActor in self?.saveFailed = true }
            }
        }
    }
}
