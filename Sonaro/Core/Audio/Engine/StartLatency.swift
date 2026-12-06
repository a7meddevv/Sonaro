import Foundation
import os

/// Measures how long a recording takes to start, stage by stage, from the start command to the first
/// audio that is safely on disk. Only durations are recorded: no names, paths, levels or audio. The
/// values go to the unified log and to Instruments (signposts, subsystem `com.sonaro.recorder`,
/// category `StartLatency`) and are never written to a file or shown on screen.
///
/// Stage times are milliseconds since the command reached the engine's owner (`AppServices`).
/// "First samples" and "persisted" are seen by a 5 ms poll on the main actor, so they can read up to
/// about 5 ms late. Simulator values say nothing about an iPhone (see docs/PERFORMANCE.md).
@MainActor
final class StartLatency {
    enum Stage: String, CaseIterable, Sendable {
        /// Microphone permission known (no prompt) or answered.
        case permission
        /// Audio session configured and active.
        case session
        /// Library public key ready (cached in memory after the first use; public, not secret).
        case key
        /// Encrypted recording container created (key wrapped, header written).
        case writer
        /// `AVAudioEngine` running with the input tap installed.
        case engine
        /// First real samples reached the capture ring: the moment Sonaro shows "Recording".
        case firstSamples
        /// First audio encrypted and written to disk.
        case persisted
    }

    private static let log = Logger(subsystem: "com.sonaro.recorder", category: "StartLatency")
    private static let signposter = OSSignposter(subsystem: "com.sonaro.recorder", category: "StartLatency")

    private var origin: ContinuousClock.Instant?
    private var interval: OSSignpostIntervalState?
    private(set) var milliseconds: [Stage: Double] = [:]
    /// The last completed start, for tests and the summary log line.
    private(set) var last: [Stage: Double] = [:]

    func begin(at instant: ContinuousClock.Instant = .now) {
        origin = instant
        milliseconds = [:]
        interval = Self.signposter.beginInterval("RecordingStart")
    }

    func mark(_ stage: Stage) {
        guard let origin, milliseconds[stage] == nil else { return }
        let elapsed = ContinuousClock.now - origin
        let ms = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        milliseconds[stage] = ms
        Self.signposter.emitEvent("Stage", "\(stage.rawValue, privacy: .public)")
        if stage == .persisted { finish() }
    }

    /// Start failed or stopped before audio reached the disk.
    func cancel() {
        if let interval { Self.signposter.endInterval("RecordingStart", interval) }
        interval = nil
        origin = nil
    }

    private func finish() {
        last = milliseconds
        if let interval { Self.signposter.endInterval("RecordingStart", interval) }
        interval = nil
        origin = nil
        let line = Stage.allCases.map { stage in
            "\(stage.rawValue)=\(milliseconds[stage].map { String(format: "%.1f", $0) } ?? "-")"
        }.joined(separator: " ")
        Self.log.info("start ms: \(line, privacy: .public)")
    }

    /// "permission=1.2 session=48.0 …" for the last completed start (tests read it in Debug builds).
    var summary: String {
        Stage.allCases.map { stage in
            "\(stage.rawValue)=\(last[stage].map { String(format: "%.1f", $0) } ?? "-")"
        }.joined(separator: " ")
    }
}
