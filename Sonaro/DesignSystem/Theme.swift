import SwiftUI

/// Visual language: system fonts, one accent (record red), generous spacing, and Liquid Glass only on
/// floating controls. Colours are semantic tokens (`SonaroPalette`, shared with the widgets): screens
/// never use raw colours or the system's grouped greys, so light and dark stay one consistent family.
enum Theme {
    static let record = SonaroPalette.record
    static let favorite = SonaroPalette.favorite
    static let background = SonaroPalette.background
    static let surface = SonaroPalette.surface
    static let fill = SonaroPalette.fill
    static let separator = SonaroPalette.separator
    static let textPrimary = SonaroPalette.textPrimary
    static let textSecondary = SonaroPalette.textSecondary
    static let waveformRest = SonaroPalette.waveformRest
    static let dockCorner: CGFloat = 30
    /// The open recording's player: one layer up from the page, same family in light and dark.
    static let playerSurface = SonaroPalette.surface
    static let playerCorner: CGFloat = 20
    static let spacing: CGFloat = 16
}

extension View {
    /// The page colour behind a list or form (instead of the system grouped greys).
    func sonaroPage() -> some View {
        scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
    }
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

/// Sonaro's signature record button, the same component on the home screen and in the recorder:
/// a white ring that never moves or resizes, and a red disc that morphs into a red rounded square
/// (stop) once the engine really records, and back into a disc when it stops (`RecordGlyph`).
///
/// The tap gets an instant answer (press scale and a light haptic) and the action starts at once;
/// nothing waits for an animation. While starting, the disc shrinks slightly under a spinner, so the
/// button never claims a recording that has not started; if starting fails the phase returns to
/// idle and the disc grows back. When recording really begins the ring gives one short pulse.
/// With Reduce Motion the morph is a quick cross-fade-length change and there is no pulse.
struct RecordButton: View {
    var phase: RecordButtonPhase
    var size: CGFloat = 76
    var action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @State private var taps = 0
    @State private var starts = 0

    var body: some View {
        Button {
            taps += 1
            action()
        } label: {
            ZStack {
                RecordGlyph(isStop: phase == .recording, size: size, red: Theme.record)
                    .scaleEffect(phase == .starting && !reduceMotion ? 0.96 : 1)
                if phase == .starting || phase == .saving {
                    ProgressView()
                        .tint(.white)
                        .controlSize(.regular)
                        .transition(.opacity)
                }
            }
            .keyframeAnimator(initialValue: 1.0, trigger: starts) { content, scale in
                content.scaleEffect(scale)
            } keyframes: { _ in
                SpringKeyframe(1.05, duration: 0.12)
                SpringKeyframe(1.0, duration: 0.24)
            }
            .frame(width: size, height: size)
            .opacity(isEnabled || phase != .idle ? 1 : 0.4)
            .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        .animation(reduceMotion ? .easeInOut(duration: 0.12) : .spring(response: 0.28, dampingFraction: 0.82), value: phase)
        .onChange(of: phase) { old, new in
            if new == .recording, old != .recording, !reduceMotion { starts += 1 }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
        .accessibilityLabel(label)
        .accessibilityIdentifier("record-button")
        .accessibilityValue(phase == .recording ? Text("Recording") : Text(verbatim: ""))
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

/// Round secondary control used beside the record button: a quiet fill of the panel's family.
struct RoundControl: View {
    var systemImage: String
    var label: LocalizedStringKey
    var size: CGFloat = 54
    var identifier: String?
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.title3.weight(.semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .background(Theme.fill, in: Circle())
        }
        .buttonStyle(PressableStyle())
        .foregroundStyle(Theme.textPrimary)
        .accessibilityLabel(Text(label))
        .accessibilityIdentifier(identifier ?? systemImage)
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
