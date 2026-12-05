import AppIntents
import SwiftUI
import WidgetKit

/// Control Center / Lock Screen / Action Button control. A stateless button: the recording state is
/// shown by the system recording indicator and the Live Activity, never guessed here.
struct RecordControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.sonaro.recorder.control.record") {
            ControlWidgetButton(action: ToggleRecordingIntent()) {
                Label("Record / Stop", systemImage: "record.circle")
            }
        }
        .displayName("Record / Stop")
        .description("Starts a recording, or stops and saves the current one.")
    }
}

struct MarkerControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.sonaro.recorder.control.marker") {
            ControlWidgetButton(action: AddMarkerIntent()) {
                Label("Add Marker", systemImage: "flag.fill")
            }
        }
        .displayName("Add Marker")
        .description("Marks the current moment in the active recording.")
    }
}
