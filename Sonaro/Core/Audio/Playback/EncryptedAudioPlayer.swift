import AVFoundation
import Observation
import Synchronization

/// Builds the playback graph: player → (time-pitch) → main mixer → output.
/// Separate from the player so tests can render the exact same graph offline.
enum PlaybackGraph {
    struct Nodes {
        let player: AVAudioPlayerNode
        #if os(watchOS)
        // watchOS has no time-pitch unit: the watch plays at 1× only.
        var timePitch: AVAudioNode? { nil }
        #else
        let timePitch: AVAudioUnitTimePitch?
        #endif
    }

    /// Must be called after the playback session is active: the main mixer connects to the output
    /// node using the output hardware format of that moment.
    static func build(on engine: AVAudioEngine, format: AVAudioFormat, rate: Float) -> Nodes {
        let player = AVAudioPlayerNode()
        engine.attach(player)
        #if os(watchOS)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        return Nodes(player: player)
        #else
        // Time-pitch is used for speed changes on mono/stereo only; at 1× it is bypassed so the
        // decoded samples reach the mixer untouched.
        if format.channelCount <= 2 {
            let timePitch = AVAudioUnitTimePitch()
            timePitch.rate = rate
            timePitch.bypass = rate == 1
            engine.attach(timePitch)
            engine.connect(player, to: timePitch, format: format)
            engine.connect(timePitch, to: engine.mainMixerNode, format: format)
            return Nodes(player: player, timePitch: timePitch)
        }
        engine.connect(player, to: engine.mainMixerNode, format: format)
        return Nodes(player: player, timePitch: nil)
        #endif
    }
}

/// Plays an encrypted recording by decrypting chunks just ahead of the playhead.
/// No decrypted audio is ever written to disk. The original is never modified (speed is a render effect).
///
/// The audio graph is created only when playback starts, after the session has been switched to
/// `.playback`, and is rebuilt after any route or configuration change. Building it earlier — while
/// the session was still in the record-only category left by a recording — connected the mixer to an
/// output without a valid format, which is how playback failed on iPhone after recording.
@MainActor
@Observable
final class EncryptedAudioPlayer {
    private(set) var loadedID: UUID?
    private(set) var isPlaying = false
    private(set) var duration: TimeInterval = 0
    private(set) var failure: String?
    var rate: Float = 1 {
        didSet {
            #if !os(watchOS)
            nodes?.timePitch?.rate = rate
            nodes?.timePitch?.bypass = rate == 1
            #endif
        }
    }

    /// Speed changes need the time-pitch unit, which is used for mono and stereo only.
    var supportsRateChange: Bool {
        #if os(watchOS)
        false
        #else
        (source?.segments.first?.format.channelCount ?? 1) <= 2
        #endif
    }

