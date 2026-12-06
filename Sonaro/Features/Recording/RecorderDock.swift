import SwiftUI

/// The recorder at the bottom of the screen, within thumb reach. Idle: one record button (main list
/// only). Recording: status, timer, live waveform and three controls, on every screen.
/// Closing, hiding or navigating screens never affects the engine.
struct RecorderDock: View {
    enum Visibility: Equatable {
        /// Main Recordings list: the record button, or the active recording.
        case full
        /// Folders, a folder, Favorites, Recently Deleted: no record button (and no space kept for
        /// it); an active recording is still shown so it can be stopped from anywhere.
        case activeOnly
        /// The keyboard is up: nothing (the recording itself keeps running).
        case hidden
    }

    var visibility: Visibility = .full

    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The record button is one element across idle and recording: it glides from the bottom to the
    /// middle of the controls while the panel opens around it.
    @Namespace private var button

    private var engine: ProfessionalAudioEngine { services.engine }
    private var isActive: Bool { engine.state.isActive }

    var body: some View {
        VStack(spacing: 0) {
            if visibility != .hidden {
                if isActive {
                    ActiveRecorderView(button: button)
                        .transition(reduceMotion ? .opacity
                                    : .asymmetric(insertion: .opacity.combined(with: .offset(y: 16)),
                                                  removal: .opacity.combined(with: .offset(y: 12))))
                } else if visibility == .full {
                    idleButton
                        .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .bottom)))
                }
            }
        }
        .frame(maxWidth: .infinity)
        #if DEBUG
        .overlay(alignment: .bottomLeading) { DebugStartLatency(engine: engine) }
        #endif
        // Visual only: the engine has already started (or stopped) when this runs.
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .smooth(duration: 0.3), value: isActive)
        .animation(.easeInOut(duration: reduceMotion ? 0.12 : 0.2), value: visibility)
    }

    private var idleButton: some View {
        RecordButton(phase: .idle) {
            Task { await services.startRecording() }
        }
        .matchedGeometryEffect(id: "record-button", in: button)
        .padding(.bottom, 12)
        .padding(.top, 6)
    }
}

/// Recording in progress, kept minimal: timer, live waveform, flag, stop/save and pause/resume, and a
/// status line or warning only when there is something to say. Timer and waveform each redraw in their own `TimelineView` from the
/// engine's captured-frame clock; the rest of the panel (and the screen behind it) redraws only
/// when the recorder state changes. The engine itself is never driven by this view.
private struct ActiveRecorderView: View {
    var button: Namespace.ID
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
            LiveWaveformView(engine: engine, color: isPaused ? Theme.waveformRest : Theme.record,
                             isRunning: engine.state == .recording)
                .frame(height: 44)
            ProblemNotice(engine: engine)
            controls
        }
        .padding(.horizontal, 22)
        .padding(.top, 16)
        .padding(.bottom, 12)
        // One opaque layer of the page's own family (1.0 (10): no grey material over black): the timer
        // stays legible over any list, and a hairline keeps the edge in light mode.
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.dockCorner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.dockCorner, style: .continuous)
            .strokeBorder(Theme.separator, lineWidth: 0.5))
        .padding(.horizontal, 10)
        .padding(.bottom, 4)
    }

    /// Follows the engine: the stop square only once real audio arrived.
    private var buttonPhase: RecordButtonPhase {
        switch engine.state {
        case .preparing: .starting
        case .finalizing: .saving
        case .recording, .paused, .interrupted: engine.hasAudio ? .recording : .starting
        case .idle, .failed: .idle
        }
    }

    private var settling: Bool { engine.state == .preparing || engine.state == .finalizing }

    /// Flag on the leading side, stop/save in the middle, pause/resume on the trailing side. The
    /// side controls fade in once the engine runs, so starting looks like the button opening up.
    private var controls: some View {
        HStack(spacing: 0) {
            FlagButton(engine: engine)
                .modifier(SideControlEntrance(visible: engine.state != .preparing))
                .frame(maxWidth: .infinity)
                .disabled(settling)
            RecordButton(phase: buttonPhase) {
                Task { await engine.stop() }
            }
            .matchedGeometryEffect(id: "record-button", in: button)
            .disabled(settling)
            RoundControl(systemImage: isPaused ? "play.fill" : "pause.fill",
                         label: isPaused ? "Resume recording" : "Pause recording", size: 58) {
                isPaused ? engine.resume() : engine.pause()
            }
            .modifier(SideControlEntrance(visible: engine.state != .preparing))
            .frame(maxWidth: .infinity)
            .disabled(settling)
            .sensoryFeedback(.selection, trigger: isPaused)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Flag and pause appear beside the record button once the engine runs (not while it is starting):
/// a short fade and a slight grow, or a plain fade with Reduce Motion. Visual only.
private struct SideControlEntrance: ViewModifier {
    var visible: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(visible ? 1 : 0)
            .scaleEffect(visible || reduceMotion ? 1 : 0.8)
            .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.85), value: visible)
    }
}

/// Flags the current moment. A short bounce and a filled flag confirm it; nothing opens and the
/// timer and waveform are untouched. iOS mutes haptics while the microphone records (Sonaro does
/// not override that, so no vibration reaches the audio), so the confirmation is visual.
private struct FlagButton: View {
    var engine: ProfessionalAudioEngine

    var body: some View {
        RoundControl(systemImage: engine.markerCount > 0 ? "flag.fill" : "flag",
                     label: "Flag this moment", size: 58, identifier: "flag") {
            engine.addMarker()
        }
        .symbolEffect(.bounce, value: engine.markerCount)
        .overlay(alignment: .topTrailing) {
            if engine.markerCount > 0 {
                Text(engine.markerCount, format: .number)
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .frame(minWidth: 18, minHeight: 18)
                    .background(Theme.record, in: Capsule())
                    .contentTransition(.numericText())
                    .offset(x: 4, y: -4)
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityHidden(true)
            }
        }
        .animation(.snappy(duration: 0.2), value: engine.markerCount)
        .accessibilityValue(Text("\(engine.markerCount) flags"))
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
                .foregroundStyle(isPaused ? Theme.textSecondary : Theme.textPrimary)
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
        .foregroundStyle(state == .recording ? Theme.record : Theme.textSecondary)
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

#if DEBUG
/// UI tests only (`-SonaroUITestSeed`, Debug builds): the last start's stage timings as an
/// invisible element, so the Simulator start latency can be measured. Never in Release builds.
private struct DebugStartLatency: View {
    var engine: ProfessionalAudioEngine

    var body: some View {
        if DebugSeed.isActive {
            // Reading `state` refreshes the value after each start and stop.
            let summary = engine.state == .idle || engine.hasAudio ? engine.startLatency.summary : ""
            Text(verbatim: summary)
                .font(.system(size: 1))
                .opacity(0.01)
                .accessibilityIdentifier("debug-start-latency")
                .accessibilityLabel(Text(verbatim: summary))
                .allowsHitTesting(false)
        }
    }
}
#endif
