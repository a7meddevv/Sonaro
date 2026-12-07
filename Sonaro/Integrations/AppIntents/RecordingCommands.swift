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
    enum StartOutcome: Equatable {
        /// Real samples reached the engine.
        case started
        /// A recording was already starting or running: nothing new was created.
        case alreadyRecording
    }

    /// How long a start may take to deliver its first real samples before it is reported as failed.
    static let firstSamplesTimeout: Duration = .seconds(3)

    private static var services: AppServices { AppServices.shared }

    private static var appState: String {
        UIApplication.shared.applicationState == .active ? "foreground" : "background"
    }

    /// `nil` uses the default mode chosen in Settings. Returns once the engine is really recording
    /// (or throws): callers never report success for a recording that did not start.
    ///
    /// From the background (Control Center, widget, Action Button, Shortcuts with Sonaro closed):
    /// iOS allows the microphone only for an `AudioRecordingIntent` that shows a Live Activity. If any
    /// step is refused (no Live Activity, microphone not yet allowed, audio session refused) and the
    /// intent can continue in the foreground (iOS 26+: `continueInForeground`, passed in by the
    /// intent), Sonaro comes to the front and records there at once: one tap, no second tap, and
    /// never a silent failure. Only when neither is possible does the command throw.
    @discardableResult
    static func start(_ mode: RecordingModeOption?, command: String,
                      continueInForeground: (@MainActor () async -> Bool)? = nil) async throws -> StartOutcome {
        let engine = services.engine
        let state = appState
        func log(_ stage: RecordingDiagnostics.Stage, _ code: String? = nil) {
            RecordingDiagnostics.record(stage, command: command, appState: state, code: code)
        }
        log(.commandReceived)
        // A second tap while starting or recording changes nothing (no duplicate recordings).
        guard !engine.state.isActive else {
            log(.alreadyActive)
            return .alreadyRecording
        }
        if AVAudioApplication.shared.recordPermission == .denied {
            log(.microphoneDenied)
            throw RecordingIntentError(localizedStringResource: "Sonaro has no microphone access. Allow it in Settings › Privacy & Security › Microphone.")
        }
        if UIApplication.shared.applicationState != .active {
            do {
                try await startInBackground(mode, log: log)
                try await confirmFirstSamples(log: log)
                return .started
            } catch {
                guard let continueInForeground, await continueInForeground() else {
                    backgroundStartFailed()
                    throw error
                }
                log(.continuedInForeground)
                // Now in front: the same start as the record button (it may show the microphone prompt).
            }
        }
        try await startInForeground(mode, command: command, log: log)
        try await confirmFirstSamples(log: log)
        return .started
    }

    /// "Record on iPhone" from Apple Watch (1.0 (11)). WatchConnectivity can wake Sonaro in the
    /// background, but that is not an App Intent: iOS gives no Live Activity and normally refuses to
    /// start the microphone there. Sonaro tries once; if iOS refuses, the watch is told so plainly
    /// (open Sonaro on iPhone), never that it is recording.
    static func startFromWatch() async throws -> StartOutcome {
        let engine = services.engine
        let state = appState
        func log(_ stage: RecordingDiagnostics.Stage, _ code: String? = nil) {
            RecordingDiagnostics.record(stage, command: "Watch", appState: state, code: code)
        }
        log(.commandReceived)
        guard !engine.state.isActive else {
            log(.alreadyActive)
            return .alreadyRecording
        }
        switch AVAudioApplication.shared.recordPermission {
        case .denied:
            log(.microphoneDenied)
            throw RecordingIntentError(localizedStringResource: "Sonaro has no microphone access. Allow it in Settings › Privacy & Security › Microphone.")
        case .undetermined where UIApplication.shared.applicationState != .active:
            log(.microphoneNotDetermined)
            throw RecordingIntentError(localizedStringResource: "Open Sonaro on iPhone once to allow microphone access.")
        default:
            break
        }
        await services.startRecording(command: "Watch")
        if case .failed = engine.state {
            engine.acknowledgeFailure()
            throw RecordingIntentError(localizedStringResource: "iPhone did not allow recording in the background. Open Sonaro on iPhone, then try again.")
        }
        guard engine.state.isActive else {
            throw RecordingIntentError(localizedStringResource: "Recording could not start.")
        }
        try await confirmFirstSamples(log: log)
        return .started
    }

    /// Success is reported only once real samples reached the capture ring (never on the engine's
    /// word alone). If none arrive in time, the empty recording is stopped and the caller is told.
    private static func confirmFirstSamples(log: (RecordingDiagnostics.Stage, String?) -> Void) async throws {
        let engine = services.engine
        let deadline = ContinuousClock.now + firstSamplesTimeout
        while !engine.hasAudio {
            // Paused right away by the person: the start itself succeeded.
            if engine.state == .paused { return }
            guard engine.state.isActive else {
                log(.failed, nil)
                throw RecordingIntentError(localizedStringResource: "Recording could not start.")
            }
            if ContinuousClock.now >= deadline {
                log(.noSamples, nil)
                await engine.stop()
                throw RecordingIntentError(localizedStringResource: "No sound arrived from the microphone. Try again.")
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private static func startInBackground(_ mode: RecordingModeOption?,
                                          log: (RecordingDiagnostics.Stage, String?) -> Void) async throws {
        let engine = services.engine
        // A background launch cannot show the permission prompt.
        if AVAudioApplication.shared.recordPermission == .undetermined {
            log(.microphoneNotDetermined, nil)
            throw RecordingIntentError(localizedStringResource: "Open Sonaro once to allow microphone access, then try again.")
        }
        // iOS keeps a recording started from the background only while a Live Activity shows it
        // (AudioRecordingIntent). Show it before the microphone starts; if iOS refuses, record nothing.
        do {
            try services.beginLiveActivityForBackgroundStart()
            log(.liveActivityStarted, nil)
        } catch {
            log(ActivityAuthorizationInfo().areActivitiesEnabled ? .liveActivityFailed : .liveActivitiesOff,
                RecordingDiagnostics.code(for: error))
            throw RecordingIntentError(localizedStringResource: "Turn on Live Activities for Sonaro in Settings to record from widgets and controls.")
        }
        await services.startRecording(mode: mode?.recordingMode, command: "Background")
        if case .failed(let failure) = engine.state {
            engine.acknowledgeFailure()
            throw RecordingIntentError(localizedStringResource: failure.message)
        }
        guard engine.state.isActive else {
            log(.failed, nil)
            throw RecordingIntentError(localizedStringResource: "Recording could not start.")
        }
        guard services.isLiveActivityRunning else {
            // Never keep a recording iOS is about to end without telling anyone.
            log(.stoppedWithoutLiveActivity, nil)
            await engine.stop()
            throw RecordingIntentError(localizedStringResource: "Turn on Live Activities for Sonaro in Settings to record from widgets and controls.")
        }
        WidgetStartRoute.useBackground()
    }

    private static func startInForeground(_ mode: RecordingModeOption?, command: String,
                                          log: (RecordingDiagnostics.Stage, String?) -> Void) async throws {
        let engine = services.engine
        await services.startRecording(mode: mode?.recordingMode, command: command)
        if case .failed(let failure) = engine.state {
            engine.acknowledgeFailure()
            throw RecordingIntentError(localizedStringResource: failure.message)
        }
        guard engine.state.isActive else {
            log(.failed, nil)
            throw RecordingIntentError(localizedStringResource: "Recording could not start.")
        }
    }

    /// The Home Screen widget opens Sonaro from now on (until the next build), which records at once.
    private static func backgroundStartFailed() {
        WidgetStartRoute.useOpeningApp()
        RecorderStatePublisher.reloadWidgets()
    }

    static func toggle(command: String, continueInForeground: (@MainActor () async -> Bool)? = nil) async throws {
        if services.engine.state.isActive {
            await stop(command: command)
        } else {
            try await start(nil, command: command, continueInForeground: continueInForeground)
        }
    }

    /// True when a recording was stopped and saved (false: nothing was recording).
    @discardableResult
    static func stop(command: String) async -> Bool {
        let engine = services.engine
        guard engine.state == .recording || engine.state == .paused || engine.state == .interrupted else { return false }
        RecordingDiagnostics.record(.stopped, command: command, appState: appState)
        await engine.stop()
        return engine.state == .idle
    }

    @discardableResult
    static func pause(command: String) async -> Bool {
        let engine = services.engine
        guard engine.state == .recording else { return false }
        RecordingDiagnostics.record(.paused, command: command, appState: appState)
        engine.pause()
        return engine.state == .paused
    }

    @discardableResult
    static func resume(command: String) async -> Bool {
        let engine = services.engine
        guard engine.state == .paused || engine.state == .interrupted else { return false }
        RecordingDiagnostics.record(.resumed, command: command, appState: appState)
        engine.resume()
        return engine.state == .recording
    }

    /// Flags the current moment of the active recording (same as the recorder's flag button).
    @discardableResult
    static func addMarker(command: String) -> Bool {
        let engine = services.engine
        guard engine.state == .recording || engine.state == .paused else { return false }
        RecordingDiagnostics.record(.markerAdded, command: command, appState: appState)
        engine.addMarker()
        return true
    }
}
