import Foundation
import LocalAuthentication
import Observation
import UIKit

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
    /// The one open (expanded) recording in the lists and its waveform.
    let inline = InlinePlayerController()
    let lock: AppLock
    let keyStore: LibraryKeyStore
    let preferences = AppPreferences()
    /// Lossless copies for the share sheet (temporary, see `AudioExporter`).
    let sharing = RecordingShareController()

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
        // Copies left by an earlier share (the app ended while the sheet was open) are deleted.
        AudioExporter.removeAll()
        // The 1.0 (6) diagnostics file is no longer kept (1.0 (7): unified log only).
        RecordingDiagnostics.removeStoredLog()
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
        sharing.cancel()
        inline.reset(services: self)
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

    /// Shows the Live Activity before a background start (see `RecordingCommands.start`).
    func beginLiveActivityForBackgroundStart() throws {
        try liveActivity.beginStarting()
    }

    /// `nil` records in the default mode from Settings. `command` names the surface that asked
    /// (for the local diagnostics only).
    func startRecording(mode: RecordingMode? = nil, command: String = "RecordButton") async {
        // Never wrap a new recording to a key that is about to be replaced.
        while isChangingKey { try? await Task.sleep(for: .milliseconds(50)) }
        player.releaseSessionForRecording()
        await engine.start(mode: mode ?? preferences.defaultMode)
        let appState = UIApplication.shared.applicationState == .active ? "foreground" : "background"
        switch engine.state {
        case .failed(let failure):
            liveActivity.end()
            RecordingDiagnostics.record(failure.diagnosticStage, command: command, appState: appState,
                                        code: failure.diagnosticCode)
        case .recording:
            RecordingDiagnostics.record(.engineStarted, command: command, appState: appState)
            Task { await confirmFirstSamples(command: command) }
        default:
            break
        }
    }

    /// Notes whether real audio reached the capture ring within two seconds of starting.
    private func confirmFirstSamples(command: String) async {
        for _ in 0..<20 {
            if engine.capturedSeconds > 0 {
                RecordingDiagnostics.record(.firstSamples, command: command)
                return
            }
            guard engine.state.isActive else { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
        if engine.state == .recording { RecordingDiagnostics.record(.noSamples, command: command) }
    }
}
