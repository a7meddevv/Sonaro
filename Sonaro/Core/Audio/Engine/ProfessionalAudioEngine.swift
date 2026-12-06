import AVFoundation
import CryptoKit
import Observation

/// The single recording engine of the app. Independent of any view: screens, widgets and intents
/// only send commands. Capture runs on the audio tap thread, encryption/disk on the writer queue,
/// control on the main actor.
@MainActor
@Observable
final class ProfessionalAudioEngine {
    private(set) var state: RecorderState = .idle
    private(set) var activeRecordingID: UUID?
    private(set) var input: InputDescription?
    private(set) var captureFormat: CaptureWriter.Format?
    private(set) var segmentCount = 0
    /// Flags added to the current recording (drives the flag button's confirmation only).
    private(set) var markerCount = 0
    /// True once real samples of the current recording reached the capture ring. The record button
    /// shows stop only from then on, never on the engine's word alone.
    private(set) var hasAudio = false
    var mode: RecordingMode = .maximumQuality

    let monitor = LevelMonitor()
    @ObservationIgnored let clock = CaptureClock()
    @ObservationIgnored var onRecordingSaved: ((UUID) -> Void)?
    /// Called after every state transition (Live Activity, future widget state). Never UI-specific.
    @ObservationIgnored var onStateChange: ((RecorderState) -> Void)?
    /// Called once per recording when its first real samples arrive (state publishing, no polling).
    @ObservationIgnored var onFirstSamples: (() -> Void)?
    /// Stage timings of the current or last start (durations only; see `StartLatency`).
    @ObservationIgnored let startLatency = StartLatency()
    @ObservationIgnored private var engine = AVAudioEngine()
    @ObservationIgnored private var writer: CaptureWriter?
    /// The ring the current tap writes into; its accepted-sample count is the live duration.
    @ObservationIgnored private var ring: SampleRingBuffer?
    @ObservationIgnored private var lastDisplayedSeconds: TimeInterval = 0
    @ObservationIgnored private var tapInstalled = false
    @ObservationIgnored private var resumeAfterInterruption = false
    @ObservationIgnored private var sessionObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var engineObserver: NSObjectProtocol?
    private let store: RecordingStore
    private let keyStore: LibraryKeyStore

    init(store: RecordingStore, keyStore: LibraryKeyStore) {
        self.store = store
        self.keyStore = keyStore
        observeSession()
        observeEngine()
    }

    /// Duration derived from frames actually written to disk (not a UI timer).
    var recordedSeconds: TimeInterval { writer?.recordedSeconds ?? 0 }

    /// Exact duration of audio accepted from the microphone so far, pauses excluded.
    var capturedSeconds: TimeInterval {
        guard let writer, let ring, let format = captureFormat else { return 0 }
        let frames = ring.totalWritten / max(1, format.channelCount)
        return writer.completedSegmentsSeconds + Double(frames) / format.sampleRate
    }

    /// Frames lost in the current recording (shown as a brief warning; never hidden).
    var droppedFrames: Int { writer?.droppedFrames ?? 0 }

    /// Seconds the display may run ahead of the last delivered buffer (bounded, see `CaptureClock`).
    func displayExtrapolation() -> TimeInterval {
        guard state == .recording, let format = captureFormat else { return 0 }
        return clock.extrapolation(sampleRate: format.sampleRate)
    }

    var captureSampleRate: Double { captureFormat?.sampleRate ?? 0 }

    /// Value for the on-screen timer: the captured duration, advanced smoothly between input
    /// callbacks while recording (bounded, see `CaptureClock`), never moving backwards.
    func displaySeconds() -> TimeInterval {
        let exact = capturedSeconds
        guard state == .recording, let format = captureFormat else {
            lastDisplayedSeconds = exact
            return exact
        }
        let value = max(lastDisplayedSeconds, exact + clock.extrapolation(sampleRate: format.sampleRate))
        lastDisplayedSeconds = value
        return value
    }

    // MARK: - Commands (safe to call repeatedly from any UI surface)

    func toggle() async {
        if state.isActive { await stop() } else { await start() }
    }

