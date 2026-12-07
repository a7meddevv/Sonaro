import Foundation
import os

/// Internal trace of how recording commands went (widget, control, shortcut or app), so a failure
/// can be followed stage by stage on a Mac with Console while the iPhone is connected.
///
/// Since 1.0 (7) nothing is kept: there is no file and no screen. Each stage goes only to the
/// system's unified log, which iOS keeps briefly and never sends anywhere by itself. Privacy: only
/// stage names, the command name, the process, foreground/background, and system error codes
/// (domain + number). Never audio, levels, keys, recording names, file paths or library content.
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
        /// A flag was added from a shortcut, Siri or the Apple Watch.
        case markerAdded
        /// The app opened from a widget link or Quick Action to record.
        case openedToRecord
        /// A background start was refused; the intent brought Sonaro to the front to record (iOS 26+).
        case continuedInForeground
        case failed
    }

    private static let logger = Logger(subsystem: "com.sonaro.recorder", category: "commands")

    static var processName: String {
        #if WIDGET_EXTENSION
        "widget"
        #else
        "app"
        #endif
    }

    /// Logs one stage. Cheap; safe from any thread (never from the audio tap).
    static func record(_ stage: Stage, command: String, appState: String? = nil, error: Error? = nil,
                       code explicitCode: String? = nil) {
        let code = explicitCode ?? error.map(Self.code(for:))
        logger.log("\(command, privacy: .public) \(stage.rawValue, privacy: .public) [\(processName, privacy: .public)] \(appState ?? "", privacy: .public) \(code ?? "", privacy: .public)")
    }

    static func code(for error: Error) -> String {
        let ns = error as NSError
        return "\(ns.domain) \(ns.code)"
    }

    /// Deletes the stage log that builds 1.0 (6) kept in the App Group container.
    static func removeStoredLog() {
        guard let folder = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: SharedRecorderState.appGroup)?
            .appendingPathComponent("Diagnostics", isDirectory: true) else { return }
        try? FileManager.default.removeItem(at: folder)
    }
}