    static let rates: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]

    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var nodes: PlaybackGraph.Nodes?
    @ObservationIgnored private var source: PlaybackSource?
    @ObservationIgnored private var feeder: PlaybackFeeder?
    @ObservationIgnored private var outputFormat: AVAudioFormat?
    @ObservationIgnored private var baseSeconds: TimeInterval = 0
    /// Observed: a seek or skip while paused must move the shown position at once.
    private var pausedSeconds: TimeInterval = 0
    @ObservationIgnored private var ownsSession = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var engineObserver: NSObjectProtocol?

    init() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: session,
                                            queue: .main) { [weak self] note in
            let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue
            MainActor.assumeIsolated { if began { self?.handleRouteLoss() } }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session,
                                            queue: .main) { [weak self] note in
            // Headphones unplugged: pause instead of switching to the speaker (system convention).
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
                .flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            MainActor.assumeIsolated { if reason == .oldDeviceUnavailable { self?.handleRouteLoss() } }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session,
                                            queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleRouteLoss() }
        })
    }

    var currentTime: TimeInterval {
        guard isPlaying, let player = nodes?.player, let nodeTime = player.lastRenderTime,
              let playerTime = player.playerTime(forNodeTime: nodeTime) else {
            return pausedSeconds
        }
        return min(duration, baseSeconds + Double(playerTime.sampleTime) / playerTime.sampleRate)
    }

    /// Prepares a recording. Touches no audio hardware: the graph is built when playback starts.
    func load(_ source: PlaybackSource, id: UUID) {
        unload()
        guard let format = source.segments.first?.format else {
            failure = String(localized: "This recording contains no audio.")
            return
        }
        self.source = source
        outputFormat = format
        loadedID = id
        duration = source.duration
        baseSeconds = 0
        pausedSeconds = 0
        failure = nil
    }

    func togglePlay() {
        isPlaying ? pause() : play()
    }

    func play() {
        guard source != nil, !isPlaying, let format = outputFormat else { return }
        do {
            if !ownsSession {
                try AudioSessionConfigurator.activateForPlayback()
                ownsSession = true
            }
            try startEngineIfNeeded(format: format)
            if pausedSeconds >= duration - 0.05 { pausedSeconds = 0 }
            if feeder == nil { startFeeding(at: pausedSeconds) }
            nodes?.player.play()
            isPlaying = true
            failure = nil
        } catch {
            tearDownGraph()
            failure = String(localized: "Playback could not start.")
        }
    }

    func pause() {
        guard isPlaying else { return }
        pausedSeconds = currentTime
        // Restart from the exact position on resume; keeps time math simple and exact.
        stopFeeding()
        isPlaying = false
    }

    func seek(to seconds: TimeInterval) {
        let target = max(0, min(seconds, duration))
        let wasPlaying = isPlaying
        stopFeeding()
        isPlaying = false
        pausedSeconds = target
        if wasPlaying { play() }
    }

    func skip(by delta: TimeInterval) {
        seek(to: currentTime + delta)
    }

    func unload() {
        stopFeeding()
        tearDownGraph()
        source = nil
        outputFormat = nil
        loadedID = nil
        isPlaying = false
        duration = 0
        pausedSeconds = 0
        if ownsSession {
            AudioSessionConfigurator.deactivate()
            ownsSession = false
        }
    }

    /// Called before recording starts: playback and capture never share the session.
    func releaseSessionForRecording() {
        unload()
    }

    // MARK: - Graph

    /// Ensures a started engine whose graph matches the current output, building it if needed.
    private func startEngineIfNeeded(format: AVAudioFormat) throws {
        if let engine, engine.isRunning { return }
        tearDownGraph()
        let engine = AVAudioEngine()
        nodes = PlaybackGraph.build(on: engine, format: format, rate: rate)
        let output = engine.outputNode.outputFormat(forBus: 0)
        guard output.sampleRate > 0, output.channelCount > 0 else { throw PlaybackError.noOutput }
        engineObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                                object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleRouteLoss() }
        }
        self.engine = engine
        engine.prepare()
        try engine.start()
    }

    private func tearDownGraph() {
        if let engineObserver { NotificationCenter.default.removeObserver(engineObserver) }
        engineObserver = nil
        if let engine {
            engine.stop()
            if let nodes {
                engine.detach(nodes.player)
                if let timePitch = nodes.timePitch { engine.detach(timePitch) }
            }
        }
        engine = nil
        nodes = nil
    }

    /// The output changed under us (call, unplugged headphones, configuration change): keep the
    /// position, drop the graph, and rebuild it on the next play.
    private func handleRouteLoss() {
        if isPlaying { pause() }
        tearDownGraph()
    }

    enum PlaybackError: Error { case noOutput }

    // MARK: - Feeding

    private func startFeeding(at seconds: TimeInterval) {
        guard let source, let outputFormat, let player = nodes?.player else { return }
        baseSeconds = seconds
        let feeder = PlaybackFeeder(source: source, node: player, outputFormat: outputFormat, start: seconds)
        feeder.onFinished = { [weak self, weak feeder] in
            Task { @MainActor in
                guard let feeder else { return }
                self?.didFinish(feeder)
            }
        }
        feeder.onError = { [weak self] message in
            Task { @MainActor in
                self?.failure = message
                self?.pause()
            }
        }
        self.feeder = feeder
        feeder.start()
    }

    private func stopFeeding() {
        feeder?.cancel()
        nodes?.player.stop() // releases scheduled buffers so the feeder can exit
        feeder = nil
    }

    private func didFinish(_ finished: PlaybackFeeder) {
        guard feeder === finished else { return }
        stopFeeding()
        isPlaying = false
        pausedSeconds = 0
    }
}

