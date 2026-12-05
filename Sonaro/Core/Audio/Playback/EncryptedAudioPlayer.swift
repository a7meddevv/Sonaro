import AVFoundation
import Observation
import Synchronization

/// Plays an encrypted recording by decrypting chunks just ahead of the playhead.
/// No decrypted audio is ever written to disk. The original is never modified (speed is a render effect).
@MainActor
@Observable
final class EncryptedAudioPlayer {
    private(set) var loadedID: UUID?
    private(set) var isPlaying = false
    private(set) var duration: TimeInterval = 0
    private(set) var failure: String?
    var rate: Float = 1 {
        didSet { timePitch.rate = rate }
    }

    static let rates: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private let node = AVAudioPlayerNode()
    @ObservationIgnored private let timePitch = AVAudioUnitTimePitch()
    @ObservationIgnored private var source: PlaybackSource?
    @ObservationIgnored private var feeder: PlaybackFeeder?
    @ObservationIgnored private var outputFormat: AVAudioFormat?
    @ObservationIgnored private var baseSeconds: TimeInterval = 0
    @ObservationIgnored private var pausedSeconds: TimeInterval = 0
    @ObservationIgnored private var ownsSession = false

    init() {
        engine.attach(node)
        engine.attach(timePitch)
    }

    var currentTime: TimeInterval {
        guard isPlaying, let nodeTime = node.lastRenderTime, let playerTime = node.playerTime(forNodeTime: nodeTime) else {
            return pausedSeconds
        }
        return min(duration, baseSeconds + Double(playerTime.sampleTime) / playerTime.sampleRate)
    }

    func load(_ source: PlaybackSource, id: UUID) {
        unload()
        guard let format = source.segments.first?.format else { return }
        engine.connect(node, to: timePitch, format: format)
        engine.connect(timePitch, to: engine.mainMixerNode, format: format)
        timePitch.rate = rate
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
        guard source != nil, !isPlaying else { return }
        do {
            if !ownsSession {
                try AudioSessionConfigurator.activateForPlayback()
                ownsSession = true
            }
            if !engine.isRunning {
                engine.prepare()
                try engine.start()
            }
        } catch {
            failure = String(localized: "Playback could not start.")
            return
        }
        if pausedSeconds >= duration - 0.05 { pausedSeconds = 0 }
        if feeder == nil { startFeeding(at: pausedSeconds) }
        node.play()
        isPlaying = true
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
        engine.stop()
        if outputFormat != nil {
            engine.disconnectNodeOutput(node)
            engine.disconnectNodeOutput(timePitch)
        }
        source = nil
        outputFormat = nil
        loadedID = nil
        isPlaying = false
        duration = 0
        if ownsSession {
            AudioSessionConfigurator.deactivate()
            ownsSession = false
        }
    }

    /// Called before recording starts: playback and capture never share the session.
    func releaseSessionForRecording() {
        unload()
    }

    // MARK: - Feeding

    private func startFeeding(at seconds: TimeInterval) {
        guard let source, let outputFormat else { return }
        baseSeconds = seconds
        let feeder = PlaybackFeeder(source: source, node: node, outputFormat: outputFormat, start: seconds)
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
        node.stop() // releases scheduled buffers so the feeder can exit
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
