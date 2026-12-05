import SwiftUI

/// The recorder lives at the bottom of every screen, within thumb reach, including the lock screen.
/// Idle: one record button. Recording: timer, live waveform and controls on a glass panel.
/// Closing or navigating screens never affects the engine.
struct RecorderDock: View {
    @Environment(AppServices.self) private var services
    @State private var showingInfo = false

    private var engine: ProfessionalAudioEngine { services.engine }
    private var isActive: Bool { engine.state.isActive }

    var body: some View {
        VStack(spacing: 0) {
            if isActive {
                ActiveRecorderView(showingInfo: $showingInfo)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                idleButton
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.spring(response: 0.42, dampingFraction: 0.86), value: isActive)
        .sheet(isPresented: $showingInfo) {
            RecordingInfoSheet()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    private var idleButton: some View {
        RecordButton(isRecording: false) {
            Task { await services.startRecording() }
        }
        .padding(10)
        .glassSurface(in: Circle())
        .contextMenu {
            ForEach(RecordingMode.allCases) { mode in
                Button {
                    Task { await services.startRecording(mode: mode) }
                } label: {
                    Label {
                        Text(mode.title)
                    } icon: {
                        Image(systemName: mode == .studioPure ? "waveform.badge.magnifyingglass" : "mic")
                    }
                }
            }
        }
        .padding(.bottom, 8)
        .padding(.top, 4)
    }
}

/// Recording in progress. The timer and waveform redraw at display rate from the engine's
/// captured-frame clock and level monitor; the engine itself is never driven by this view.
private struct ActiveRecorderView: View {
    @Binding var showingInfo: Bool
    @Environment(AppServices.self) private var services

    private var engine: ProfessionalAudioEngine { services.engine }
    private var isPaused: Bool { engine.state == .paused || engine.state == .interrupted }

    var body: some View {
        VStack(spacing: 18) {
            header
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: engine.state != .recording)) { _ in
                live
            }
            controls
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
        .padding(.bottom, 12)
        // A content panel, not a control: an opaque material keeps the timer legible over any list.
        // Liquid Glass stays on the round controls inside it.
        .background(.thickMaterial, in: RoundedRectangle(cornerRadius: Theme.dockCorner, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 18, y: 6)
        .padding(.horizontal, 10)
        .padding(.bottom, 4)
    }

    private var header: some View {
        HStack(spacing: 8) {
            StatusBadge(state: engine.state)
            Spacer()
            Button {
                showingInfo = true
            } label: {
                Image(systemName: "info.circle")
                    .font(.title3)
                    .frame(width: 44, height: 44)
            }
            .foregroundStyle(.secondary)
            .accessibilityLabel(Text("Recording details"))
        }
        .frame(height: 32)
    }

    private var live: some View {
        let seconds = engine.displaySeconds()
        let snapshot = engine.monitor.snapshot()
        return VStack(spacing: 14) {
            Text(seconds.preciseClockString)
                .font(.system(size: 50, weight: .light).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(isPaused ? Color.secondary : Color.primary)
                .environment(\.layoutDirection, .leftToRight)
                .accessibilityLabel(Text("Recorded \(seconds.clockString)"))
            LiveWaveformView(peaks: snapshot.waveform, color: isPaused ? Color.secondary : Theme.record)
                .frame(height: 64)
            if services.preferences.showsTechnicalDetails {
                LevelMetersView(snapshot: snapshot)
            }
        }
    }

    private var controls: some View {
        HStack {
            RoundControl(systemImage: "flag.fill", label: "Add marker") { engine.addMarker() }
                .disabled(!(engine.state == .recording || engine.state == .paused))
                .sensoryFeedback(.impact(weight: .light), trigger: engine.markerCount)
            Spacer()
            RecordButton(isRecording: true) {
                Task { await engine.stop() }
            }
            .disabled(engine.state == .preparing || engine.state == .finalizing)
            Spacer()
            RoundControl(systemImage: isPaused ? "play.fill" : "pause.fill",
                         label: isPaused ? "Resume recording" : "Pause recording") {
                isPaused ? engine.resume() : engine.pause()
            }
            .disabled(engine.state == .preparing || engine.state == .finalizing)
        }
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
