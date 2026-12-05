import LocalAuthentication
import SwiftUI

/// Few settings on purpose. Technical facts live under Advanced, out of the way.
struct SettingsView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingEmpty = false
    @State private var changingFaceID = false
    @State private var faceIDError: String?

    private var library: RecordingLibrary { services.library }

    var body: some View {
        @Bindable var preferences = services.preferences
        NavigationStack {
            Form {
                Section {
                    Toggle(isOn: faceIDBinding) {
                        Label(biometryName, systemImage: biometrySymbol)
                    }
                    .disabled(changingFaceID || services.lock.availability == .noPasscode)
                    .accessibilityIdentifier("faceid-toggle")
                    if services.faceIDEnabled {
                        Picker(selection: $preferences.autoLock) {
                            ForEach(AutoLock.allCases) { option in
                                Text(option.title).tag(option)
                            }
                        } label: {
                            Text("Require \(biometryName)")
                        }
                    }
                } footer: {
                    if services.lock.availability == .noPasscode {
                        Text("Set a passcode for this iPhone to use \(biometryName).")
                    } else if let faceIDError {
                        Text(faceIDError).foregroundStyle(Theme.record)
                    }
                }

                Section {
                    Picker(selection: $preferences.defaultMode) {
                        ForEach(RecordingMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    } label: {
                        Text("Recording mode")
                    }
                } footer: {
                    Text(preferences.defaultMode.explanation)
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
                }

                Section {
                    NavigationLink {
                        AdvancedSettingsView()
                    } label: {
                        Text("Advanced")
                    }
                    .accessibilityIdentifier("advanced")
                    LabeledContent("Version", value: version)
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

    private var faceIDBinding: Binding<Bool> {
        Binding(get: { services.faceIDEnabled }, set: { enabled in
            guard !changingFaceID else { return }
            changingFaceID = true
            faceIDError = nil
            Task {
                defer { changingFaceID = false }
                do {
                    try await services.setFaceID(enabled)
                } catch AppServices.FaceIDChangeError.recordingInProgress {
                    faceIDError = String(localized: "Stop the current recording first.")
                } catch AppServices.FaceIDChangeError.passcodeRequired {
                    faceIDError = String(localized: "Set a passcode for this iPhone first.")
                } catch AppServices.FaceIDChangeError.cancelled {
                    faceIDError = nil
                } catch {
                    faceIDError = String(localized: "The setting could not be changed. Your recordings are unchanged.")
                }
            }
        })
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

    private var biometrySymbol: String {
        switch services.lock.biometry {
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .opticID: "opticid"
        default: "lock"
        }
    }

    private var biometryName: String {
        switch services.lock.biometry {
        case .faceID: String(localized: "Face ID")
        case .touchID: String(localized: "Touch ID")
        case .opticID: String(localized: "Optic ID")
        default: String(localized: "Passcode")
        }
    }
}

/// Facts for people who want them; nothing here is needed to use Sonaro.
private struct AdvancedSettingsView: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        Form {
            Section {
                LabeledContent("Audio format", value: String(localized: "Linear PCM, 32-bit float"))
                LabeledContent("Sample rate and channels", value: String(localized: "As delivered by the microphone"))
            } header: {
                Text("Recording")
            }
            Section {
                LabeledContent("Encryption") { Text(verbatim: "AES-256-GCM") }
                LabeledContent("Key storage", value: services.keyStore.usesSecureEnclave
                               ? String(localized: "Secure Enclave") : String(localized: "Keychain (Simulator)"))
                LabeledContent("Library access", value: services.faceIDEnabled
                               ? String(localized: "Needs authentication") : String(localized: "When iPhone is unlocked"))
                LabeledContent("Network access", value: String(localized: "None"))
                LabeledContent("iCloud backup", value: String(localized: "Excluded"))
            } header: {
                Text("Security")
            } footer: {
                Text("Recordings are always encrypted on this iPhone. Face ID decides only whether opening them also needs authentication.")
            }
        }
        .navigationTitle("Advanced")
        .navigationBarTitleDisplayMode(.inline)
    }
}
