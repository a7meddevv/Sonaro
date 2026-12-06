import AppIntents
import Foundation
import Testing
@testable import Sonaro

/// Widget, control and shortcut plumbing that can be checked without a device.
@Suite("System integrations")
struct IntegrationTests {
    /// The 1.0 (4) widget bug: a widget button runs its intent in the widget extension unless iOS
    /// runs it in the app. `LiveActivityIntent` is what makes iOS use the app process, so every
    /// intent a widget, control or Live Activity button uses must be one.
    @Test func widgetIntentsRunInTheAppProcess() {
        let intents: [any AppIntent.Type] = [StartRecordingIntent.self, ToggleRecordingIntent.self, SetRecordingIntent.self,
                                             StopRecordingIntent.self, PauseRecordingIntent.self, ResumeRecordingIntent.self]
        for intent in intents {
            #expect(intent is any LiveActivityIntent.Type, "\(intent) must run in the app process")
        }
        // Starting intents may also start the microphone from the background.
        #expect(StartRecordingIntent.self is any AudioRecordingIntent.Type)
        #expect(ToggleRecordingIntent.self is any AudioRecordingIntent.Type)
        #expect(SetRecordingIntent.self is any AudioRecordingIntent.Type)
    }

    @Test func widgetFallsBackToOpeningTheAppWhenBackgroundStartIsImpossible() {
        var state = SharedRecorderState()
        #expect(!state.canRecordInBackground)           // microphone never asked yet
        state.microphoneAllowed = true
        #expect(state.canRecordInBackground)
        state.liveActivitiesEnabled = false
        #expect(!state.canRecordInBackground)           // iOS would stop it without a Live Activity
        state.liveActivitiesEnabled = true
        state.microphoneAllowed = false
        #expect(!state.canRecordInBackground)
    }

    @Test func sharedStateHoldsNothingPrivate() throws {
        var state = SharedRecorderState()
        state.phase = .recording
        state.timerStart = Date(timeIntervalSince1970: 1_000)
        state.elapsed = 12.5
        state.microphoneAllowed = true
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any]
        #expect(Set(json?.keys.map { $0 } ?? []) == ["phase", "timerStart", "elapsed", "microphoneAllowed", "liveActivitiesEnabled"])
        #expect(try JSONDecoder().decode(SharedRecorderState.self, from: JSONEncoder().encode(state)) == state)
    }

    @MainActor @Test func publishedStateFollowsTheEngine() {
        RecorderStatePublisher.publish(state: .preparing, recordedSeconds: 0, hasAudio: false)
        #expect(SharedRecorderState.read().phase == .starting)   // never "recording" before it is
        // The engine runs but no sample has arrived yet: still "starting" on every surface.
        RecorderStatePublisher.publish(state: .recording, recordedSeconds: 0, hasAudio: false)
        #expect(SharedRecorderState.read().phase == .starting)
        #expect(SharedRecorderState.read().timerStart == nil)
        RecorderStatePublisher.publish(state: .recording, recordedSeconds: 3, hasAudio: true)
        let recording = SharedRecorderState.read()
        #expect(recording.phase == .recording)
        #expect(abs((recording.timerStart ?? .distantPast).timeIntervalSinceNow + 3) < 1)
        RecorderStatePublisher.publish(state: .paused, recordedSeconds: 4, hasAudio: true)
        #expect(SharedRecorderState.read().phase == .paused)
        #expect(SharedRecorderState.read().timerStart == nil)
        RecorderStatePublisher.publish(state: .idle, recordedSeconds: 0, hasAudio: false)
        #expect(!SharedRecorderState.read().isActive)
    }
}
