import SwiftUI

/// The recorder lives at the bottom of every screen, within thumb reach, including the lock screen.
/// Idle: one record button. Recording: status, timer, live waveform and three controls.
/// Closing or navigating screens never affects the engine.
struct RecorderDock: View {
    /// False in Recently Deleted: no record button there, and no space kept for it. An active
    /// recording is always shown, wherever the person is.
    var showsIdleButton = true

    @Environment(AppServices.self) private var services

    private var engine: ProfessionalAudioEngine { services.engine }
    private var isActive: Bool { engine.state.isActive }

    var body: some View {
        VStack(spacing: 0) {
            if isActive {
                ActiveRecorderView()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if showsIdleButton {
                idleButton
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.spring(response: 0.42, dampingFraction: 0.86), value: isActive)
    }

    private var idleButton: some View {
        RecordButton(phase: .idle) {
            Task { await services.startRecording() }
        }
        .padding(.bottom, 12)
        .padding(.top, 6)
    }
}

/// Recording in progress, kept minimal: timer, live waveform, pause/resume and stop/save, and a
/// status line or warning only when there is something to say. Timer and waveform each redraw in their own `TimelineView` from the
/// engine's captured-frame clock; the rest of the panel (and the screen behind it) redraws only
/// when the recorder state changes. The engine itself is never driven by this view.
private struct ActiveRecorderView: View {
    @Environment(AppServices.self) private var services

    private var engine: ProfessionalAudioEngine { services.engine }
    private var isPaused: Bool { engine.state == .paused || engine.state == .interrupted }

    var body: some View {
        VStack(spacing: 12) {
            // Recording needs no label: the moving timer and waveform say it. Other states do.
            StatusBadge(state: engine.state)
                .frame(maxWidth: .infinity, alignment: .center)
                .opacity(engine.state == .recording ? 0 : 1)
                .accessibilityHidden(engine.state == .recording)
            LiveTimerText(engine: engine, isPaused: isPaused)
            LiveWaveformView(engine: engine, color: isPaused ? Color.secondary : Theme.record,
                             isRunning: engine.state == .recording)
                .frame(height: 44)
            ProblemNotice(engine: engine)
            controls
        }
        .padding(.horizontal, 22)
        .padding(.top, 16)
        .padding(.bottom, 12)
        // A content panel, not a control: an opaque material keeps the timer legible over any list.
        .background(.thickMaterial, in: RoundedRectangle(cornerRadius: Theme.dockCorner, style: .continuous))
        .padding(.horizontal, 10)
        .padding(.bottom, 4)
    }

    /// Follows the engine: the stop square only once it records.
    private var buttonPhase: RecordButtonPhase {
        switch engine.state {
        case .preparing: .starting
        case .finalizing: .saving
        case .recording, .paused, .interrupted: .recording
        case .idle, .failed: .idle
        }
    }

    /// Two controls, centred as a pair: pause/resume and the stop button (the record button's
    /// recording phase). Nothing else, so no gap hints at a missing control.
    private var controls: some View {
        HStack(spacing: 36) {
            RoundControl(systemImage: isPaused ? "play.fill" : "pause.fill",
                         label: isPaused ? "Resume recording" : "Pause recording", size: 58) {
                isPaused ? engine.resume() : engine.pause()
            }
            .disabled(engine.state == .preparing || engine.state == .finalizing)
            .sensoryFeedback(.selection, trigger: isPaused)
            RecordButton(phase: buttonPhase) {
                Task { await engine.stop() }
            }
            .disabled(engine.state == .preparing || engine.state == .finalizing)
        }
        .frame(maxWidth: .infinity)
    }
}

/// 00:00.00 under an hour, 01:00:00.00 from one hour. From captured frames, pauses excluded; between
/// input callbacks it may advance at most one buffer (see `CaptureClock`). Fixed-width digits, no
/// transition, so nothing moves but the digits. Redraws at display rate (up to 120 Hz) only while
/// recording; on return from the background it is correct on the first frame because it is
/// computed, not counted.
private struct LiveTimerText: View {
    var engine: ProfessionalAudioEngine
    var isPaused: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: engine.state != .recording)) { _ in
            let seconds = engine.displaySeconds()
            Text(verbatim: seconds.preciseClockString)
                .font(.system(size: 56, weight: .light).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(isPaused ? Color.secondary : Color.primary)
                .environment(\.layoutDirection, .leftToRight)
                .contentTransition(.identity)
                .accessibilityLabel(Text("Recorded \(seconds.clockString)"))
        }
    }
}

/// A brief warning, only when something real went wrong: the input clipped in the last few seconds,
/// or audio was lost. Gaps are never hidden.
private struct ProblemNotice: View {
    var engine: ProfessionalAudioEngine
    @State private var tracker = ClipTracker()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let clipping = tracker.recentlyClipped(count: engine.monitor.snapshot().clipCount, now: context.date)
            let dropped = engine.droppedFrames
            if dropped > 0 || clipping {
                Label(message(dropped: dropped, clipping: clipping), systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Theme.record)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func message(dropped: Int, clipping: Bool) -> LocalizedStringKey {
        dropped > 0 ? "Some audio could not be recorded. The gap is marked." : "Input too loud"
    }
}

/// Remembers when the clip counter last changed.
private final class ClipTracker {
    private var lastCount = 0
    private var lastClip: Date?

    func recentlyClipped(count: Int, now: Date) -> Bool {
        if count < lastCount { lastCount = 0; lastClip = nil } // new recording
        if count > lastCount {
            lastCount = count
            lastClip = now
        }
        guard let lastClip else { return false }
        return now.timeIntervalSince(lastClip) < 3
    }
}

/// Current recorder state in words, with an icon (never colour alone).
private struct StatusBadge: View {
    var state: RecorderState

    var body: some View {
        HStack(spacing: 7) {
            switch state {
            case .recording:
                RecordingDot()
                Text("Recording")
            case .paused:
                Image(systemName: "pause.fill")
                Text("Paused")
            case .interrupted:
                Image(systemName: "exclamationmark.circle.fill")
                Text("Interrupted — audio so far is saved")
            case .finalizing:
                ProgressView().controlSize(.mini)
                Text("Saving…")
            case .preparing:
                ProgressView().controlSize(.mini)
                Text("Starting…")
            case .idle, .failed:
                EmptyView()
            }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(state == .recording ? Theme.record : .secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(height: 22)
    }
}

/// A gently pulsing red dot (static when Reduce Motion is on).
private struct RecordingDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    var body: some View {
        Circle()
            .fill(Theme.record)
            .frame(width: 9, height: 9)
            .opacity(dim ? 0.35 : 1)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { dim = true }
            }
            .accessibilityHidden(true)
    }
}
