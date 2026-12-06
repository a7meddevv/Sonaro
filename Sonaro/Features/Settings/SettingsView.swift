import SwiftUI
import UIKit

/// Few settings on purpose. No technical options: Sonaro always records the best the input delivers.
struct SettingsView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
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
                        Text("Recording mode")
                    }
                } footer: {
                    Text(preferences.defaultMode.explanation)
                }
                .listRowBackground(Theme.surface)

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
                .listRowBackground(Theme.surface)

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
                .listRowBackground(Theme.surface)
            }
            .sonaroPage()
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
