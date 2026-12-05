import SwiftUI

/// Favorites, Recently Deleted and the user's folders. One tap from the recordings list.
struct LibraryHomeView: View {
    @Environment(AppServices.self) private var services
    @State private var creatingFolder = false
    @State private var renamingFolder: RecordingFolder?
    @State private var deletingFolder: RecordingFolder?
    @State private var folderName = ""

    private var library: RecordingLibrary { services.library }

    var body: some View {
        collections
            .navigationTitle("Folders")
            .refreshable { await services.refreshLibrary() }
            .modifier(FolderDialogs(creating: $creatingFolder, renaming: $renamingFolder,
                                    deleting: $deletingFolder, name: $folderName))
    }

    private var collections: some View {
        List {
            Section {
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