/// Decrypts ahead of the player on its own queue, keeping a few buffers scheduled.
final class PlaybackFeeder: @unchecked Sendable {
    var onFinished: (@Sendable () -> Void)?
    var onError: (@Sendable (String) -> Void)?

    private let source: PlaybackSource
    private let node: AVAudioPlayerNode
    private let outputFormat: AVAudioFormat
    private let startSeconds: TimeInterval
    private let queue = DispatchQueue(label: "com.sonaro.playback-feeder", qos: .userInitiated)
    private let slotFreed = DispatchSemaphore(value: 0)
    private let outstanding = Atomic<Int>(0)
    private let cancelled = Atomic<Bool>(false)
    private static let maxOutstanding = 4

    init(source: PlaybackSource, node: AVAudioPlayerNode, outputFormat: AVAudioFormat, start: TimeInterval) {
        self.source = source
        self.node = node
        self.outputFormat = outputFormat
        self.startSeconds = start
    }

    func start() {
        queue.async { [self] in run() }
    }

    func cancel() {
        cancelled.store(true, ordering: .releasing)
        slotFreed.signal()
    }

    private var isCancelled: Bool { cancelled.load(ordering: .acquiring) }

    private func run() {
        var (segmentIndex, chunkIndex, frameOffset) = source.locate(startSeconds)
        var converter: AVAudioConverter?
        let lastSegment = source.segments.count - 1

        while segmentIndex <= lastSegment {
            let segment = source.segments[segmentIndex]
            while chunkIndex < segment.audio.count {
                while outstanding.load(ordering: .acquiring) >= Self.maxOutstanding {
                    _ = slotFreed.wait(timeout: .now() + .milliseconds(250))
                    if isCancelled { return }
                }
                if isCancelled { return }

                var buffer: AVAudioPCMBuffer
                do {
                    buffer = try source.buffer(segment: segmentIndex, chunk: chunkIndex)
                } catch {
                    onError?(String(localized: "Part of this recording failed its integrity check. Playback stopped there."))
                    return
                }
                if frameOffset > 0 {
                    guard let sliced = Self.slice(buffer, from: frameOffset) else { chunkIndex += 1; frameOffset = 0; continue }
                    buffer = sliced
                    frameOffset = 0
                }
                if !buffer.format.isEqual(outputFormat) {
                    if converter == nil || !(converter!.inputFormat.isEqual(buffer.format)) {
                        converter = AVAudioConverter(from: buffer.format, to: outputFormat)
                    }
                    guard let converter, let converted = Self.convert(buffer, with: converter) else {
                        onError?(String(localized: "Playback could not start."))
                        return
                    }
                    buffer = converted
                }

                let isLast = segmentIndex == lastSegment && chunkIndex == segment.audio.count - 1
                outstanding.wrappingAdd(1, ordering: .acquiringAndReleasing)
                node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                    guard let self else { return }
                    self.outstanding.wrappingSubtract(1, ordering: .acquiringAndReleasing)
                    self.slotFreed.signal()
                    if isLast, !self.isCancelled { self.onFinished?() }
                }
                chunkIndex += 1
            }
            segmentIndex += 1
            chunkIndex = 0
        }
    }

    private static func slice(_ buffer: AVAudioPCMBuffer, from offset: Int) -> AVAudioPCMBuffer? {
        let remaining = Int(buffer.frameLength) - offset
        guard remaining > 0, let out = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: AVAudioFrameCount(remaining)),
              let src = buffer.floatChannelData, let dst = out.floatChannelData else { return nil }
        out.frameLength = AVAudioFrameCount(remaining)
        for c in 0..<Int(buffer.format.channelCount) {
            dst[c].update(from: src[c] + offset, count: remaining)
        }
        return out
    }

    private static func convert(_ input: AVAudioPCMBuffer, with converter: AVAudioConverter) -> AVAudioPCMBuffer? {
        let ratio = converter.outputFormat.sampleRate / converter.inputFormat.sampleRate
        let capacity = AVAudioFrameCount(Double(input.frameLength) * ratio) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity) else { return nil }
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return input
        }
        return status == .error ? nil : output
    }
}
