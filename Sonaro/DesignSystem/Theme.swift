import SwiftUI

enum Theme {
    static let record = Color("RecordRed")
    static let panelCorner: CGFloat = 28
}

/// The signature control: a ring with a red core that morphs from circle (record) to rounded square (stop).
struct RecordButton: View {
    var isRecording: Bool
    var size: CGFloat = 76
    var action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .strokeBorder(.primary.opacity(0.85), lineWidth: 4)
                RoundedRectangle(cornerRadius: isRecording ? size * 0.09 : size * 0.4, style: .continuous)
                    .fill(Theme.record)
                    .frame(width: isRecording ? size * 0.38 : size * 0.8,
                           height: isRecording ? size * 0.38 : size * 0.8)
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8), value: isRecording)
        .accessibilityLabel(isRecording ? Text("Stop and save recording") : Text("Start recording"))
        .accessibilityAddTraits(.isButton)
    }
}

/// Round secondary control used beside the record button.
struct CircleIconButton: View {
    var systemImage: String
    var label: LocalizedStringKey
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.title3.weight(.semibold))
                .frame(width: 52, height: 52)
                .background(.fill.tertiary, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }
}

extension TimeInterval {
    /// 0:07, 12:34, 1:02:03 — localized digits.
    var clockString: String {
        let duration = Duration.seconds(max(0, self))
        return self >= 3600
            ? duration.formatted(.time(pattern: .hourMinuteSecond))
            : duration.formatted(.time(pattern: .minuteSecond))
    }

    /// Clock with tenths, for the live recording display.
    var preciseClockString: String {
        let duration = Duration.seconds(max(0, self))
        return self >= 3600
            ? duration.formatted(.time(pattern: .hourMinuteSecond(padHourToLength: 1, fractionalSecondsLength: 1)))
            : duration.formatted(.time(pattern: .minuteSecond(padMinuteToLength: 2, fractionalSecondsLength: 1)))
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
