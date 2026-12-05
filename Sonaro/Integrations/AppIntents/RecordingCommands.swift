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
@MainActor
enum RecordingCommands {
    private static var services: AppServices { AppServices.shared }

    /// `nil` uses the default mode chosen in Settings. Returns once the engine is really recording
    /// (or throws): callers never report success for a recording that did not start.
    static func start(_ mode: RecordingModeOption?) async throws {
        let engine = services.engine
        // A second tap while starting or recording changes nothing.
        guard !engine.state.isActive else { return }
        let inForeground = UIApplication.shared.applicationState == .active
        // A background launch cannot show the permission prompt.
        switch AVAudioApplication.shared.recordPermission {
        case .undetermined where !inForeground:
            throw RecordingIntentError(localizedStringResource: "Open Sonaro once to allow microphone access, then try again.")
        case .denied:
            throw RecordingIntentError(localizedStringResource: "Sonaro has no microphone access. Allow it in Settings › Privacy & Security › Microphone.")
        default:
            break
        }
        await services.startRecording(mode: mode?.recordingMode)
        if case .failed(let failure) = engine.state {
            engine.acknowledgeFailure()
            throw RecordingIntentError(localizedStringResource: failure.message)
        }
        guard engine.state.isActive else {
            throw RecordingIntentError(localizedStringResource: "Recording could not start.")
        }
        // iOS ends a recording started from the background unless a Live Activity shows it.
        // If the activity could not start, say so now instead of losing the recording later.
        if !inForeground && !services.isLiveActivityRunning {
            await engine.stop()
            throw RecordingIntentError(localizedStringResource: "Turn on Live Activities for Sonaro in Settings to record from widgets and controls.")
        }
    }

    static func toggle() async throws {
        if services.engine.state.isActive {
            await stop()
        } else {
            try await start(nil)
        }
    }

    static func stop() async {
        await services.engine.stop()
    }

    static func pause() async {
        services.engine.pause()
    }

    static func resume() async {
        services.engine.resume()
    }

    static func addMarker() async {
        services.engine.addMarker()
    }
}
