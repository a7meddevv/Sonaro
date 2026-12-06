import SwiftUI

/// Recordings of one collection. With `.all` this is the home screen: the list, search, and one tap
/// to folders and settings. A tap on a row opens its player inline, right below the name (one open
/// row in the whole app); selection exists only while editing.
struct RecordingsListView: View {
    let scope: LibraryScope

    @Environment(AppServices.self) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var editMode = EditMode.inactive
    @State private var selection = Set<UUID>()
    @State private var pendingErasure: Set<UUID>?
    @State private var renaming: UUID?
    @State private var renameText = ""
    @State private var creatingFolder = false
    @State private var renamingFolder: RecordingFolder?
    @State private var deletingFolder: RecordingFolder?
    @State private var folderName = ""
    @State private var moveTargets = Set<UUID>()
    @State private var showingSettings = false
    @State private var editingDetails: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var library: RecordingLibrary { services.library }
    private var isEditing: Bool { editMode.isEditing }
    private var inRecentlyDeleted: Bool { scope == .recentlyDeleted }
    private var isHome: Bool { scope == .all }

    private var scoped: [RecordingSummary] {
        switch scope {
        case .all: library.active
        case .favorites: library.active.filter(\.info.isFavorite)
        case .folder(let id): library.active.filter { $0.info.folderID == id }
        case .recentlyDeleted: library.recentlyDeleted
        }
    }

