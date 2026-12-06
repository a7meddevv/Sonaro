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
        /// Written by builds before 1.0 (7). Still read (older recordings keep their data), never shown.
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
    /// Default session mode, no optional processing. Raw value kept for stored metadata.
    case maximumQuality
    /// "Unprocessed": measurement session mode, minimal system processing. Raw value kept for stored metadata.
    case studioPure

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .maximumQuality: "Standard"
        case .studioPure: "Unprocessed"
        }
    }

    var explanation: LocalizedStringResource {
        switch self {
        case .maximumQuality: "The usual microphone setup."
        case .studioPure: "Turns off system processing such as automatic gain. Some iPhones use one microphone in this mode."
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
    /// Organisation from the encrypted library index (title, folder, tags, favourite, deleted).
    var info = RecordingUserInfo()
}

// MARK: - Library organisation (stored only inside the encrypted library index)

/// What the user changed about a recording. The audio files are never rewritten for this.
struct RecordingUserInfo: Codable, Equatable, Sendable {
    /// Replaces the name stored in the recording; nil keeps the original.
    var title: String?
    var folderID: UUID?
    var tags: [String] = []
    var isFavorite = false
    /// Set when moved to Recently Deleted; the recording is erased 30 days later.
    var deletedAt: Date?
}

struct RecordingFolder: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var createdAt = Date()
}

struct LibraryIndex: Codable, Equatable, Sendable {
    var entries: [UUID: RecordingUserInfo] = [:]
    var folders: [RecordingFolder] = []

    /// How long a recording stays in Recently Deleted before it is erased.
    static let retention: TimeInterval = 30 * 24 * 60 * 60

    /// Recordings in Recently Deleted whose retention period has ended.
    func expired(now: Date = Date()) -> [UUID] {
        entries.compactMap { id, info in
            guard let deleted = info.deletedAt, now.timeIntervalSince(deleted) >= Self.retention else { return nil }
            return id
        }
    }

    /// Trims, de-duplicates (case-insensitively) and drops empty tags, keeping the user's order.
    static func normalizedTags(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for tag in tags {
            let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }
}

extension RecordingSummary {
    /// The name shown everywhere: the user's title if set, otherwise the one stored in the recording.
    var title: String { info.title ?? metadata.name }
    var isDeleted: Bool { info.deletedAt != nil }

    /// Case- and diacritic-insensitive match on title, tags, folder name and input name.
    func matches(_ query: String, folderName: String?) -> Bool {
        let fields = [title, metadata.inputName] + info.tags + [folderName].compactMap { $0 }
        return fields.contains { $0.localizedStandardContains(query) }
    }
}
