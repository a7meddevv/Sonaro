import Foundation
import LocalAuthentication
import Observation

/// Decrypted view of the recording library. Exists in memory only while the app is unlocked.
@MainActor
@Observable
final class RecordingLibrary {
    private(set) var recordings: [RecordingSummary] = []
    private(set) var isLoading = false
    private(set) var loadFailed = false

    private let store: RecordingStore
    private let keyStore: LibraryKeyStore

    init(store: RecordingStore, keyStore: LibraryKeyStore) {
        self.store = store
        self.keyStore = keyStore
    }

    func reload(context: LAContext, excluding active: UUID?) async {
        isLoading = true
        defer { isLoading = false }
        let store = store
        let keyStore = keyStore
        do {
            recordings = try await Task.detached(priority: .userInitiated) {
                // A library that has never recorded has no key yet: nothing to decrypt.
                guard !store.recordingIDs().isEmpty else { return [RecordingSummary]() }
                let privateKey = try keyStore.privateKey(context: context)
                return RecordingLoader.loadAll(store: store, privateKey: privateKey, excluding: active)
            }.value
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

    func delete(_ ids: Set<UUID>) {
        for id in ids { try? store.delete(id) }
        recordings.removeAll { ids.contains($0.id) }
    }

    /// Drops all decrypted data from memory (on lock).
    func clear() {
        recordings = []
    }
}
