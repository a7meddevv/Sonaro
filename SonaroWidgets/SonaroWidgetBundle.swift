import SwiftUI
import WidgetKit

@main
struct SonaroWidgetBundle: WidgetBundle {
    var body: some Widget {
        RecordWidget()
        LockScreenRecordWidget()
        RecordControl()
        RecordingLiveActivity()
    }
}
