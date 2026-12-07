import SwiftUI

/// The watch's view of Sonaro's colour tokens (always dark on watchOS). Same red as the iPhone.
enum Theme {
    static let record = SonaroPalette.record
    static let waveformRest = SonaroPalette.waveformRest
    static let surface = SonaroPalette.surface
    static let fill = SonaroPalette.fill
    static let textPrimary = SonaroPalette.textPrimary
    static let textSecondary = SonaroPalette.textSecondary
}

enum WatchFormat {
    /// 0:07, 1:02:03 (no hundredths).
    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// 0:07.42 — the recorder's timer.
    static func clockWithHundredths(_ seconds: TimeInterval) -> (main: String, fraction: String) {
        let value = max(0, seconds)
        let hundredths = Int((value - value.rounded(.down)) * 100)
        return (clock(value), String(format: ".%02d", hundredths))
    }
}
