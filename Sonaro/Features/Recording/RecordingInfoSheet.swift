import SwiftUI

/// Advanced information about the recording in progress: what the hardware actually delivers.
struct RecordingInfoSheet: View {
    @Environment(AppServices.self) private var services
    @Environment(\.dismiss) private var dismiss

    private var engine: ProfessionalAudioEngine { services.engine }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TimelineView(.animation(minimumInterval: 1.0 / 20, paused: engine.state != .recording)) { _ in
                        LevelMetersView(snapshot: engine.monitor.snapshot())
                            .padding(.vertical, 6)
                    }
                } header: {
                    Text("Levels")
                }
                Section {
                    if let format = engine.captureFormat {
                        LabeledContent("Sample rate", value: AudioFormatText.sampleRate(format.sampleRate))
                        LabeledContent("Channels", value: AudioFormatText.channels(format.channelCount))
                    }
                    LabeledContent("Format", value: String(localized: "32-bit float PCM · encrypted"))
                    LabeledContent("Mode") { Text(engine.mode.title) }
                } header: {
                    Text("Audio")
                } footer: {
                    Text("Recorded exactly as the microphone delivers it: no compression, no resampling, no processing.")
                }
                Section {
                    if let input = engine.input {
                        LabeledContent("Input", value: input.portName)
                        if let source = input.dataSourceName {
                            LabeledContent("Microphone", value: source)
                        }
                    }
                    LabeledContent("Markers", value: engine.markerCount.formatted())
                    if engine.segmentCount > 1 {
                        LabeledContent("Segments", value: engine.segmentCount.formatted())
                    }
                } header: {
                    Text("Session")
                }
                Section {
                    LabeledContent("Encryption", value: "AES-256-GCM")
                } footer: {
                    Text("Audio is encrypted before it reaches storage and never leaves this iPhone.")
                }
            }
            .navigationTitle("Recording Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
