import AVFAudio
import Foundation
import Observation
import WidgetKit

/// Composition root of the Apple Watch app: one engine (the iPhone's, unchanged), one library, one
/// player, the link to the iPhone. Independent of any view: closing a screen never stops a recording.
@MainActor
@Observable
final class WatchServices {
    static let shared = WatchServices()

    let engine: ProfessionalAudioEngine
    let library: WatchLibrary
    let player = EncryptedAudioPlayer()
    let phone: WatchPhoneLink
    @ObservationIgnored let store: RecordingStore
    @ObservationIgnored let keyStore: LibraryKeyStore

    /// Shown briefly after an action that has no screen of its own (flag added, moved to iPhone…).
    var notice: LocalizedStringResource?
    /// A recording problem the person must see.
    var failure: LocalizedStringResource?

    private init() {
        let store: RecordingStore
        let indexStore: LibraryIndexStore
        do {
            store = try RecordingStore.live()
            indexStore = try LibraryIndexStore.live()
        } catch {
            // The app sandbox could not be created: continuing could lose recordings.
            fatalError("Recording storage unavailable: \(error)")
        }
        self.store = store
        // Secure Enclave key on the watch (software key only where the hardware has none).
        let keyStore = LibraryKeyStore(service: "com.sonaro.recorder.watch.keys")
        self.keyStore = keyStore
        engine = ProfessionalAudioEngine(store: store, keyStore: keyStore)
        library = WatchLibrary(store: store, keyStore: keyStore, indexStore: indexStore)
        phone = WatchPhoneLink()
        engine.onRecordingSaved = { [weak self] _ in
            Task { await self?.library.reload(excluding: nil) }
        }
        engine.onStateChange = { [weak self] state in
            if case .failed(let failure) = state { self?.failure = failure.message }
            self?.publishState()
        }
        engine.onFirstSamples = { [weak self] in self?.publishState() }
        WatchIntentRouter.start = { command in try await WatchServices.shared.startRecording(command: command) }
        WatchIntentRouter.stop = { command in await WatchServices.shared.stopRecording(command: command) }
        WatchIntentRouter.isRecording = { WatchServices.shared.engine.state.isActive }
        phone.onReceipt = { [weak self] receipt in self?.library.confirmTransfer(receipt) }
        phone.activate()
        publishState()
        let keys = keyStore
        Task.detached(priority: .utility) { _ = try? keys.publicKey() } // first start does not wait for the Keychain
    }

    // MARK: - Recording on Apple Watch

    /// Returns true once real samples arrived, false if a recording was already running; throws a
    /// short, visible error otherwise (never a silent failure, never success before audio).
    func startRecording(command: String) async throws -> Bool {
        guard !engine.state.isActive else { return false }
        if AVAudioApplication.shared.recordPermission == .denied {
            throw WatchIntentError(localizedStringResource: "Sonaro has no microphone access. Allow it in the Watch app on iPhone › Privacy › Microphone.")
        }
        let origin = ContinuousClock.now
        player.releaseSessionForRecording()
        await engine.start(mode: .maximumQuality, origin: origin)
        if case .failed(let failure) = engine.state {
            engine.acknowledgeFailure()
            self.failure = nil
            throw WatchIntentError(localizedStringResource: failure.message)
        }
        guard engine.state.isActive else { throw WatchIntentError(localizedStringResource: "Recording could not start.") }
        let deadline = ContinuousClock.now + .seconds(3)
        while !engine.hasAudio {
            if engine.state == .paused { return true }
            guard engine.state.isActive else { throw WatchIntentError(localizedStringResource: "Recording could not start.") }
            if ContinuousClock.now >= deadline {
                await engine.stop()
                throw WatchIntentError(localizedStringResource: "No sound arrived from the microphone. Try again.")
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        RecordingDiagnostics.record(.firstSamples, command: command)
        return true
    }

    /// True when a recording was stopped and saved.
    @discardableResult
    func stopRecording(command: String) async -> Bool {
        guard engine.state == .recording || engine.state == .paused || engine.state == .interrupted else { return false }
        RecordingDiagnostics.record(.stopped, command: command)
        await engine.stop()
        return engine.state == .idle
    }

    /// Record button: one command, safe to tap repeatedly.
    func toggleFromButton() {
        Task {
            if engine.state.isActive {
                await stopRecording(command: "Watch.Button")
            } else {
                do { _ = try await startRecording(command: "Watch.Button") }
                catch let error as WatchIntentError { failure = error.localizedStringResource }
                catch { failure = "Recording could not start." }
            }
        }
    }

    // MARK: - State for complications, Smart Stack and controls (this watch's App Group)

    @ObservationIgnored private var lastPublished: SharedRecorderState?

    /// Publishes the engine's real state. "Recording" only once real samples arrived.
    func publishState() {
        var shared = SharedRecorderState()
        let seconds = engine.capturedSeconds
        switch engine.state {
        case .idle, .failed: shared.phase = .idle
        case .preparing: shared.phase = .starting
        case .recording: shared.phase = engine.hasAudio ? .recording : .starting
        case .paused: shared.phase = .paused
        case .interrupted: shared.phase = .interrupted
        case .finalizing: shared.phase = .saving
        }
        shared.elapsed = seconds
        shared.timerStart = shared.phase == .recording ? Date().addingTimeInterval(-seconds) : nil
        shared.microphoneAllowed = AVAudioApplication.shared.recordPermission == .granted
        guard shared != lastPublished else { return }
        lastPublished = shared
        shared.write()
        WidgetCenter.shared.reloadTimelines(ofKind: WatchWidgetKinds.complication)
        WidgetCenter.shared.reloadTimelines(ofKind: WatchWidgetKinds.smartStack)
        if #available(watchOS 26.0, *) {
            ControlCenter.shared.reloadControls(ofKind: WatchWidgetKinds.controlToggle)
        }
    }
}
