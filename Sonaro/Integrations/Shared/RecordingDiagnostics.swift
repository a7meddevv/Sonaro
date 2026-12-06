import Foundation
import os

/// A small local record of how recording commands went, so a failure on a real iPhone (for example a
/// widget tap that does not start a recording) can be traced to the exact stage that failed.
///
/// Privacy: only stage names, the command name, which process ran it, whether the app was in the
/// foreground, and system error codes (domain + number). Never audio, levels, keys, recording names,
/// file paths or anything about saved recordings. Never sent anywhere: the file stays in the App
/// Group container on this iPhone (excluded from backup) and the person can view, copy or clear it in
/// Settings › Diagnostics. Both the app and the widget extension write to it, because the question it
/// answers is "which process received the tap, and how far did it get".
enum RecordingDiagnostics {
    enum Stage: String, Codable, Sendable, CaseIterable {
        /// An intent's perform() started.
        case commandReceived
        /// The widget extension's copy of an intent ran. It has no engine, so it cannot record.
        case ranInWidgetExtension
        /// A start was ignored because a recording is already starting or running.
        case alreadyActive
        case microphoneNotDetermined
        case microphoneDenied
        case liveActivitiesOff
        case liveActivityStarted
        case liveActivityFailed
        case audioSessionFailed
        case keyUnavailable
        case noInput
        case engineFailed
        case storageFailed
        /// The engine reported .recording.
        case engineStarted
        /// The first audio buffer reached the capture ring.
        case firstSamples
        /// No audio arrived within two seconds of starting.
        case noSamples
        /// Recording ended because iOS would not keep a background recording without a Live Activity.
        case stoppedWithoutLiveActivity
        case stopped
        case paused
        case resumed
        case markerAdded
        /// The app opened from a widget link or Quick Action to record.
        case openedToRecord
        case failed
    }

    struct Event: Codable, Identifiable, Equatable, Sendable {
        var id = UUID()
        var date: Date
        var command: String
        var stage: Stage
        /// "app" or "widget".
        var process: String
        /// "foreground" or "background" (app only).
        var appState: String?
        /// System error domain and code only, e.g. "NSOSStatusErrorDomain 561145187".
        var code: String?
    }

    static let maxEvents = 300
    private static let logger = Logger(subsystem: "com.sonaro.recorder", category: "commands")
    private static let lock = OSAllocatedUnfairLock()

    static var processName: String {
        #if WIDGET_EXTENSION
        "widget"
        #else
        "app"
        #endif
    }

    /// Records one stage. Cheap; safe from any thread (never from the audio tap).
    static func record(_ stage: Stage, command: String, appState: String? = nil, error: Error? = nil,
                       code explicitCode: String? = nil) {
        let code = explicitCode ?? error.map(Self.code(for:))
        let event = Event(date: Date(), command: command, stage: stage, process: processName, appState: appState, code: code)
        // Unified logging, viewable on a Mac with Console while the iPhone is connected. Public parts
        // are only the fixed stage/command names and error codes.
        logger.log("\(command, privacy: .public) \(stage.rawValue, privacy: .public) [\(processName, privacy: .public)] \(code ?? "", privacy: .public)")
        lock.withLock {
            var events = load()
            events.append(event)
            if events.count > maxEvents { events.removeFirst(events.count - maxEvents) }
            save(events)
        }
    }

    static func events() -> [Event] {
        lock.withLock { load() }
    }

    static func clear() {
        lock.withLock {
            if let url = fileURL { try? FileManager.default.removeItem(at: url) }
        }
    }

    /// Plain text for Copy/Share: one line per event, nothing private.
    static func report(_ events: [Event]) -> String {
        let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        return events.map { e in
            [format.format(e.date), e.process, e.appState ?? "-", e.command, e.stage.rawValue, e.code ?? ""]
                .joined(separator: " ")
        }.joined(separator: "\n")
    }

    static func code(for error: Error) -> String {
        let ns = error as NSError
        return "\(ns.domain) \(ns.code)"
    }

    // MARK: - Storage

    private static var fileURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedRecorderState.appGroup)?
            .appendingPathComponent("Diagnostics", isDirectory: true)
            .appendingPathComponent("commands.json")
    }

    private static func load() -> [Event] {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Event].self, from: data)) ?? []
    }

    private static func save(_ events: [Event]) {
        guard let url = fileURL, let data = try? JSONEncoder().encode(events) else { return }
        let folder = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Readable after the first unlock, so a command run while the iPhone is locked can be logged.
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutable = url
        try? mutable.setResourceValues(values)
    }
}
