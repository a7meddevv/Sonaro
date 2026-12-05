import SwiftUI

/// Which part of the library the list shows. Chosen from the title menu.
enum LibraryScope: Hashable {
    case all
    case favorites
    case folder(UUID)
    case recentlyDeleted
}

struct RecordingsListView: View {
    @Environment(AppServices.self) private var services
    @State private var scope = LibraryScope.all
    @State private var search = ""
    @State private var selection = Set<UUID>()
    @State private var pendingErasure: Set<UUID>?
    @State private var renaming: UUID?
    @State private var renameText = ""
    @State private var creatingFolder = false
    @State private var folderMoveTargets = Set<UUID>()
    @State private var folderName = ""
    @State private var renamingFolder = false
    @State private var confirmingFolderDeletion = false
    @Environment(\.editMode) private var editMode

    private var library: RecordingLibrary { services.library }
    private var isEditing: Bool { editMode?.wrappedValue.isEditing == true }
    private var inRecentlyDeleted: Bool { scope == .recentlyDeleted }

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

    private var currentFolder: RecordingFolder? {
        if case .folder(let id) = scope { return library.folder(id) }
        return nil
    }

    // The screen is built in layers so each expression stays small enough for the type checker.
    var body: some View {
        withFolderDialogs
            .alert("Your library organisation could not be read", isPresented: indexResetBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Titles, folders and tags were reset. Your recordings are not affected. The unreadable file was kept.")
            }
            .alert("Changes could not be saved", isPresented: saveFailedBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Your last change to titles, folders or tags may be lost when the app closes.")
            }
    }

    private var libraryList: some View {
        List(selection: $selection) {
            notices
            ForEach(filtered) { recording in
                row(for: recording)
            }
        }
        .listStyle(.plain)
    }

    private func row(for recording: RecordingSummary) -> some View {
        NavigationLink(value: recording.id) {
            RecordingRow(recording: recording, folderName: folderLabel(for: recording),
                         erasureDate: library.erasureDate(of: recording))
        }
        .swipeActions(edge: .leading) { leadingActions(for: recording) }
        .swipeActions(edge: .trailing) { trailingActions(for: recording) }
        .contextMenu { contextActions(for: recording) }
    }

    /// The folder is shown on rows only in the All view; inside a folder it would be redundant.
    private func folderLabel(for recording: RecordingSummary) -> String? {
        guard scope == .all else { return nil }
        return library.folder(recording.info.folderID)?.name
    }

    private var navigationChrome: some View {
        libraryList
            .overlay { emptyState }
            .navigationTitle(scopeTitle)
            .toolbarTitleMenu { titleMenu }
            .searchable(text: $search, prompt: Text("Search titles, tags and folders"))
            .refreshable { await services.refreshLibrary() }
            .toolbar { toolbarContent }
            .navigationDestination(for: UUID.self) { id in
                if let recording = library.recording(id) {
                    RecordingDetailView(recording: recording)
                }
            }
            .onChange(of: library.folders) {
                if case .folder = scope, currentFolder == nil { scope = .all }
            }
            .onChange(of: scope) {
                selection.removeAll()
                editMode?.wrappedValue = .inactive
            }
    }

    private var withRecordingDialogs: some View {
        navigationChrome
            .confirmationDialog(erasureTitle, isPresented: isPresented($pendingErasure), titleVisibility: .visible) {
                Button("Delete Permanently", role: .destructive) {
                    if let ids = pendingErasure { erase(ids) }
                    pendingErasure = nil
                }
            } message: {
                Text("The audio and its encryption key are erased. This cannot be undone.")
            }
            .alert("Rename Recording", isPresented: isPresented($renaming)) {
                TextField("Name", text: $renameText)
                Button("Save") {
                    if let id = renaming { library.rename(id, to: renameText) }
                }
                Button("Cancel", role: .cancel) {}
            }
    }