    /// `origin`: when the command arrived (button tap, intent), for the latency measurements.
    func start(mode requestedMode: RecordingMode? = nil, origin: ContinuousClock.Instant = .now) async {
        guard state.canTransition(to: .preparing) else { return }
        startLatency.begin(at: origin)
        guard transition(to: .preparing) else { return }
        if let requestedMode { mode = requestedMode }
        do {
            guard await Self.requestPermission() else { throw EngineFailure.microphonePermissionDenied }
            startLatency.mark(.permission)

            let description: InputDescription
            do { description = try AudioSessionConfigurator.activateForRecording(mode: mode) }
            catch { throw EngineFailure.audioSession(RecordingDiagnostics.code(for: error)) }
            startLatency.mark(.session)

            let publicKey: P256.KeyAgreement.PublicKey
            do { publicKey = try keyStore.publicKey() }
            catch { throw EngineFailure.keyUnavailable(RecordingDiagnostics.code(for: error)) }
            startLatency.mark(.key)

            let hardwareFormat = engine.inputNode.outputFormat(forBus: 0)
            guard hardwareFormat.sampleRate > 0, hardwareFormat.channelCount > 0 else {
                throw EngineFailure.noInputAvailable
            }
            let format = CaptureWriter.Format(sampleRate: hardwareFormat.sampleRate,
                                              channelCount: Int(hardwareFormat.channelCount))
            let id = UUID()
            let now = Date()
            let metadata = RecordingMetadata(createdAt: now, name: Self.defaultName(for: now), mode: mode,
                                             inputName: description.portName, inputPortType: description.portType)
            let newWriter: CaptureWriter
            do {
                newWriter = try CaptureWriter(recordingID: id, store: store, publicKey: publicKey,
                                              format: format, metadata: metadata)
            } catch {
                try? store.delete(id)
                throw EngineFailure.storage(RecordingDiagnostics.code(for: error))
            }
            startLatency.mark(.writer)
            newWriter.onFailure = { [weak self] error in
                Task { @MainActor in self?.handleWriteFailure(error) }
            }

            monitor.reset()
            clock.reset()
            lastDisplayedSeconds = 0
            installTap(format: hardwareFormat, ring: newWriter.currentRing)
            engine.prepare()
            do {
                try engine.start()
            } catch {
                removeTap()
                await Self.finish(newWriter)
                try? store.delete(id) // nothing was captured
                throw EngineFailure.audioEngine(RecordingDiagnostics.code(for: error))
            }
            newWriter.start()
            startLatency.mark(.engine)

            writer = newWriter
            activeRecordingID = id
            input = description
            captureFormat = format
            segmentCount = 1
            markerCount = 0
            hasAudio = false
            transition(to: .recording)
            watchForFirstSamples()
        } catch let failure as EngineFailure {
            startLatency.cancel()
            AudioSessionConfigurator.deactivate()
            transition(to: .failed(failure))
        } catch {
            startLatency.cancel()
            AudioSessionConfigurator.deactivate()
            transition(to: .failed(.audioEngine(RecordingDiagnostics.code(for: error))))
        }
    }

    func pause() {
        guard state == .recording, transition(to: .paused) else { return }
        engine.pause()
        clock.reset()
        writer?.record(.paused)
    }

