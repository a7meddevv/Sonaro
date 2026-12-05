import Foundation
import Observation

/// Composition root. One engine, one library, one player for the whole app.
@MainActor
@Observable
final class AppServices {
    let engine: ProfessionalAudioEngine
    let library: RecordingLibrary
    let player: EncryptedAudioPlayer
    let lock: AppLock
    let keyStore: LibraryKeyStore

    init() {
        let store: RecordingStore
        do {
            store = try RecordingStore.live()
        } catch {
            // Application Support is part of the app sandbox; failing to create it means the
            // device cannot store anything, and continuing would risk losing recordings.
            fatalError("Recording storage unavailable: \(error)")
        }
        let keyStore = LibraryKeyStore()
        self.keyStore = keyStore
        engine = ProfessionalAudioEngine(store: store, keyStore: keyStore)
        library = RecordingLibrary(store: store, keyStore: keyStore)
        player = EncryptedAudioPlayer()
        lock = AppLock()
        engine.onRecordingSaved = { [weak self] _ in
            Task { await self?.refreshLibrary() }
        }
    }

    func refreshLibrary() async {
        guard lock.isUnlocked, let context = lock.context else { return }
        await library.reload(context: context, excluding: engine.activeRecordingID)
    }

    func unlock() async {
        await lock.unlock()
        await refreshLibrary()
    }

    /// Locks the library. An active recording keeps running: it needs only the public key.
    func lockNow() {
        player.unload()
        library.clear()
        lock.lock()
    }

    func startRecording(mode: RecordingMode? = nil) async {
        player.releaseSessionForRecording()
        await engine.start(mode: mode)
    }
}
