import SwiftUI
import WatchKit

/// Record with the watch's microphone: status, timer with hundredths, a short live waveform of the
/// real input, and three controls (flag · record/stop · pause). Nothing else.
///
/// Power: the waveform and the hundredths redraw only while the screen is fully on. With the wrist
/// down (Always On, luminance reduced) the timer shows whole seconds once a second and the waveform
/// stops drawing; the recording itself never stops for that.
struct WatchRecorderView: View {
    @Environment(\.isLuminanceReduced) private var dimmed
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let services = WatchServices.shared

    var body: some View {
        let engine = services.engine
        let active = engine.state.isActive
        GeometryReader { geo in
            let button = min(geo.size.width * 0.40, 74)
            VStack(spacing: 4) {
                statusLine
                WatchTimerText(dimmed: dimmed)
                waveform
                    .frame(height: 26)
                    .padding(.horizontal, 4)
                Spacer(minLength: 2)
                HStack(alignment: .center) {
                    WatchRoundButton(systemImage: "flag.fill", label: "Flag this moment",
                                     enabled: engine.state == .recording || engine.state == .paused) {
                        engine.addMarker()
                        WKInterfaceDevice.current().play(.click)
                        services.notice = "Flag added"
                    }
                    .accessibilityIdentifier("watch-flag")
                    Spacer(minLength: 0)
                    Button {
                        WKInterfaceDevice.current().play(active ? .stop : .start)
                        services.toggleFromButton()
                    } label: {
                        RecordGlyph(isStop: active && engine.hasAudio, size: button, red: Theme.record)
                            .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: active && engine.hasAudio)
                    }
                    .buttonStyle(.plain)
                    .disabled(engine.state == .preparing || engine.state == .finalizing)
                    .accessibilityLabel(Text(active ? "Stop and save recording" : "Record"))
                    .accessibilityIdentifier("watch-record")
                    Spacer(minLength: 0)
                    WatchRoundButton(systemImage: engine.state == .recording ? "pause.fill" : "play.fill",
                                     label: engine.state == .recording ? "Pause recording" : "Resume recording",
                                     enabled: engine.state == .recording || engine.state == .paused || engine.state == .interrupted) {
                        if engine.state == .recording { engine.pause() } else { engine.resume() }
                    }
                    .accessibilityIdentifier("watch-pause")
                }
                // Keeps the side buttons clear of the display's rounded corners.
                .padding(.horizontal, 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle(Text("Apple Watch"))
        .containerBackground(Theme.record.opacity(active ? 0.18 : 0), for: .tabView)
    }

    private var statusLine: some View {
        let engine = services.engine
        let text: LocalizedStringKey
        switch engine.state {
        case .idle, .failed: text = "Ready"
        case .preparing: text = "Starting…"
        case .recording: text = engine.hasAudio ? "Recording" : "Starting…"
        case .paused: text = "Paused"
        case .interrupted: text = "Interrupted"
        case .finalizing: text = "Saving…"
        }
        return Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(engine.state == .recording && engine.hasAudio ? Theme.record : Theme.textSecondary)
            .accessibilityIdentifier("watch-status")
    }

    @ViewBuilder
    private var waveform: some View {
        let engine = services.engine
        if engine.state.isActive && !dimmed {
            LiveWaveformView(engine: engine, color: Theme.record, isRunning: engine.state == .recording)
        } else {
            // Nothing is drawn when nothing is captured (never a fake waveform).
            Color.clear
        }
    }
}

/// The recorder's timer: hundredths while the screen is on; whole seconds, once a second, while dimmed.
struct WatchTimerText: View {
    var dimmed: Bool
    private let services = WatchServices.shared

    var body: some View {
        let engine = services.engine
        TimelineView(.periodic(from: .now, by: dimmed || engine.state != .recording ? 1 : 1.0 / 30)) { _ in
            let value = engine.displaySeconds()
            let parts = WatchFormat.clockWithHundredths(value)
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(parts.main)
                if !dimmed {
                    Text(parts.fraction).foregroundStyle(Theme.textSecondary)
                }
            }
            .font(.system(.title2, design: .rounded).weight(.semibold).monospacedDigit())
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Duration \(WatchFormat.clock(value))"))
            .accessibilityIdentifier("watch-timer")
        }
    }
}

struct WatchRoundButton: View {
    var systemImage: String
    var label: LocalizedStringKey
    var enabled: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 38, height: 38)
                .background(Circle().fill(Theme.fill))
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? Theme.textPrimary : Theme.textSecondary.opacity(0.5))
        .disabled(!enabled)
        .accessibilityLabel(Text(label))
    }
}
