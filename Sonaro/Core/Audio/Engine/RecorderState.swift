import Foundation

enum EngineFailure: Error, Equatable, Sendable {
    case microphonePermissionDenied
    case noInputAvailable
    case audioSession(String)
    case audioEngine(String)
    case keyUnavailable(String)
    /// Writing stopped (usually storage full). Audio written before the failure is saved.
    case storage(String)

    var message: LocalizedStringResource {
        switch self {
        case .microphonePermissionDenied:
            "Microphone access is off. Turn it on in Settings › Privacy & Security › Microphone."
        case .noInputAvailable:
            "No microphone is available right now."
        case .audioSession, .audioEngine:
            "The audio system could not start recording. Nothing was recorded."
        case .keyUnavailable:
            "The encryption key could not be prepared. Nothing was recorded."
        case .storage:
            "Recording stopped because the recording could not be written (storage may be full). Everything recorded before this point is saved."
        }
    }
}

extension EngineFailure {
    /// Stage for the local diagnostics (see `RecordingDiagnostics`).
    var diagnosticStage: RecordingDiagnostics.Stage {
        switch self {
        case .microphonePermissionDenied: .microphoneDenied
        case .noInputAvailable: .noInput
        case .audioSession: .audioSessionFailed
        case .audioEngine: .engineFailed
        case .keyUnavailable: .keyUnavailable
        case .storage: .storageFailed
        }
    }

    /// System error domain and code only (the payloads hold nothing else).
    var diagnosticCode: String? {
        switch self {
        case .microphonePermissionDenied, .noInputAvailable: nil
        case .audioSession(let code), .audioEngine(let code), .keyUnavailable(let code), .storage(let code): code
        }
    }
}

enum RecorderState: Equatable, Sendable {
    case idle
    case preparing
    case recording
    case paused
    /// Stopped by the system (call, Siri, alarm, route loss). Audio so far is safe.
    case interrupted
    case finalizing
    case failed(EngineFailure)

    var isActive: Bool {
        switch self {
        case .recording, .paused, .interrupted, .preparing, .finalizing: true
        case .idle, .failed: false
        }
    }

    /// The only legal transitions. Anything else is ignored, which makes repeated or conflicting
    /// commands (double taps, widget + app at once) harmless.
    func canTransition(to next: RecorderState) -> Bool {
        switch (self, next) {
        case (.idle, .preparing), (.failed, .preparing): true
        case (.preparing, .recording), (.preparing, .failed), (.preparing, .idle): true
        case (.recording, .paused), (.recording, .interrupted), (.recording, .finalizing), (.recording, .failed): true
        case (.paused, .recording), (.paused, .interrupted), (.paused, .finalizing), (.paused, .failed): true
        case (.interrupted, .recording), (.interrupted, .paused), (.interrupted, .finalizing), (.interrupted, .failed): true
        case (.finalizing, .idle), (.finalizing, .failed): true
        case (.failed, .idle): true
        default: false
        }
    }
}