    func resume() {
        guard state == .paused || state == .interrupted else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            if !tapInstalled { reconfigureInput(reason: .routeChanged) }
            guard tapInstalled else { return } // still no input; stay paused/interrupted
            engine.prepare()
            try engine.start()
        } catch {
            return // remain in the current state; the user can retry or stop (audio so far is safe)
        }
        writer?.record(.resumed)
        transition(to: .recording)
    }

    func stop() async {
        guard state == .recording || state == .paused || state == .interrupted,
              transition(to: .finalizing) else { return }
        engine.stop()
        removeTap()
        let id = activeRecordingID
        if let writer { await Self.finish(writer) }
        clearActiveRecording()
        AudioSessionConfigurator.deactivate()
        transition(to: .idle)
        if let id {
            store.upgradeProtection(id)
            onRecordingSaved?(id)
        }
    }

    /// Flags the current moment of the recording. The writer stores it as an encrypted `.marker`
    /// event at the number of frames captured so far (pauses excluded), on its own queue: the audio
    /// tap, the timer and the waveform are not touched.
    func addMarker() {
        guard state == .recording || state == .paused else { return }
        writer?.record(.marker)
        markerCount += 1
    }

    func acknowledgeFailure() {
        if case .failed = state { transition(to: .idle) }
    }

    // MARK: - Tap

    private func installTap(format: AVAudioFormat, ring: SampleRingBuffer) {
        removeTap()
        self.ring = ring
        clock.reset()
        // 50 ms per waveform bar, whatever the hardware buffer size.
        let barFrames = Self.barFrames(sampleRate: format.sampleRate)
        #if DEBUG
        let synthetic = DebugSyntheticMeter.isRequested ? DebugSyntheticMeter(sampleRate: format.sampleRate) : nil
        #else
        let synthetic: Void? = nil
        #endif
        engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: format,
                                    block: Self.makeTapBlock(ring: ring, monitor: monitor, clock: clock, barFrames: barFrames,
                                                             synthetic: synthetic))
        tapInstalled = true
    }

    /// Frames per live waveform bar: 50 ms (20 bars a second), so the strip scrolls at a calm pace.
    nonisolated static func barFrames(sampleRate: Double) -> Int {
        max(64, Int(sampleRate / 20))
    }

    #if DEBUG
    typealias SyntheticMeter = DebugSyntheticMeter
    #else
    /// Release builds have no synthetic meter; the parameter is always nil.
    typealias SyntheticMeter = Void
    #endif

    private func removeTap() {
        if tapInstalled { engine.inputNode.removeTap(onBus: 0) }
        tapInstalled = false
    }

    /// Built outside the main actor so the block carries no actor isolation onto the audio thread.
    /// It only copies samples and updates meters: no allocation, disk, crypto or UI work.
    nonisolated private static func makeTapBlock(ring: SampleRingBuffer, monitor: LevelMonitor, clock: CaptureClock,
                                                 barFrames: Int, synthetic: SyntheticMeter?) -> AVAudioNodeTapBlock {
        { buffer, when in
            let frames = Int(buffer.frameLength)
            guard frames > 0, let data = buffer.floatChannelData else { return }
            let channels = Int(buffer.format.channelCount)
            guard channels == ring.channelCount else {
                ring.reportDrop(frames: frames) // never silently lose audio
                return
            }
            let accepted: Bool
            if buffer.format.isInterleaved {
                accepted = ring.write(interleaved: data[0], frames: frames)
            } else {
                accepted = ring.write(channels: data, frames: frames)
            }
            #if DEBUG
            if let synthetic {
                // UI tests only: the silent Simulator input is metered as a generated tone.
                synthetic.meter(into: monitor, frames: frames, barFrames: barFrames)
                if accepted { clock.didCapture(frames: frames, at: when) }
                return
            }
            #endif
            if buffer.format.isInterleaved {
                monitor.process(interleaved: data[0], channelCount: channels, frames: frames, barFrames: barFrames)
            } else {
                monitor.process(channels: data, channelCount: channels, frames: frames, barFrames: barFrames)
            }
            if accepted { clock.didCapture(frames: frames, at: when) }
        }
    }

    // MARK: - System events

    private func observeSession() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        sessionObservers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: session,
                                                   queue: .main) { [weak self] note in
            let info = note.userInfo
            MainActor.assumeIsolated { self?.handleInterruption(info) }
        })
        sessionObservers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
                                                   object: session, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleMediaServicesReset() }
        })
        sessionObservers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session,
                                                   queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state.isActive else { return }
                self.input = AudioSessionConfigurator.describe()
            }
        })
    }

    private func observeEngine() {
        if let engineObserver { NotificationCenter.default.removeObserver(engineObserver) }
        engineObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                                object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleConfigurationChange() }
        }
    }

    private func handleInterruption(_ info: [AnyHashable: Any]?) {
        guard let raw = info?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            guard state == .recording || state == .paused else { return }
            resumeAfterInterruption = state == .recording
            writer?.record(.interruptionBegan)
            transition(to: .interrupted)
        case .ended:
            guard state == .interrupted else { return }
            writer?.record(.interruptionEnded)
            let options = AVAudioSession.InterruptionOptions(rawValue: info?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            if options.contains(.shouldResume), resumeAfterInterruption { resume() }
        @unknown default:
            break
        }
    }

    /// The input format or route changed (mic plugged/unplugged, sample rate change). The engine has
    /// stopped. Continue in a new segment if the format differs; log the change either way.
    private func handleConfigurationChange() {
        guard writer != nil, state == .recording || state == .paused || state == .interrupted else { return }
        reconfigureInput(reason: .routeChanged)
        if state == .recording {
            do {
                guard tapInstalled else { throw EngineFailure.noInputAvailable }
                engine.prepare()
                try engine.start()
            } catch {
                transition(to: .interrupted)
            }
        }
    }

    private func handleMediaServicesReset() {
        engine = AVAudioEngine()
        tapInstalled = false
        observeEngine()
        guard writer != nil, state == .recording || state == .paused || state == .interrupted else { return }
        let wasRecording = state == .recording
        do {
            input = try AudioSessionConfigurator.activateForRecording(mode: mode)
        } catch {
            if wasRecording { transition(to: .interrupted) }
            return
        }
        reconfigureInput(reason: .mediaServicesReset)
        if wasRecording {
            do {
                guard tapInstalled else { throw EngineFailure.noInputAvailable }
                engine.prepare()
                try engine.start()
            } catch {
                transition(to: .interrupted)
            }
        }
    }

    private func reconfigureInput(reason: RecordingEvent.Kind) {
        guard let writer else { return }
        removeTap()
        let hardwareFormat = engine.inputNode.outputFormat(forBus: 0)
        let description = AudioSessionConfigurator.describe()
        input = description
        guard hardwareFormat.sampleRate > 0, hardwareFormat.channelCount > 0 else {
            writer.record(reason, detail: String(localized: "No input available"))
            return
        }
        let format = CaptureWriter.Format(sampleRate: hardwareFormat.sampleRate,
                                          channelCount: Int(hardwareFormat.channelCount))
        if format != captureFormat { segmentCount += 1 }
        let ring = writer.rollSegment(to: format, reason: reason, detail: description.portName)
        captureFormat = format
        installTap(format: hardwareFormat, ring: ring)
    }

    private func handleWriteFailure(_ error: Error) {
        guard state.isActive, let writer else { return }
        engine.stop()
        removeTap()
        let id = activeRecordingID
        transition(to: .failed(.storage(RecordingDiagnostics.code(for: error))))
        Task {
            await Self.finish(writer)
            clearActiveRecording()
            AudioSessionConfigurator.deactivate()
            if let id { onRecordingSaved?(id) }
        }
    }

    // MARK: - Helpers

    @discardableResult
    private func transition(to next: RecorderState) -> Bool {
        guard state.canTransition(to: next) else { return false }
        state = next
        onStateChange?(next)
        return true
    }

    /// Confirms the recording from real audio: first samples in the capture ring (then "Recording"
    /// shows everywhere), then the first audio encrypted on disk (latency only). A short 5 ms poll
    /// on the main actor, never on the capture thread.
    private func watchForFirstSamples() {
        Task { @MainActor [weak self] in
            while true {
                guard let self, self.state.isActive else { self?.startLatency.cancel(); return }
                if !self.hasAudio, self.capturedSeconds > 0 {
                    self.hasAudio = true
                    self.startLatency.mark(.firstSamples)
                    self.onFirstSamples?()
                }
                if self.hasAudio, self.recordedSeconds > 0 {
                    self.startLatency.mark(.persisted)
                    return
                }
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
    }

    private func clearActiveRecording() {
        hasAudio = false
        writer = nil
        ring = nil
        clock.reset()
        activeRecordingID = nil
        captureFormat = nil
        resumeAfterInterruption = false
    }

    private static func finish(_ writer: CaptureWriter) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finish { continuation.resume() }
        }
    }

    private static func requestPermission() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .denied: return false
        case .undetermined: return await AVAudioApplication.requestRecordPermission()
        @unknown default: return false
        }
    }

    static func defaultName(for date: Date) -> String {
        let stamp = date.formatted(date: .abbreviated, time: .shortened)
        return String(localized: "Recording \(stamp)")
    }
}
