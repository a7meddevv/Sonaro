import AppIntents
import SwiftUI
import WidgetKit

/// Control Center / Lock Screen / Action Button control. A toggle whose value is the recorder state
/// the app last published, so it shows on only once recording has really started.
struct RecordControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: SharedRecorderState.controlKind, provider: RecorderControlValue()) { isRecording in
            ControlWidgetToggle("Record", isOn: isRecording, action: SetRecordingIntent()) { isOn in
                Label(isOn ? "Recording" : "Off", systemImage: isOn ? "stop.circle.fill" : "record.circle")
            }
            .tint(WidgetStyle.red)
        }
        .displayName("Record")
        .description("Starts a recording, or stops and saves the current one.")
    }
}

struct RecorderControlValue: ControlValueProvider {
    var previewValue: Bool { false }

    func currentValue() async throws -> Bool {
        SharedRecorderState.read().isActive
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
