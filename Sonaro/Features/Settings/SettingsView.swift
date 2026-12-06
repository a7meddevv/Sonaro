import LocalAuthentication
import SwiftUI
import UIKit

/// Few settings on purpose. No technical options: Sonaro always records the best the input delivers.
struct SettingsView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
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
                    // The app's language is the iOS per-app setting (Settings › Sonaro › Language):
                    // no second language system inside Sonaro.
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    } label: {
                        LabeledContent {
                            HStack(spacing: 6) {
                                Text(verbatim: AppLanguage.currentName)
                                Image(systemName: "arrow.up.forward")
                                    .font(.caption.weight(.semibold))
                                    .accessibilityHidden(true)
                            }
                            .foregroundStyle(.secondary)
                        } label: {
                            Text("Language")
                                .foregroundStyle(.primary)
                        }
                    }
                    .accessibilityIdentifier("language")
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

/// The ten languages Sonaro ships, all inside the app (nothing is downloaded). iOS picks one from
/// the person's preferred languages, or the per-app choice in Settings › Sonaro › Language;
/// anything else falls back to English.
enum AppLanguage {
    static let supported = ["en", "zh-Hans", "hi", "es", "ar", "fr", "bn", "pt-BR", "id", "ur"]

    /// The language the app is showing, named in that language ("العربية", "Español", "中文（简体）").
    static var currentName: String {
        let code = Bundle.main.preferredLocalizations.first ?? "en"
        return name(of: code)
    }

    static func name(of code: String) -> String {
        let locale = Locale(identifier: code)
        let name = locale.localizedString(forIdentifier: code) ?? code
        return name.prefix(1).uppercased(with: locale) + name.dropFirst()
    }
}
