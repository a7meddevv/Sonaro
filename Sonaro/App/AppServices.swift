import Foundation
import Observation

/// Composition root. One engine, one library, one player for the whole app.
@MainActor
@Observable
final class AppServices {
    /// One instance per process, created on first use — by the SwiftUI scene or by an App Intent
    /// that launched the app in the background (Control Center, Action Button, Shortcuts…).
    static let shared = AppServices()

    let engine: ProfessionalAudioEngine
    @ObservationIgnored private let liveActivity = LiveActivityController()
    let library: RecordingLibrary
    let player: EncryptedAudioPlayer
    let lock: AppLock
    let keyStore: LibraryKeyStore
    let preferences = AppPreferences()

    private init() {
        let store: RecordingStore
        let indexStore: LibraryIndexStore
        do {
            store = try RecordingStore.live()
            indexStore = try LibraryIndexStore.live()
        } catch {
            // Application Support is part of the app sandbox; failing to create it means the
            // device cannot store anything, and continuing would risk losing recordings.
            fatalError("Recording storage unavailable: \(error)")
        }
        let keyStore = LibraryKeyStore()
        self.keyStore = keyStore
        DebugSeed.prepare(store: store, keyStore: keyStore, indexStore: indexStore) // Debug + UI tests only
        engine = ProfessionalAudioEngine(store: store, keyStore: keyStore)
        library = RecordingLibrary(store: store, keyStore: keyStore, indexStore: indexStore)
        player = EncryptedAudioPlayer()
        lock = AppLock()
        engine.onRecordingSaved = { [weak self] _ in
            Task { await self?.refreshLibrary() }
        }
        engine.onStateChange = { [weak self] state in
            guard let self else { return }
            self.liveActivity.engineDidChange(state: state, recordedSeconds: self.engine.capturedSeconds)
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

    /// `nil` records in the default mode from Settings.
    func startRecording(mode: RecordingMode? = nil) async {
        player.releaseSessionForRecording()
        await engine.start(mode: mode ?? preferences.defaultMode)
    }
}
