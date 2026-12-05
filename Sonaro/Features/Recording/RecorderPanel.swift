import SwiftUI

/// Bottom panel present on every screen, including the lock screen. Idle: one record button.
/// Active: live waveform, duration from written frames, pause/marker/stop, expandable details.
struct RecorderPanel: View {
    @Environment(AppServices.self) private var services
    @State private var showDetails = false

    private var engine: ProfessionalAudioEngine { services.engine }

    var body: some View {
        VStack(spacing: 16) {
            if engine.state.isActive {
                activeContent
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            controls
        }
        .padding(.horizontal, 20)
        .padding(.top, engine.state.isActive ? 20 : 14)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .background(.bar, in: UnevenRoundedRectangle(topLeadingRadius: Theme.panelCorner,
                                                      topTrailingRadius: Theme.panelCorner, style: .continuous))
        .animation(.snappy, value: engine.state.isActive)
    }

    @ViewBuilder
    private var activeContent: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: engine.state != .recording)) { _ in
            let snapshot = engine.monitor.snapshot()
            VStack(spacing: 14) {
                statusLine
                Text(engine.recordedSeconds.preciseClockString)
                    .font(.system(size: 46, weight: .light, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText())
                    .accessibilityLabel(Text("Recorded \(engine.recordedSeconds.clockString)"))
                LiveWaveformView(peaks: snapshot.waveform,
                                 color: engine.state == .recording ? Theme.record : .secondary)
                    .frame(height: 64)
                if showDetails {
                    details(snapshot)
                }
            }
        }
    }

    private var statusLine: some View {
        HStack(spacing: 6) {
            switch engine.state {
            case .recording:
                Circle().fill(Theme.record).frame(width: 8, height: 8)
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
            default:
                EmptyView()
            }
            Spacer()
            Button {
                withAnimation(.snappy) { showDetails.toggle() }
            } label: {
                Image(systemName: showDetails ? "chevron.down.circle.fill" : "info.circle")
                    .font(.title3)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel(showDetails ? Text("Hide technical details") : Text("Show technical details"))
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(engine.state == .recording ? Theme.record : .secondary)
    }

    private func details(_ snapshot: LevelMonitor.Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            LevelMetersView(snapshot: snapshot)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                if let format = engine.captureFormat {
                    detailRow("Sample rate", AudioFormatText.sampleRate(format.sampleRate))
                    detailRow("Channels", AudioFormatText.channels(format.channelCount))
                }
                detailRow("Format", String(localized: "32-bit float PCM · encrypted"))
                if let input = engine.input {
                    detailRow("Input", [input.portName, input.dataSourceName].compactMap { $0 }.joined(separator: " · "))
                }
                detailRow("Mode", String(localized: engine.mode.title))
                if engine.segmentCount > 1 {
                    detailRow("Segments", "\(engine.segmentCount)")
                }
                if engine.markerCount > 0 {
                    detailRow("Markers", "\(engine.markerCount)")
                }
            }
            .font(.caption)
        }
        .padding(12)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func detailRow(_ title: LocalizedStringKey, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value).monospacedDigit()
        }
    }

    private var controls: some View {
        HStack {
            if engine.state.isActive {
                CircleIconButton(systemImage: "flag.fill", label: "Add marker") { engine.addMarker() }
                    .disabled(!(engine.state == .recording || engine.state == .paused))
            } else {
                Color.clear.frame(width: 52, height: 52)
            }
            Spacer()
            RecordButton(isRecording: engine.state.isActive) {
                Task {
                    if engine.state.isActive { await engine.stop() } else { await services.startRecording() }
                }
            }
            .disabled(engine.state == .preparing || engine.state == .finalizing)
            Spacer()
            if engine.state.isActive {
                let isPaused = engine.state == .paused || engine.state == .interrupted
                CircleIconButton(systemImage: isPaused ? "play.fill" : "pause.fill",
                                 label: isPaused ? "Resume recording" : "Pause recording") {
                    isPaused ? engine.resume() : engine.pause()
                }
            } else {
                Color.clear.frame(width: 52, height: 52)
            }
        }
    }
}
