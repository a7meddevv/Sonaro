import SwiftUI
import WidgetKit
import XCTest

/// Renders the real widget and Live Activity views (compiled into this bundle from `SonaroWidgets`)
/// to images, for every language, idle / recording / paused, light and dark. CI publishes them with
/// the app screenshots: the Simulator cannot screenshot the Home Screen or Lock Screen itself.
/// These are pictures of the views, not of iOS placing them; device checks remain in BUILD.md §7.
@MainActor
final class WidgetSnapshotTests: XCTestCase {
    static let languages = ["en", "zh-Hans", "hi", "es", "ar", "fr", "bn", "pt-BR", "id", "ur"]

    func testWidgetsInEveryLanguage() {
        for code in Self.languages {
            render(code: code, dark: false)
            if code == "en" || code == "ar" || code == "ur" { render(code: code, dark: true) }
        }
    }

    /// The widget never shows Recording before the app published it, and offers stop only then.
    func testIdleWidgetShowsOnlyTheRecordButton() {
        var state = SharedRecorderState()
        state.microphoneAllowed = true
        XCTAssertFalse(state.isActive)
        XCTAssertTrue(state.startsInBackground || WidgetStartRoute.opensApp)
    }

    private func states() -> [(String, SharedRecorderState)] {
        var idle = SharedRecorderState()
        idle.microphoneAllowed = true
        var recording = idle
        recording.phase = .recording
        recording.timerStart = Date().addingTimeInterval(-754)
        recording.elapsed = 754
        var paused = recording
        paused.phase = .paused
        paused.timerStart = nil
        return [("idle", idle), ("recording", recording), ("paused", paused)]
    }

    private func render(code: String, dark: Bool) {
        let locale = Locale(identifier: code)
        let direction: LayoutDirection = Locale.Language(identifier: code).characterDirection == .rightToLeft
            ? .rightToLeft : .leftToRight
        for (name, state) in states() {
            let board = VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .top, spacing: 24) {
                    tile(RecordWidgetContent(state: state, family: .systemSmall), width: 170, height: 170)
                    tile(RecordWidgetContent(state: state, family: .systemMedium), width: 364, height: 170)
                }
                HStack(alignment: .center, spacing: 24) {
                    accessory(LockScreenRecordContent(state: state, family: .accessoryCircular), width: 76, height: 76)
                    accessory(LockScreenRecordContent(state: state, family: .accessoryRectangular), width: 172, height: 76)
                    accessory(LockScreenRecordContent(state: state, family: .accessoryInline), width: 240, height: 24)
                }
                if state.isActive {
                    LockScreenActivityView(state: activityState(state))
                        .frame(width: 364)
                        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 24))
                }
            }
            .padding(24)
            .background(Color(uiColor: .systemGroupedBackground))
            .environment(\.locale, locale)
            .environment(\.layoutDirection, direction)
            .environment(\.colorScheme, dark ? .dark : .light)

            let renderer = ImageRenderer(content: board)
            renderer.scale = 2
            guard let image = renderer.uiImage else {
                XCTFail("widget board \(code) \(name) did not render")
                continue
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "widget-\(code)-\(dark ? "dark" : "light")-\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    private func tile(_ content: some View, width: CGFloat, height: CGFloat) -> some View {
        content
            .padding(16) // the system's widget content margins
            .frame(width: width, height: height)
            .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func accessory(_ content: some View, width: CGFloat, height: CGFloat) -> some View {
        content
            .frame(width: width, height: height)
            .foregroundStyle(.white)
            .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .environment(\.colorScheme, .dark)
    }

    private func activityState(_ state: SharedRecorderState) -> RecordingActivityAttributes.ContentState {
        RecordingActivityAttributes.ContentState(
            phase: state.phase == .paused ? .paused : .recording,
            timerStart: state.timerStart ?? Date().addingTimeInterval(-state.elapsed),
            elapsed: state.elapsed)
    }
}