    private var withFolderDialogs: some View {
        withRecordingDialogs
            .alert("New Folder", isPresented: $creatingFolder) {
                TextField("Name", text: $folderName)
                Button("Create") { createFolder() }
                Button("Cancel", role: .cancel) { folderMoveTargets = [] }
            }
            .alert("Rename Folder", isPresented: $renamingFolder) {
                TextField("Name", text: $folderName)
                Button("Save") {
                    if let folder = currentFolder { library.renameFolder(folder.id, to: folderName) }
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Delete this folder?", isPresented: $confirmingFolderDeletion, titleVisibility: .visible) {
                Button("Delete Folder", role: .destructive) { deleteCurrentFolder() }
            } message: {
                Text("Recordings in it stay in your library.")
            }
    }

    private var indexResetBinding: Binding<Bool> {
        Binding(get: { library.indexWasReset }, set: { library.indexWasReset = $0 })
    }

    private var saveFailedBinding: Binding<Bool> {
        Binding(get: { library.saveFailed }, set: { library.saveFailed = $0 })
    }

    private func createFolder() {
        if let folder = library.createFolder(named: folderName), !folderMoveTargets.isEmpty {
            library.move(folderMoveTargets, to: folder.id)
            selection.subtract(folderMoveTargets)
        }
        folderMoveTargets = []
    }

    private func deleteCurrentFolder() {
        guard let folder = currentFolder else { return }
        scope = .all
        library.deleteFolder(folder.id)
    }

    // MARK: - Title and menus

    private var scopeTitle: Text {
        switch scope {
        case .all: Text("Recordings")
        case .favorites: Text("Favorites")
        case .folder: Text(currentFolder?.name ?? "")
        case .recentlyDeleted: Text("Recently Deleted")
        }
    }

    @ViewBuilder
    private var titleMenu: some View {
        Picker("Show", selection: $scope) {
            Label("All Recordings", systemImage: "waveform").tag(LibraryScope.all)
            Label("Favorites", systemImage: "star").tag(LibraryScope.favorites)
            ForEach(library.folders) { folder in
                Label(folder.name, systemImage: "folder").tag(LibraryScope.folder(folder.id))
            }
            Label("Recently Deleted", systemImage: "trash").tag(LibraryScope.recentlyDeleted)
        }
        Section {
            Button {
                folderName = ""
                creatingFolder = true
            } label: {
                Label("New Folder…", systemImage: "folder.badge.plus")
            }
            if let folder = currentFolder {
                Button {
                    folderName = folder.name
                    renamingFolder = true
                } label: {
                    Label("Rename Folder…", systemImage: "pencil")
                }
                Button(role: .destructive) {
                    confirmingFolderDeletion = true
                } label: {
                    Label("Delete Folder", systemImage: "folder.badge.minus")
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                services.lockNow()
            } label: {
                Image(systemName: "lock")
            }
            .accessibilityLabel(Text("Lock recordings"))
        }
        ToolbarItem(placement: .topBarTrailing) {
            if !scoped.isEmpty { EditButton() }
        }
        ToolbarItemGroup(placement: .bottomBar) {
            if isEditing, !selection.isEmpty {
                if inRecentlyDeleted {
                    Button("Restore \(selection.count)") {
                        library.restore(selection)
                        selection.removeAll()
                    }
                    Spacer()
                    Button("Delete \(selection.count)", role: .destructive) {
                        pendingErasure = selection
                    }
                } else {
                    moveMenu(for: selection)
                    Spacer()
                    Button("Delete \(selection.count)", role: .destructive) {
                        moveToRecentlyDeleted(selection)
                    }
                }
            } else if inRecentlyDeleted, !scoped.isEmpty, !isEditing {
                Spacer()
                Button("Delete All", role: .destructive) {
                    pendingErasure = Set(scoped.map(\.id))
                }
            }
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
                folderMoveTargets = ids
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
                library.restore([recording.id])
            } label: {
                Label("Restore", systemImage: "arrow.uturn.backward")
            }
            .tint(.blue)
        } else {
            Button {
                library.setFavorite([recording.id], !recording.info.isFavorite)
            } label: {
                recording.info.isFavorite
                    ? Label("Unfavorite", systemImage: "star.slash")
                    : Label("Favorite", systemImage: "star")
            }
            .tint(.yellow)
        }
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
                library.restore([recording.id])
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
                renameText = recording.title
                renaming = recording.id
            } label: {
                Label("Rename…", systemImage: "pencil")
            }
            Button {
                library.setFavorite([recording.id], !recording.info.isFavorite)
            } label: {
                recording.info.isFavorite
                    ? Label("Unfavorite", systemImage: "star.slash")
                    : Label("Favorite", systemImage: "star")
            }
            moveMenu(for: [recording.id])
            Button(role: .destructive) {
                moveToRecentlyDeleted([recording.id])
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    // MARK: - Empty states and notices

    @ViewBuilder
    private var notices: some View {
        if services.lock.availability == .noPasscode {
            Section {
                Label("This iPhone has no passcode. Set one in Settings so your recordings can be protected.",
                      systemImage: "lock.open.trianglebadge.exclamationmark")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        if inRecentlyDeleted, !scoped.isEmpty {
            Section {
                Text("Recordings are erased 30 days after you delete them. Until then you can restore them.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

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
                    Text("Tap the record button to start. Recordings are encrypted and never leave this iPhone.")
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

    private func moveToRecentlyDeleted(_ ids: Set<UUID>) {
        if let loaded = services.player.loadedID, ids.contains(loaded) { services.player.unload() }
        library.moveToRecentlyDeleted(ids)
        selection.subtract(ids)
    }

    private func erase(_ ids: Set<UUID>) {
        if let loaded = services.player.loadedID, ids.contains(loaded) { services.player.unload() }
        library.deletePermanently(ids)
        selection.subtract(ids)
    }

    private func isPresented<T>(_ value: Binding<T?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }
}

struct RecordingRow: View {
    var recording: RecordingSummary
    var folderName: String?
    var erasureDate: Date?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if recording.info.isFavorite {
                        Image(systemName: "star.fill")
                            .font(.caption)
                            .foregroundStyle(.yellow)
                            .accessibilityLabel(Text("Favorite"))
                    }
                    Text(recording.title)
                        .font(.body.weight(.medium))
                        .lineLimit(2)
                }
                HStack(spacing: 6) {
                    if let erasureDate {
                        Text("Erased \(erasureDate, format: .relative(presentation: .named))")
                    } else {
                        Text(recording.metadata.createdAt, format: .dateTime.day().month(.abbreviated).year().hour().minute())
                    }
                    if let folderName {
                        Label(folderName, systemImage: "folder")
                            .labelStyle(.titleAndIcon)
                            .lineLimit(1)
                    }
                    switch recording.integrity {
                    case .recovered:
                        Label("Recovered", systemImage: "bandage")
                            .labelStyle(.titleAndIcon)
                    case .unreadable:
                        Label("Unreadable", systemImage: "exclamationmark.triangle")
                            .labelStyle(.titleAndIcon)
                    case .complete:
                        EmptyView()
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                if !recording.info.tags.isEmpty {
                    Text(recording.info.tags.map { "#" + $0 }.joined(separator: " "))
                        .font(.caption)
                        .foregroundStyle(.tint)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            Text(recording.duration.clockString)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
