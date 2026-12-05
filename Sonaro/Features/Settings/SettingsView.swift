import LocalAuthentication
import SwiftUI

/// Few settings on purpose: recording quality is never a choice (it is always the best the input
/// delivers), so this screen is about the default mode, privacy facts and storage.
struct SettingsView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingEmpty = false

    private var library: RecordingLibrary { services.library }

    var body: some View {
        @Bindable var preferences = services.preferences
        NavigationStack {
            Form {
                Section {
                    Picker(selection: $preferences.defaultMode) {
                        ForEach(RecordingMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    } label: {
                        Label("Default mode", systemImage: "mic")
                    }
                } header: {
                    Text("Recording")
                } footer: {
                    Text("Every mode records uncompressed 32-bit float audio at the rate and channel count the microphone delivers. Studio Pure also asks the system for the least possible processing.")
                }

                Section {
                    Toggle(isOn: $preferences.showsTechnicalDetails) {
                        Label("Show levels while recording", systemImage: "chart.bar.xaxis")
                    }
                } header: {
                    Text("Advanced")
                } footer: {
                    Text("Adds peak and RMS meters per channel under the live waveform.")
                }

                Section {
                    LabeledContent {
                        Text(lockDescription)
                    } label: {
                        Label("App lock", systemImage: lockSymbol)
                    }
                    LabeledContent {
                        Text(verbatim: "AES-256-GCM")
                    } label: {
                        Label("Encryption", systemImage: "lock.shield")
                    }
                    LabeledContent {
                        Text("None")
                    } label: {
                        Label("Network access", systemImage: "network.slash")
                    }
                } header: {
                    Text("Privacy & Security")
                } footer: {
                    Text("Recordings are encrypted on this iPhone from the first sample, with a key protected by the Secure Enclave. Sonaro never connects to the internet and is not included in iCloud backups.")
                }

                Section {
                    LabeledContent("Recordings", value: library.active.count.formatted())
                    LabeledContent("Space used", value: totalSize.formatted(.byteCount(style: .file)))
                    Button(role: .destructive) {
                        confirmingEmpty = true
                    } label: {
                        Text("Empty Recently Deleted")
                    }
                    .disabled(library.recentlyDeleted.isEmpty)
                } header: {
                    Text("Storage")
                }

                Section {
                    LabeledContent("Version", value: version)
                } header: {
                    Text("About")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("done")
                }
            }
            .confirmationDialog("Erase all recordings in Recently Deleted?", isPresented: $confirmingEmpty,
                                titleVisibility: .visible) {
                Button("Erase \(library.recentlyDeleted.count) Recordings", role: .destructive) {
                    library.deletePermanently(Set(library.recentlyDeleted.map(\.id)))
                }
            } message: {
                Text("This cannot be undone.")
            }
        }
    }

    private var totalSize: Int64 {
        library.recordings.reduce(0) { $0 + $1.sizeBytes }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "–"
        let build = info?["CFBundleVersion"] as? String ?? "–"
        return "\(short) (\(build))"
    }

    private var lockSymbol: String {
        switch services.lock.biometry {
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .opticID: "opticid"
        default: "lock"
        }
    }

    private var lockDescription: String {
        if services.lock.availability == .noPasscode { return String(localized: "No passcode set") }
        switch services.lock.biometry {
        case .faceID: return String(localized: "Face ID")
        case .touchID: return String(localized: "Touch ID")
        case .opticID: return String(localized: "Optic ID")
        default: return String(localized: "Passcode")
        }
    }
}
