import Foundation
import LocalAuthentication
import Observation

/// Decrypted view of the recording library. Exists in memory only while the app is unlocked.
/// Organisation (titles, folders, tags, favourites, Recently Deleted) lives in the encrypted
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

    private let store: RecordingStore
    private let keyStore: LibraryKeyStore
    private let indexStore: LibraryIndexStore
    private let saveQueue = DispatchQueue(label: "com.sonaro.library-index", qos: .utility)

    init(store: RecordingStore, keyStore: LibraryKeyStore, indexStore: LibraryIndexStore) {
        self.store = store
        self.keyStore = keyStore
        self.indexStore = indexStore
    }

    // MARK: - Views of the library

    var active: [RecordingSummary] { recordings.filter { !$0.isDeleted } }

    var recentlyDeleted: [RecordingSummary] {
        recordings.filter(\.isDeleted).sorted { ($0.info.deletedAt ?? .distantPast) > ($1.info.deletedAt ?? .distantPast) }
    }

    var allTags: [String] {
        LibraryIndex.normalizedTags(active.flatMap(\.info.tags)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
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

    private struct LoadResult: Sendable {
        var summaries: [RecordingSummary]
        var index: LibraryIndex
        var indexWasReset: Bool
        var existingIDs: Set<UUID>
    }

    func reload(context: LAContext, excluding active: UUID?) async {
        isLoading = true
        defer { isLoading = false }
        let store = store
        let keyStore = keyStore
        let indexStore = indexStore
        do {
            let result = try await Task.detached(priority: .userInitiated) { () throws -> LoadResult in
                let ids = store.recordingIDs()
                // A library that has never recorded or organised anything has no key yet.
                guard !ids.isEmpty || indexStore.exists else {
                    return LoadResult(summaries: [], index: LibraryIndex(), indexWasReset: false, existingIDs: [])
                }
                let privateKey = try keyStore.privateKey(context: context)
                var index = LibraryIndex()
                var reset = false
                do {
                    index = try indexStore.load(privateKey: privateKey) ?? LibraryIndex()
                } catch is LibraryIndexError {
                    indexStore.quarantine()
                    reset = true
                }
                let summaries = RecordingLoader.loadAll(store: store, privateKey: privateKey, excluding: active)
                return LoadResult(summaries: summaries, index: index, indexWasReset: reset, existingIDs: Set(ids))
            }.value

            summaries = result.summaries
            index = result.index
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
        let keyStore = keyStore
        return try await Task.detached(priority: .userInitiated) {
            try PlaybackSource(id: id, store: store, privateKey: try keyStore.privateKey(context: context))
        }.value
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

    func setTags(_ id: UUID, _ tags: [String]) {
        update([id]) { $0.tags = LibraryIndex.normalizedTags(tags) }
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

    /// Drops all decrypted data from memory (on lock).
    func clear() {
        recordings = []
        summaries = []
        folders = []
        index = LibraryIndex()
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
