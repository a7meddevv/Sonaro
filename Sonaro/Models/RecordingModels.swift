import Foundation

/// Stored encrypted as the first chunk of segment 0.
struct RecordingMetadata: Codable, Equatable, Sendable {
    var createdAt: Date
    var name: String
    var mode: RecordingMode
    var inputName: String
    var inputPortType: String
}

/// Stored encrypted as the last chunk of every cleanly closed segment.
struct SegmentFinal: Codable, Equatable, Sendable {
    var segmentFrames: UInt64
    var chunkCount: UInt64
    var endedAt: Date
    /// True only for the last segment of a recording the user stopped normally.
    var recordingComplete: Bool
}

/// Something that happened during a recording. Nothing is hidden from the user.
struct RecordingEvent: Codable, Equatable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable {
        case marker
        case paused
        case resumed
        case interruptionBegan
        case interruptionEnded
        case routeChanged
        case droppedFrames
        case mediaServicesReset
        case writeFailure
    }

    var id = UUID()
    var kind: Kind
    /// Position on the recording timeline, in frames of the segment the event is stored in.
    var frame: UInt64
    var date: Date
    var droppedFrames: UInt64?
    var detail: String?
}

enum RecordingMode: String, Codable, CaseIterable, Sendable, Identifiable {
    /// Best real configuration, default session mode, no optional processing.
    case maximumQuality
    /// Measurement session mode: minimal system processing.
    case studioPure

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .maximumQuality: "Maximum Quality"
        case .studioPure: "Studio Pure"
        }
    }

    var explanation: LocalizedStringResource {
        switch self {
        case .maximumQuality: "Best available format from the current microphone. Recommended."
        case .studioPure: "Minimal system processing. Some iPhones use a single microphone in this mode."
        }
    }
}

enum RecordingIntegrity: Equatable, Sendable {
    /// Stopped normally; every segment closed.
    case complete
    /// App or device stopped unexpectedly; valid audio up to the last written chunk is available.
    case recovered
    /// Header or key could not be read.
    case unreadable
}

/// An event placed on the playback timeline (seconds from the start of the recording).
struct TimelineEvent: Identifiable, Equatable, Sendable {
    var event: RecordingEvent
    var seconds: TimeInterval
    var id: UUID { event.id }
}

struct RecordingSummary: Identifiable, Equatable, Sendable {
    var id: UUID
    var metadata: RecordingMetadata
    var duration: TimeInterval
    var sampleRate: Double
    var channelCount: Int
    var segmentCount: Int
    var sizeBytes: Int64
    var integrity: RecordingIntegrity
    var events: [TimelineEvent]
    /// Description of structural damage found while scanning, if any.
    var damageNote: String?
}
