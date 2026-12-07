import Foundation

// Messages between Sonaro on Apple Watch and Sonaro on iPhone (1.0 (11)), over WatchConnectivity
// only: no server, no account, no Sonaro network code. Compiled into the iPhone app and the watch app.
//
// Rules (owner's requirements):
// - Recording commands are immediate and short-lived. The watch sends them only with
//   `WCSession.sendMessage` (delivered now or not at all), never with the queued transfers, and each
//   carries an expiry a few seconds ahead. The iPhone refuses an expired command and a command it has
//   already handled (by ID), so nothing can start a recording hours later or twice.
// - The watch shows "Recording on iPhone" only after the iPhone replied that real samples arrived.
// - Messages carry no names, audio, keys or anything from the library. Status is phase + seconds.
//
// Transport: Apple's WatchConnectivity uses Bluetooth or Wi-Fi between the paired devices and Apple
// may relay it through its own services (for example for a cellular watch away from the iPhone).
// Sonaro cannot force a purely local path, so it never claims one (docs/WATCH.md). Recordings sent
// to the iPhone stay encrypted with Sonaro's own keys regardless of the transport.

enum WatchLink {
    /// How long a recording command is valid after the watch created it.
    static let commandLifetime: TimeInterval = 8
    /// Clock difference tolerated between the two devices.
    static let clockTolerance: TimeInterval = 5
    /// A status older than this is shown as unknown, never as the live state.
    static let statusFreshness: TimeInterval = 6

    enum Action: String, Codable, Sendable, CaseIterable {
        case start
        case stop
        case marker
        case status
    }

    /// Recorder state of one device as it really is (phase from the engine, seconds of real audio).
    struct Status: Codable, Equatable, Sendable {
        enum Phase: String, Codable, Sendable {
            case idle
            case starting
            case recording
            case paused
            case interrupted
            case saving
        }

        var phase: Phase
        /// Seconds of audio captured so far (pauses excluded).
        var seconds: TimeInterval
        /// When the sender read the state.
        var sentAt: Date

        var isActive: Bool { phase != .idle }

        /// True while the status may be shown as the current state.
        func isFresh(now: Date = Date()) -> Bool {
            abs(now.timeIntervalSince(sentAt)) <= WatchLink.statusFreshness
        }

        /// Seconds to show now: advanced since `sentAt` only while recording.
        func displaySeconds(now: Date = Date()) -> TimeInterval {
            phase == .recording ? seconds + max(0, now.timeIntervalSince(sentAt)) : seconds
        }
    }

    struct Command: Codable, Equatable, Sendable {
        var id: UUID
        var action: Action
        var issuedAt: Date
        var expiresAt: Date

        init(action: Action, now: Date = Date()) {
            id = UUID()
            self.action = action
            issuedAt = now
            expiresAt = now.addingTimeInterval(WatchLink.commandLifetime)
        }

        enum Validity: Equatable {
            case valid
            case expired
            /// Issued "in the future": the clocks disagree too much to trust the expiry.
            case clockMismatch
        }

        func validity(now: Date = Date()) -> Validity {
            if issuedAt.timeIntervalSince(now) > WatchLink.clockTolerance { return .clockMismatch }
            if now > expiresAt.addingTimeInterval(WatchLink.clockTolerance) { return .expired }
            return .valid
        }
    }

    enum Outcome: String, Codable, Sendable {
        /// Recording, and real samples arrived.
        case recording
        case alreadyRecording
        case saved
        case notRecording
        case flagAdded
        case status
        /// The command was too old (or a repeat) and was ignored.
        case expired
        case duplicate
        /// iOS refused to start the microphone (for example Sonaro is not in front and iOS does not
        /// allow a background start from the watch), or the start failed. `message` says why.
        case failed
    }

    struct Reply: Codable, Equatable, Sendable {
        var commandID: UUID
        var outcome: Outcome
        var status: Status
        /// Short, already localized explanation for `failed`.
        var message: String?
    }

    // MARK: - Dictionary form (WatchConnectivity messages are property lists)

    private static let payloadKey = "sonaro.v1"

    static func encode<T: Encodable>(_ value: T) -> [String: Any] {
        guard let data = try? JSONEncoder().encode(value) else { return [:] }
        return [payloadKey: data]
    }

    static func decode<T: Decodable>(_ type: T.Type, from message: [String: Any]) -> T? {
        guard let data = message[payloadKey] as? Data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

/// Remembers the IDs of recent commands so a repeated delivery is never executed twice.
struct WatchCommandLedger: Sendable {
    private var recent: [UUID] = []
    private let capacity: Int

    init(capacity: Int = 64) {
        self.capacity = capacity
    }

    /// True the first time an ID is seen.
    mutating func admit(_ id: UUID) -> Bool {
        guard !recent.contains(id) else { return false }
        recent.append(id)
        if recent.count > capacity { recent.removeFirst(recent.count - capacity) }
        return true
    }
}
