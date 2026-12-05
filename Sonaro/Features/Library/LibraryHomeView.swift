import SwiftUI

/// Library root: the fixed collections, then the user's folders. Searching here looks through
/// every recording that is not in Recently Deleted.
struct LibraryHomeView: View {
    @Environment(AppServices.self) private var services
    @State private var search = ""
    @State private var showingSettings = false
    @State private var creatingFolder = false
    @State private var renamingFolder: RecordingFolder?
    @State private var deletingFolder: RecordingFolder?
    @State private var folderName = ""

    private var library: RecordingLibrary { services.library }
    private var query: String { search.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        content
            .navigationTitle("Library")
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search recordings"))
            .refreshable { await services.refreshLibrary() }
            .toolbar { toolbar }
            .sheet(isPresented: $showingSettings) { SettingsView() }
            .modifier(FolderDialogs(creating: $creatingFolder, renaming: $renamingFolder,
                                    deleting: $deletingFolder, name: $folderName))
            .libraryStatusAlerts(library)
    }

    @ViewBuilder
    private var content: some View {
        if query.isEmpty {
            collections
        } else {
            SearchResultsList(query: query)
        }
    }

    private var collections: some View {
        List {
            Section {
                collectionLink(.all, title: "All Recordings", symbol: "waveform", tint: Theme.record,
                               count: library.active.count)
                collectionLink(.favorites, title: "Favorites", symbol: "star.fill", tint: Theme.favorite,
                               count: library.active.filter(\.info.isFavorite).count)
                collectionLink(.recentlyDeleted, title: "Recently Deleted", symbol: "trash", tint: .secondary,
                               count: library.recentlyDeleted.count)
            }
            Section {
                ForEach(library.folders) { folder in
                    folderLink(folder)
                }
                Button {
                    folderName = ""
                    creatingFolder = true
                } label: {
                    Label("New Folder", systemImage: "folder.badge.plus")
                }
            } header: {
                Text("Folders")
            }
            if services.lock.availability == .noPasscode && !DebugSeed.isActive {
                Section {
                    Label("This iPhone has no passcode. Set one in Settings so your recordings can be protected.",
                          systemImage: "lock.open.trianglebadge.exclamationmark")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func collectionLink(_ scope: LibraryScope, title: LocalizedStringKey, symbol: String, tint: Color,
                                count: Int) -> some View {
        NavigationLink(value: Route.scope(scope)) {
            LabeledContent {
                Text(count, format: .number)
            } label: {
                Label {
                    Text(title)
                } icon: {
                    Image(systemName: symbol).foregroundStyle(tint)
                }
            }
        }
        .accessibilityIdentifier("scope-\(scope.testName)")
    }

    private func folderLink(_ folder: RecordingFolder) -> some View {
        NavigationLink(value: Route.scope(.folder(folder.id))) {
            LabeledContent {
                Text(library.active.filter { $0.info.folderID == folder.id }.count, format: .number)
            } label: {
                Label(folder.name, systemImage: "folder")
            }
        }
        .accessibilityIdentifier("folder-\(folder.name)")
        .swipeActions {
            Button(role: .destructive) {
                deletingFolder = folder
            } label: {
                Label("Delete Folder", systemImage: "trash")
            }
            Button {
                folderName = folder.name
                renamingFolder = folder
            } label: {
                Label("Rename", systemImage: "pencil")
            }
        }
        .contextMenu {
            Button {
                folderName = folder.name
                renamingFolder = folder
            } label: {
                Label("Rename Folder…", systemImage: "pencil")
            }
            Button(role: .destructive) {
                deletingFolder = folder
            } label: {
                Label("Delete Folder", systemImage: "trash")
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                services.lockNow()
            } label: {
                Image(systemName: "lock")
            }
            .accessibilityLabel(Text("Lock recordings"))
            .accessibilityIdentifier("lock")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                showingSettings = true
            } label: {
                Image(systemName: "gearshape")
            }
            .accessibilityLabel(Text("Settings"))
            .accessibilityIdentifier("settings")
        }
    }
}

/// Recordings matching a search, across the library (Recently Deleted excluded).
struct SearchResultsList: View {
    var query: String
    @Environment(AppServices.self) private var services

    private var results: [RecordingSummary] {
        let library = services.library
        return library.active.filter { $0.matches(query, folderName: library.folder($0.info.folderID)?.name) }
    }

    var body: some View {
        List {
            ForEach(results) { recording in
                NavigationLink(value: Route.recording(recording.id)) {
                    RecordingRow(recording: recording,
                                 folderName: services.library.folder(recording.info.folderID)?.name)
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if results.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
    }
}

/// Create, rename and delete folder dialogs, shared by the library screens.
struct FolderDialogs: ViewModifier {
    @Binding var creating: Bool
    @Binding var renaming: RecordingFolder?
    @Binding var deleting: RecordingFolder?
    @Binding var name: String
    /// Recordings to move into a newly created folder.
    var moving: Set<UUID> = []
    var onDeleted: (UUID) -> Void = { _ in }

    @Environment(AppServices.self) private var services

    func body(content: Content) -> some View {
        content
            .alert("New Folder", isPresented: $creating) {
                TextField("Name", text: $name)
                Button("Create") {
                    if let folder = services.library.createFolder(named: name), !moving.isEmpty {
                        services.library.move(moving, to: folder.id)
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Rename Folder", isPresented: present($renaming)) {
                TextField("Name", text: $name)
                Button("Save") {
                    if let folder = renaming { services.library.renameFolder(folder.id, to: name) }
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Delete this folder?", isPresented: present($deleting), titleVisibility: .visible) {
                Button("Delete Folder", role: .destructive) {
                    if let folder = deleting {
                        onDeleted(folder.id)
                        services.library.deleteFolder(folder.id)
                    }
                }
            } message: {
                Text("Recordings in it stay in your library.")
            }
    }

    private func present(_ value: Binding<RecordingFolder?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }
}

extension View {
    /// Alerts for an unreadable organisation index and failed saves.
    func libraryStatusAlerts(_ library: RecordingLibrary) -> some View {
        modifier(LibraryStatusAlerts(library: library))
    }
}

private struct LibraryStatusAlerts: ViewModifier {
    @Bindable var library: RecordingLibrary

    func body(content: Content) -> some View {
        content
            .alert("Your library organisation could not be read", isPresented: $library.indexWasReset) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Titles, folders and tags were reset. Your recordings are not affected. The unreadable file was kept.")
            }
            .alert("Changes could not be saved", isPresented: $library.saveFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Your last change to titles, folders or tags may be lost when the app closes.")
            }
    }
}
