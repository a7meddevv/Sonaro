import SwiftUI
#if canImport(UIKit) && !os(watchOS)
import UIKit
#endif

/// Sonaro's semantic colours (1.0 (10)), shared by the app, the widgets and the Live Activity.
/// Screens use these tokens, never raw colours.
///
/// Dark: near-black neutrals a few steps apart (no light grey panels floating on black), so the
/// open player, the recorder and grouped rows read as quiet layers of the same surface.
/// Light: not an inversion of dark: a soft off-white page with white layers, neutral text and the
/// same record red, slightly deeper for contrast on white.
/// Increased Contrast gets stronger separators and secondary text.
enum SonaroPalette {
    /// The page behind lists and screens.
    static let background = dynamic(light: 0xF6F6F8, dark: 0x0B0B0D)
    /// One layer up: the open player, grouped rows, the recorder panel.
    static let surface = dynamic(light: 0xFFFFFF, dark: 0x151517)
    /// Small fills on a surface: speed capsule, secondary round buttons, search field.
    static let fill = dynamic(light: 0xEDEDF1, dark: 0x222226)
    static let separator = dynamic(light: 0xE2E2E7, dark: 0x26262A, lightHigh: 0xC4C4CB, darkHigh: 0x3C3C42)
    static let textPrimary = dynamic(light: 0x111113, dark: 0xF5F5F7)
    static let textSecondary = dynamic(light: 0x6B6B73, dark: 0x98989F, lightHigh: 0x4E4E55, darkHigh: 0xB8B8BF)
    /// Bars of a waveform that have not played yet (played bars use `record`).
    static let waveformRest = dynamic(light: 0xC6C6CD, dark: 0x3A3A40, lightHigh: 0x9A9AA2, darkHigh: 0x5A5A61)
    /// The record accent: the record button, recording state, played waveform, flags.
    static let record = dynamic(light: 0xCF261E, dark: 0xFF453A) // light 4.9:1 on the page (1.0 (11))
    static let favorite = dynamic(light: 0xA87200, dark: 0xFFC83D) // light 3.8:1 (icon), was 2.0:1

    #if os(watchOS)
    /// watchOS is always dark (black background): the dark values, no dynamic provider there.
    private static func dynamic(light: UInt32, dark: UInt32, lightHigh: UInt32? = nil, darkHigh: UInt32? = nil) -> Color {
        Color(red: Double((dark >> 16) & 0xFF) / 255, green: Double((dark >> 8) & 0xFF) / 255,
              blue: Double(dark & 0xFF) / 255)
    }
    #else
    private static func dynamic(light: UInt32, dark: UInt32, lightHigh: UInt32? = nil, darkHigh: UInt32? = nil) -> Color {
        Color(uiColor: UIColor { traits in
            let high = traits.accessibilityContrast == .high
            let value = traits.userInterfaceStyle == .dark ? (high ? darkHigh ?? dark : dark)
                                                           : (high ? lightHigh ?? light : light)
            return UIColor(red: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                           blue: CGFloat(value & 0xFF) / 255, alpha: 1)
        })
    }
    #endif
}
