import Foundation
import LocalAuthentication
import Observation

/// Composition root. One engine, one library, one player for the whole app.
@MainActor
@Observable
final class AppServices {
    /// One instance per process, created on first use — by the SwiftUI scene or by an App Intent
    /// that launched the app in the background (widget, Control Center, Action Button, Shortcuts…).
    static let shared = AppServices()

    let engine: ProfessionalAudioEngine
    @ObservationIgnored private let liveActivity = LiveActivityController()
    let library: RecordingLibrary
    let player: EncryptedAudioPlayer
    let lock: AppLock
    let keyStore: LibraryKeyStore
    let preferences = AppPreferences()

    /// Face ID (or Touch ID / passcode) protects the library. Off by default.
    private(set) var faceIDEnabled = false
    /// A Live Activity shows the current recording (required for recording started in the background).
    var isLiveActivityRunning: Bool { liveActivity.isRunning }

    /// The library key is being changed (Face ID turned on/off); recording waits for it.
    private(set) var isChangingKey = false
    @ObservationIgnored private var backgroundedAt: Date?

    private init() {
        let store: RecordingStore
        let indexStore: LibraryIndexStore
        let keyringStore: LibraryKeyringStore
        do {
            store = try RecordingStore.live()
            indexStore = try LibraryIndexStore.live()
            keyringStore = try LibraryKeyringStore.live()
        } catch {
            // Application Support is part of the app sandbox; failing to create it means the
            // device cannot store anything, and continuing would risk losing recordings.
            fatalError("Recording storage unavailable: \(error)")
        }
        let keyStore = LibraryKeyStore(secureEnclave: !DebugSeed.skipsAuthentication)
        self.keyStore = keyStore
        DebugSeed.prepare(store: store, keyStore: keyStore, indexStore: indexStore, keyringStore: keyringStore) // Debug + UI tests only
        engine = ProfessionalAudioEngine(store: store, keyStore: keyStore)
        library = RecordingLibrary(store: store, keyStore: keyStore, indexStore: indexStore, keyringStore: keyringStore)
        player = EncryptedAudioPlayer()
        lock = AppLock()
        refreshKeyState()
        engine.onRecordingSaved = { [weak self] _ in
            Task { await self?.refreshLibrary() }
        }
        engine.onStateChange = { [weak self] state in
            guard let self else { return }
            self.liveActivity.engineDidChange(state: state, recordedSeconds: self.engine.capturedSeconds)
            RecorderStatePublisher.publish(state: state, recordedSeconds: self.engine.capturedSeconds)
        }
        RecorderStatePublisher.publish(state: engine.state, recordedSeconds: 0)
    }

    // MARK: - Library access

    /// Authentication is needed while any library key that requires it still exists: the Face ID
    /// key, or the original always-protected key of earlier builds (until it has been migrated).
    private(set) var libraryNeedsAuthentication = false

    private func refreshKeyState() {
        faceIDEnabled = keyStore.activeSlot() == .protected
        libraryNeedsAuthentication = keyStore.existingSlots().contains(where: keyStore.requiresUserPresence)
    }

    func refreshLibrary() async {
        guard lock.isUnlocked, let context = lock.context else { return }
        await library.reload(context: context, contextIsAuthenticated: lock.contextIsAuthenticated,
                             excluding: engine.activeRecordingID)
    }

    func unlock() async {
        refreshKeyState()
        await lock.unlock(requiresAuthentication: libraryNeedsAuthentication)
        guard lock.isUnlocked else { return }
        await refreshLibrary()
        await tidyLibraryKeys()
    }

    /// Locks the library (Face ID on only). An active recording keeps running: it needs only the public key.
    func lockNow() {
        player.unload()
        library.clear()
        lock.lock()
    }

    // MARK: - App lifecycle

    func didEnterBackground() {
        backgroundedAt = Date()
        if faceIDEnabled && preferences.autoLock == .immediately { lockNow() }
    }

    func didBecomeActive() async {
        lock.refreshAvailability()
        RecorderStatePublisher.publish(state: engine.state, recordedSeconds: engine.capturedSeconds)
        let away = backgroundedAt.map { Date().timeIntervalSince($0) } ?? 0
        backgroundedAt = nil
        if faceIDEnabled, lock.isUnlocked, away >= preferences.autoLock.seconds {
            lockNow()
        }
        if !lock.isUnlocked { await unlock() }
    }

    /// The iPhone itself was locked: with Face ID on, the library locks too.
    func deviceDidLock() {
        if faceIDEnabled { lockNow() }
    }

    // MARK: - Face ID

    enum FaceIDChangeError: Error {
        case recordingInProgress
        case passcodeRequired
        case cancelled
        case failed
    }

    /// Turns library protection on or off. Recordings stay encrypted either way; this changes only
    /// whether the library key needs Face ID / passcode (see SECURITY.md, "Encryption and app lock").
    func setFaceID(_ enabled: Bool) async throws {
        guard enabled != faceIDEnabled else { return }
        guard !engine.state.isActive else { throw FaceIDChangeError.recordingInProgress }
        lock.refreshAvailability()
        if enabled && lock.availability == .noPasscode { throw FaceIDChangeError.passcodeRequired }
        let reason = enabled ? String(localized: "Turn on Face ID for Sonaro") : String(localized: "Turn off Face ID for Sonaro")
        guard let context = await lock.authenticate(reason: reason) else { throw FaceIDChangeError.cancelled }
        lock.adopt(context, authenticated: true)
        if !library.isReady { await refreshLibrary() }
        do {
            try await changeKey(to: enabled ? .protected : .open, context: context)
        } catch {
            throw FaceIDChangeError.failed
        }
        refreshKeyState()
        await refreshLibrary()
    }

    /// One-time migration and crash recovery after unlocking:
    /// - the original key of earlier builds always required Face ID; that was a default, never the
    ///   user's choice, so it becomes Face ID off (one last authentication was needed to read it);
    /// - keys left behind by an interrupted switch are folded into the keyring and deleted.
    private func tidyLibraryKeys() async {
        guard !engine.state.isActive, library.isReady, let context = lock.context else { return }
        let active = keyStore.activeSlot()
        let slots = keyStore.existingSlots()
        let target: LibraryKeySlot
        if active == .legacy {
            target = .open
        } else if let active, slots.contains(where: { $0 != active }), lock.contextIsAuthenticated || active == .open {
            target = active
        } else {
            return
        }
        do {
            try await changeKey(to: target, context: context)
            refreshKeyState()
            await refreshLibrary()
        } catch {
            // Nothing was deleted; the next unlock tries again.
        }
    }

    private func changeKey(to target: LibraryKeySlot, context: LAContext) async throws {
        isChangingKey = true
        defer { isChangingKey = false }
        try await library.switchKey(to: target, context: context)
    }

    // MARK: - Recording

    /// `nil` records in the default mode from Settings.
    func startRecording(mode: RecordingMode? = nil) async {
        // Never wrap a new recording to a key that is about to be replaced.
        while isChangingKey { try? await Task.sleep(for: .milliseconds(50)) }
        player.releaseSessionForRecording()
        await engine.start(mode: mode ?? preferences.defaultMode)
    }
}
