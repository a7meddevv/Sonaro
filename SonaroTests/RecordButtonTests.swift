import SwiftUI
import Testing
@testable import Sonaro

/// Proportions of Sonaro's record mark (`RecordGlyph`), shared by the app, widgets and Live Activity.
@Suite("Record button")
struct RecordButtonTests {
    @Test(arguments: [44.0, 58.0, 76.0, 100.0])
    func ringStaysAndShapesFitInside(size: Double) {
        let m = RecordGlyphMetrics(size: CGFloat(size))
        // The disc fills the ring's opening minus an even gap on every side.
        #expect(abs(m.disc + 2 * (m.ring + m.gap) - CGFloat(size)) < 0.0001)
        #expect(m.gap > 0 && m.ring > m.hairline)
        // The stop square is smaller than the disc, so the morph never touches the ring.
        #expect(m.stop < m.disc)
        #expect(m.stopCorner > 0 && m.stopCorner < m.stop / 2)
    }
}
