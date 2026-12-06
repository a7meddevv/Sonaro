import SwiftUI
import WidgetKit

/// Sonaro's record mark, shared by the app's record button, the widgets and the Live Activity:
/// a white outer ring, a small even gap, and inside it a red disc that becomes a red rounded square
/// (stop) while recording. One flat shape: no gradient, shadow or glow.
///
/// The ring never changes size; only the inner shape morphs. The morph is a single rounded
/// rectangle whose size and corner radius animate together, so a disc turns into a square without a
/// cross-fade. On light backgrounds a hairline edges the ring so white on white never disappears.
struct RecordGlyph: View {
    var isStop: Bool
    var size: CGFloat
    var red: Color

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    /// Tinted and clear Home Screens render widgets as monochrome layers: no hairline there (it would
    /// become a tinted line); the ring and the accent-coloured disc keep the mark readable.
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let m = RecordGlyphMetrics(size: size)
        ZStack {
            Circle()
                .strokeBorder(Color.white, lineWidth: m.ring)
            if let edge {
                // Hairlines on both edges of the ring, only where the background is light.
                Circle().strokeBorder(edge, lineWidth: m.hairline)
                Circle().inset(by: m.ring - m.hairline).strokeBorder(edge, lineWidth: m.hairline)
            }
            RoundedRectangle(cornerRadius: isStop ? m.stopCorner : m.disc / 2, style: .circular)
                .fill(red)
                .frame(width: isStop ? m.stop : m.disc, height: isStop ? m.stop : m.disc)
                .widgetAccentable() // follows a tinted Home Screen; no effect in the app
        }
        .frame(width: size, height: size)
    }

    private var edge: Color? {
        guard colorScheme == .light, renderingMode == .fullColor else { return nil }
        return Color.black.opacity(contrast == .increased ? 0.4 : 0.2)
    }
}

/// Proportions of the record mark. The disc fills the ring's opening minus the gap; the stop
/// square is a little over half the disc, with softly rounded corners.
struct RecordGlyphMetrics {
    var size: CGFloat

    var ring: CGFloat { max(2, size * 0.065) }
    var gap: CGFloat { max(1.5, size * 0.045) }
    var hairline: CGFloat { 0.75 }
    var disc: CGFloat { size - 2 * (ring + gap) }
    var stop: CGFloat { size * 0.40 }
    var stopCorner: CGFloat { size * 0.085 }
}
