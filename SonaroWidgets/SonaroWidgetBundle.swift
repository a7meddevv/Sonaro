import SwiftUI
import WidgetKit

@main
struct SonaroWidgetBundle: WidgetBundle {
    var body: some Widget {
        RecordWidget()
        LockScreenRecordWidget()
        RecordControl()
        MarkerControl()
        RecordingLiveActivity()
    }
}

enum WidgetStyle {
    static let red = Color(red: 1.0, green: 0.271, blue: 0.227)
}
