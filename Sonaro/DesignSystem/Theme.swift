import SwiftUI

/// Visual language: system fonts and colours, one accent (record red), generous spacing, and
/// Liquid Glass only on floating controls. Everything else is standard UIKit/SwiftUI chrome, which
/// adopts the system material of each iOS version by itself.
enum Theme {
    static let record = Color("RecordRed")
    static let favorite = Color.yellow
    static let dockCorner: CGFloat = 32
    static let spacing: CGFloat = 16
}

// MARK: - Liquid Glass (iOS 26) with a material fallback

extension View {
    /// Floating surface: Liquid Glass on iOS 26, a regular material before.
    @ViewBuilder
    func glassSurface(in shape: some Shape, interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
        #else
        background(.regularMaterial, in: shape)
        #endif
    }

    /// Secondary round controls: glass buttons on iOS 26, bordered before.
    @ViewBuilder
    func glassButtonStyle() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            buttonStyle(.glass)
        } else {
            buttonStyle(.bordered)
        }
        #else
        buttonStyle(.bordered)
        #endif
    }
}

// MARK: - Record button

/// What the record button shows. It follows the engine, never the tap: the stop square appears only
/// once the engine really records.
enum RecordButtonPhase: Equatable {
    case idle
    /// Tapped; the engine is starting (or a start command is running). Shows progress, not stop.
    case starting
    case recording
    case saving
}

/// One plain red circle: no ring, border, gradient, shadow or glow. While recording a white rounded
/// square (stop) grows inside it; starting and saving show a small spinner instead, so the button
/// never claims a recording that has not started. Instant press feedback and a light haptic on
/// tap; the morph is a short spring, or a cross-fade with Reduce Motion.
struct RecordButton: View {
    var phase: RecordButtonPhase
    var size: CGFloat = 76
    var action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @State private var taps = 0

    var body: some View {
        Button {
            taps += 1
            action()
        } label: {
            ZStack {
                Circle()
                    .fill(Theme.record)
                RoundedRectangle(cornerRadius: size * 0.07, style: .continuous)
                    .fill(.white)
                    .frame(width: size * 0.3, height: size * 0.3)
                    .scaleEffect(phase == .recording ? 1 : (reduceMotion ? 1 : 0.2))
                    .opacity(phase == .recording ? 1 : 0)
                if phase == .starting || phase == .saving {
                    ProgressView()
                        .tint(.white)
                        .controlSize(.regular)
                        .transition(.opacity)
                }
            }
            .frame(width: size, height: size)
            .opacity(isEnabled || phase != .idle ? 1 : 0.4)
            .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.8), value: phase)
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
        .accessibilityLabel(label)
        .accessibilityIdentifier("record-button")
    }

    private var label: Text {
        switch phase {
        case .idle: Text("Start recording")
        case .starting: Text("Starting recording")
        case .recording: Text("Stop and save recording")
        case .saving: Text("Saving recording")
        }
    }
}

/// Slight scale on press, like system controls.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }
}

/// Round secondary control used beside the record button.
struct RoundControl: View {
    var systemImage: String
    var label: LocalizedStringKey
    var size: CGFloat = 54
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.title3.weight(.semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .glassSurface(in: Circle(), interactive: true)
        }
        .buttonStyle(PressableStyle())
        .foregroundStyle(.primary)
        .accessibilityLabel(Text(label))
        .accessibilityIdentifier(systemImage)
    }
}

// MARK: - Time and format text

extension TimeInterval {
    /// 0:07, 12:34, 1:02:03 — localized digits.
    var clockString: String {
        let duration = Duration.seconds(max(0, self))
        return self >= 3600
            ? duration.formatted(.time(pattern: .hourMinuteSecond))
            : duration.formatted(.time(pattern: .minuteSecond))
    }

    /// Recording timer: 00:00.00 under an hour, 01:00:00.00 from one hour (hours never shown
    /// before). Hundredths are truncated, never rounded up, so the display never runs ahead of the
    /// audio. Built by hand (no formatter) because it is drawn at display rate. ASCII digits, always
    /// left to right, so every digit has the same width with `monospacedDigit()`.
    var preciseClockString: String {
        // The tiny bias keeps exact values such as 1.23 from truncating to 1.22 through binary rounding.
        let centis = Int((max(0, self) * 100 + 1e-7).rounded(.towardZero))
        let hundredths = centis % 100
        let seconds = (centis / 100) % 60
        let minutes = (centis / 6000) % 60
        let hours = centis / 360_000
        var text = ""
        text.reserveCapacity(11)
        if hours > 0 {
            text += Self.twoDigits(hours)
            text += ":"
        }
        text += Self.twoDigits(minutes)
        text += ":"
        text += Self.twoDigits(seconds)
        text += "."
        text += Self.twoDigits(hundredths)
        return text
    }

    private static func twoDigits(_ value: Int) -> String {
        value < 10 ? "0\(value)" : String(value)
    }
}

enum AudioFormatText {
    static func sampleRate(_ rate: Double) -> String {
        let khz = rate / 1000
        return khz.formatted(.number.precision(.fractionLength(0...1))) + " kHz"
    }

    static func channels(_ count: Int) -> String {
        switch count {
        case 1: String(localized: "Mono")
        case 2: String(localized: "Stereo")
        default: String(localized: "\(count) channels")
        }
    }
}
