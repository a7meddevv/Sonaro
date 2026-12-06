import Foundation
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
    /// Opens the library (no app lock; a one-time confirmation only for the Face ID key move).
    let access = LibraryAccess()
    let keyStore: LibraryKeyStore
    let preferences = AppPreferences()
    /// Lossless copies for the share sheet (temporary, see `AudioExporter`).
    let sharing = RecordingShareController()

    /// A Live Activity shows the current recording (required for recording started in the background).
    var isLiveActivityRunning: Bool { liveActivity.isRunning }

    /// The library key is being moved (one-time migration); recording waits for it.
    private(set) var isChangingKey = false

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
        refreshKeyState()
        engine.onRecordingSaved = { [weak self] _ in
            Task { await self?.refreshLibrary() }
        }
        engine.onStateChange = { [weak self] _ in
            self?.publishRecorderState()
        }
        RecorderStatePublisher.publish(state: engine.state, recordedSeconds: 0, hasAudio: false)
    }

    // MARK: - Library access

    /// True only while a library key from the earlier Face ID setting (or the original always-protected
    /// key of the first builds) still exists: then the system must confirm once to move it.
    private(set) var needsKeyMigration = false

    private func refreshKeyState() {
        needsKeyMigration = keyStore.existingSlots().contains(where: keyStore.requiresUserPresence)
    }

    func refreshLibrary() async {
        guard access.isOpen, let context = access.context else { return }
        await library.reload(context: context, contextIsAuthenticated: access.contextIsAuthenticated,
                             excluding: engine.activeRecordingID)
    }

    /// Opens the library at launch, without a prompt. While a key from the earlier Face ID setting
    /// exists, the key-move screen explains first and only its Continue button (`confirmed`) shows
    /// the system prompt.
    func openLibrary(confirmed: Bool = false) async {
        refreshKeyState()
        if needsKeyMigration && !confirmed { return }
        await access.open(authenticate: needsKeyMigration)
        guard access.isOpen else { return }
        await refreshLibrary()
        await migrateLibraryKeys()
    }

    // MARK: - App lifecycle

    func didEnterBackground() {}

    func didBecomeActive() async {
        publishRecorderState()
        if !access.isOpen && !needsKeyMigration { await openLibrary() }
        // A recording that was active during launch postponed the key move; try again now.
        if access.isOpen { await migrateLibraryKeys() }
    }

    // MARK: - Key migration (1.0 (9): Face ID removed)

    /// Moves every recording key to the `open` library key (Secure Enclave, no Face ID) and only then
    /// deletes older library keys:
    /// - the Face ID key (`protected`) of people who turned Face ID on: needs the one-time
    ///   authentication done by `openLibrary`;
    /// - the original key of the first builds (`legacy`);
    /// - keys left behind by an interrupted switch.
    /// `RecordingLibrary.switchKey` collects the keys of all recordings into the keyring sealed to the
    /// new key, verifies the keyring opens with it, and deletes an old key only after that. On any
    /// error nothing is deleted and the next launch tries again (the confirmation is asked again only
    /// if a key that needs it is still there).
    private func migrateLibraryKeys() async {
        guard !engine.state.isActive, !isChangingKey, library.isReady, let context = access.context else { return }
        let slots = keyStore.existingSlots()
        guard slots.contains(where: { $0 != .open }) else { return }
        // A key that needs Face ID can be read only with the authenticated context.
        let readable = slots.filter { !keyStore.requiresUserPresence($0) || access.contextIsAuthenticated }
        guard readable.contains(where: { $0 != .open }) else { return }
        isChangingKey = true
        defer { isChangingKey = false }
        do {
            try await library.switchKey(to: .open, context: context)
            refreshKeyState()
            if !needsKeyMigration { access.finishMigration() }
            await refreshLibrary()
        } catch {
            // Nothing was deleted; the next launch tries again.
        }
    }

    // MARK: - Recording

    /// Mirrors the engine to the Live Activity, widgets and the Record control. "Recording" is shown
    /// only once real samples arrived (until then: "Starting…"), so no surface claims a recording
    /// that has not begun.
    private func publishRecorderState() {
        let seconds = engine.capturedSeconds
        let hasAudio = seconds > 0
        liveActivity.engineDidChange(state: engine.state, recordedSeconds: seconds, hasAudio: hasAudio)
        RecorderStatePublisher.publish(state: engine.state, recordedSeconds: seconds, hasAudio: hasAudio)
    }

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
                publishRecorderState() // "Starting…" becomes "Recording" everywhere
                return
            }
            guard engine.state.isActive else { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
        if engine.state == .recording { RecordingDiagnostics.record(.noSamples, command: command) }
    }
}