    private var filtered: [RecordingSummary] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return scoped }
        return scoped.filter { $0.matches(query, folderName: library.folder($0.info.folderID)?.name) }
    }

    private var folder: RecordingFolder? {
        if case .folder(let id) = scope { return library.folder(id) }
        return nil
    }

    var body: some View {
        withDialogs
            .modifier(FolderDialogs(creating: $creatingFolder, renaming: $renamingFolder, deleting: $deletingFolder,
                                    name: $folderName, moving: moveTargets,
                                    onDeleted: { _ in dismiss() }))
            .onChange(of: creatingFolder) { _, isCreating in
                if !isCreating {
                    selection.subtract(moveTargets)
                    moveTargets = []
                }
            }
    }

    // MARK: - Layers (kept small for the type checker)

    private var list: some View {
        List(selection: isEditing ? $selection : nil) {
            if inRecentlyDeleted && !scoped.isEmpty {
                Text("Recordings are erased 30 days after you delete them. Until then you can restore them.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .listRowSeparator(.hidden)
            }
            ForEach(filtered) { recording in
                row(for: recording)
            }
        }
        .listStyle(.plain)
        .environment(\.editMode, $editMode)
        .animation(.default, value: filtered.map(\.id))
    }

    private func row(for recording: RecordingSummary) -> some View {
        RecordingCell(recording: recording, erasureDate: library.erasureDate(of: recording),
                      isExpanded: !isEditing && services.inline.isExpanded(recording.id), isEditing: isEditing,
                      onToggle: { toggle(recording) }) {
            contextActions(for: recording)
        }
        .swipeActions(edge: .leading) { leadingActions(for: recording) }
        .swipeActions(edge: .trailing) { trailingActions(for: recording) }
        .contextMenu { contextActions(for: recording) }
    }

    private var chrome: some View {
        list
            .overlay { emptyState }
            .navigationTitle(title)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: isHome ? .always : .automatic),
                        prompt: Text("Search"))
            .refreshable { await services.refreshLibrary() }
            .toolbar { toolbarContent }
            .sheet(isPresented: $showingSettings) { SettingsView() }
            .sheet(isPresented: present($editingDetails)) {
                if let id = editingDetails { EditRecordingView(recordingID: id) }
            }
            .onChange(of: scope) { selection.removeAll() }
            .onChange(of: isEditing) { _, editing in
                if editing { services.inline.collapse(services: services) }
            }
    }

    private var withDialogs: some View {
        chrome
            .confirmationDialog(erasureTitle, isPresented: present($pendingErasure), titleVisibility: .visible) {
                Button("Delete Permanently", role: .destructive) {
                    if let ids = pendingErasure { erase(ids) }
                    pendingErasure = nil
                }
            } message: {
                Text("The audio and its encryption key are erased. This cannot be undone.")
            }
            .alert("Rename Recording", isPresented: present($renaming)) {
                TextField("Name", text: $renameText)
                Button("Save") {
                    if let id = renaming { library.rename(id, to: renameText) }
                }
                .accessibilityIdentifier("rename-save")
                Button("Cancel", role: .cancel) {}
            }
    }

    // MARK: - Title and toolbar

    private var title: Text {
        switch scope {
        case .all: Text("Recordings")
        case .favorites: Text("Favorites")
        case .folder: Text(folder?.name ?? "")
        case .recentlyDeleted: Text("Recently Deleted")
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if isHome {
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink(value: Route.library) {
                    Image(systemName: "folder")
                }
                .accessibilityLabel(Text("Folders"))
                .accessibilityIdentifier("library")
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
        ToolbarItem(placement: .topBarTrailing) {
            if !scoped.isEmpty {
                Button {
                    withAnimation {
                        editMode = isEditing ? .inactive : .active
                        selection.removeAll()
                    }
                } label: {
                    isEditing ? Text("Done").fontWeight(.semibold) : Text("Select")
                }
            }
        }
        if let folder {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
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
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel(Text("Folder options"))
            }
        }
        ToolbarItemGroup(placement: .bottomBar) {
            if isEditing {
                editingActions
            } else if inRecentlyDeleted && !scoped.isEmpty {
                Spacer()
                Button("Delete All", role: .destructive) {
                    pendingErasure = Set(scoped.map(\.id))
                }
            }
        }
    }

    @ViewBuilder
    private var editingActions: some View {
        if inRecentlyDeleted {
            Button("Restore") {
                restore(selection)
                selection.removeAll()
            }
            .disabled(selection.isEmpty)
            Spacer()
            Button("Delete", role: .destructive) {
                pendingErasure = selection
            }
            .disabled(selection.isEmpty)
        } else {
            moveMenu(for: selection)
                .disabled(selection.isEmpty)
            Spacer()
            Button("Delete", role: .destructive) {
                moveToRecentlyDeleted(selection)
            }
            .disabled(selection.isEmpty)
        }
    }

    private func moveMenu(for ids: Set<UUID>) -> some View {
        Menu {
            Button {
                library.move(ids, to: nil)
                selection.subtract(ids)
            } label: {
                Label("No Folder", systemImage: "tray")
            }
            ForEach(library.folders) { folder in
                Button {
                    library.move(ids, to: folder.id)
                    selection.subtract(ids)
                } label: {
                    Label(folder.name, systemImage: "folder")
                }
            }
            Divider()
            Button {
                moveTargets = ids
                folderName = ""
                creatingFolder = true
            } label: {
                Label("New Folder…", systemImage: "folder.badge.plus")
            }
        } label: {
            Label("Move to Folder", systemImage: "folder")
        }
    }

    // MARK: - Row actions

    @ViewBuilder
    private func leadingActions(for recording: RecordingSummary) -> some View {
        if recording.isDeleted {
            Button {
                restore([recording.id])
            } label: {
                Label("Restore", systemImage: "arrow.uturn.backward")
            }
            .tint(.blue)
        } else {
            Button {
                library.setFavorite([recording.id], !recording.info.isFavorite)
            } label: {
                favoriteLabel(recording.info.isFavorite)
            }
            .tint(Theme.favorite)
            Button {
                beginRename(recording)
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            .tint(.indigo)
        }
    }

    private func beginRename(_ recording: RecordingSummary) {
        renameText = recording.title
        renaming = recording.id
    }

    @ViewBuilder
    private func trailingActions(for recording: RecordingSummary) -> some View {
        if recording.isDeleted {
            Button(role: .destructive) {
                pendingErasure = [recording.id]
            } label: {
                Label("Delete Permanently", systemImage: "trash")
            }
        } else {
            Button(role: .destructive) {
                moveToRecentlyDeleted([recording.id])
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func contextActions(for recording: RecordingSummary) -> some View {
        if recording.isDeleted {
            Button {
                restore([recording.id])
            } label: {
                Label("Restore", systemImage: "arrow.uturn.backward")
            }
            Button(role: .destructive) {
                pendingErasure = [recording.id]
            } label: {
                Label("Delete Permanently", systemImage: "trash")
            }
        } else {
            Button {
                beginRename(recording)
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            Button {
                library.setFavorite([recording.id], !recording.info.isFavorite)
            } label: {
                favoriteLabel(recording.info.isFavorite)
            }
            moveMenu(for: [recording.id])
            Button {
                editingDetails = recording.id
            } label: {
                Label("Tags", systemImage: "number")
            }
            .accessibilityIdentifier("edit-details")
            Button {
                services.sharing.share(recording, services: services)
            } label: {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            .disabled(recording.integrity == .unreadable)
            Divider()
            Button(role: .destructive) {
                moveToRecentlyDeleted([recording.id])
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private func favoriteLabel(_ isFavorite: Bool) -> Label<Text, Image> {
        isFavorite ? Label("Unfavorite", systemImage: "star.slash") : Label("Favorite", systemImage: "star")
    }

    // MARK: - Empty state

    @ViewBuilder
    private var emptyState: some View {
        if !search.isEmpty && filtered.isEmpty {
            ContentUnavailableView.search(text: search)
        } else if scoped.isEmpty && !library.isLoading {
            switch scope {
            case .all:
                ContentUnavailableView {
                    Label("No Recordings", systemImage: "waveform")
                } description: {
                    Text("Tap the record button to start.")
                }
            case .favorites:
                ContentUnavailableView {
                    Label("No Favorites", systemImage: "star")
                } description: {
                    Text("Swipe a recording or use its menu to mark it as a favorite.")
                }
            case .folder:
                ContentUnavailableView {
                    Label("Empty Folder", systemImage: "folder")
                } description: {
                    Text("Move recordings here from their menu.")
                }
            case .recentlyDeleted:
                ContentUnavailableView {
                    Label("No Recently Deleted Recordings", systemImage: "trash")
                } description: {
                    Text("Deleted recordings stay here for 30 days.")
                }
            }
        }
    }

    // MARK: - Helpers

    private var erasureTitle: Text {
        let count = pendingErasure?.count ?? 0
        return count > 1 ? Text("Delete \(count) recordings?") : Text("Delete recording?")
    }

    /// Opens or closes the row's player with a short animation (none with Reduce Motion).
    private func toggle(_ recording: RecordingSummary) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) {
            services.inline.toggle(recording, services: services)
        }
    }

    private func moveToRecentlyDeleted(_ ids: Set<UUID>) {
        withAnimation { services.inline.forget(ids, services: services) }
        library.moveToRecentlyDeleted(ids)
        selection.subtract(ids)
    }

    private func restore(_ ids: Set<UUID>) {
        withAnimation { services.inline.forget(ids, services: services) }
        library.restore(ids)
    }

    private func erase(_ ids: Set<UUID>) {
        withAnimation { services.inline.forget(ids, services: services) }
        library.deletePermanently(ids)
        selection.subtract(ids)
    }

    private func present<T>(_ value: Binding<T?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }
}
