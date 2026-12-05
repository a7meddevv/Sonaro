import AVFAudio
import AppIntents
import Foundation

struct RecordingIntentError: Error, CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource
}

extension RecordingModeOption {
    var recordingMode: RecordingMode {
        switch self {
        case .maximumQuality: .maximumQuality
        case .studioPure: .studioPure
        }
    }
}

/// The single entry point for every system surface (Shortcuts, Siri, Action Button, Back Tap,
/// Control Center, widgets, Live Activity). All of them drive the one app-wide engine, so
/// repeated or simultaneous commands are resolved by its state machine.
@MainActor
enum RecordingCommands {
    private static var services: AppServices { AppServices.shared }

    /// `nil` uses the default mode chosen in Settings.
    static func start(_ mode: RecordingModeOption?) async throws {
        let engine = services.engine
        guard !engine.state.isActive else { return }
        // A background launch cannot show the permission prompt; ask the user to open the app once.
        if AVAudioApplication.shared.recordPermission == .undetermined {
            throw RecordingIntentError(localizedStringResource: "Open Sonaro once to allow microphone access, then try again.")
        }
        await services.startRecording(mode: mode?.recordingMode)
        if case .failed(let failure) = engine.state {
            engine.acknowledgeFailure()
            throw RecordingIntentError(localizedStringResource: failure.message)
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
