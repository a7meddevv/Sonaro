import ActivityKit
import AVFAudio
import AppIntents
import Foundation
import UIKit

extension RecordingModeOption {
    var recordingMode: RecordingMode {
        switch self {
        case .maximumQuality: .maximumQuality
        case .studioPure: .studioPure
        }
    }
}

/// The single entry point for every system surface (Shortcuts, Siri, Action Button, Back Tap,
/// Control Center, widgets, Live Activity, Quick Actions). All of them drive the one app-wide
/// engine, so repeated or simultaneous commands are resolved by its state machine.
/// Every stage is written to `RecordingDiagnostics` (no private data) so a failure on a device can
/// be traced.
@MainActor
enum RecordingCommands {
    private static var services: AppServices { AppServices.shared }

    private static var appState: String {
        UIApplication.shared.applicationState == .active ? "foreground" : "background"
    }

    /// `nil` uses the default mode chosen in Settings. Returns once the engine is really recording
    /// (or throws): callers never report success for a recording that did not start.
    static func start(_ mode: RecordingModeOption?, command: String) async throws {
        let engine = services.engine
        let inForeground = UIApplication.shared.applicationState == .active
        let state = appState
        func log(_ stage: RecordingDiagnostics.Stage, _ code: String? = nil) {
            RecordingDiagnostics.record(stage, command: command, appState: state, code: code)
        }
        log(.commandReceived)
        // A second tap while starting or recording changes nothing.
        guard !engine.state.isActive else {
            log(.alreadyActive)
            return
        }
        // A background launch cannot show the permission prompt.
        switch AVAudioApplication.shared.recordPermission {
        case .undetermined where !inForeground:
            log(.microphoneNotDetermined)
            backgroundStartFailed()
            throw RecordingIntentError(localizedStringResource: "Open Sonaro once to allow microphone access, then try again.")
        case .denied:
            log(.microphoneDenied)
            throw RecordingIntentError(localizedStringResource: "Sonaro has no microphone access. Allow it in Settings › Privacy & Security › Microphone.")
        default:
            break
        }

        if !inForeground {
            // iOS keeps a recording started from the background only while a Live Activity shows it
            // (AudioRecordingIntent). Show it before the microphone starts; if iOS refuses, record nothing.
            do {
                try services.beginLiveActivityForBackgroundStart()
                log(.liveActivityStarted)
            } catch {
                log(ActivityAuthorizationInfo().areActivitiesEnabled ? .liveActivityFailed : .liveActivitiesOff,
                    RecordingDiagnostics.code(for: error))
                backgroundStartFailed()
                throw RecordingIntentError(localizedStringResource: "Turn on Live Activities for Sonaro in Settings to record from widgets and controls.")
            }
        }

        await services.startRecording(mode: mode?.recordingMode, command: command)
        if case .failed(let failure) = engine.state {
            if !inForeground { backgroundStartFailed() }
            engine.acknowledgeFailure()
            throw RecordingIntentError(localizedStringResource: failure.message)
        }
        guard engine.state.isActive else {
            log(.failed)
            if !inForeground { backgroundStartFailed() }
            throw RecordingIntentError(localizedStringResource: "Recording could not start.")
        }
        if !inForeground {
            if services.isLiveActivityRunning {
                WidgetStartRoute.useBackground()
            } else {
                // Should not happen (the activity was started above), but never keep a recording
                // iOS is about to end without telling anyone.
                log(.stoppedWithoutLiveActivity)
                await engine.stop()
                backgroundStartFailed()
                throw RecordingIntentError(localizedStringResource: "Turn on Live Activities for Sonaro in Settings to record from widgets and controls.")
            }
        }
    }

    /// The Home Screen widget opens Sonaro from now on (until the next build), which records at once.
    private static func backgroundStartFailed() {
        WidgetStartRoute.useOpeningApp()
        RecorderStatePublisher.reloadWidgets()
    }

    static func toggle(command: String) async throws {
        if services.engine.state.isActive {
            await stop(command: command)
        } else {
            try await start(nil, command: command)
        }
    }

    static func stop(command: String) async {
        RecordingDiagnostics.record(.stopped, command: command, appState: appState)
        await services.engine.stop()
    }

    static func pause(command: String) async {
        RecordingDiagnostics.record(.paused, command: command, appState: appState)
        services.engine.pause()
    }

    static func resume(command: String) async {
        RecordingDiagnostics.record(.resumed, command: command, appState: appState)
        services.engine.resume()
    }

    static func addMarker(command: String) async {
        RecordingDiagnostics.record(.markerAdded, command: command, appState: appState)
        services.engine.addMarker()
    }
}
