import SwiftUI

/// The folders on the home screen (1.0 (10): no separate Folders screen). A compact, collapsible
/// part of the recordings list: Favorites, each folder with its count, New Folder, and Recently
/// Deleted. A row opens that collection; folders rename and delete from their swipe actions and
/// context menu. Collapsing it is remembered (a layout preference only, nothing about recordings).
struct HomeFoldersSection: View {
    @Binding var creating: Bool
    @Binding var renaming: RecordingFolder?
    @Binding var deleting: RecordingFolder?
    @Binding var name: String

    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("home.foldersExpanded") private var expanded = true

    private var library: RecordingLibrary { services.library }

    var body: some View {
        Section {
            Button {
                withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .snappy(duration: 0.28)) { expanded.toggle() }
            } label: {
                HStack {
                    SectionTitle("Folders")
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .rotationEffect(.degrees(expanded ? 0 : -90))
                        .flipsForRightToLeftLayoutDirection(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Folders"))
            .accessibilityValue(expanded ? Text("Expanded") : Text("Collapsed"))
            .accessibilityIdentifier("folders-toggle")
            .listRowSeparator(.hidden)
            .listRowBackground(Theme.background)
            .listRowInsets(EdgeInsets(top: 14, leading: 20, bottom: 4, trailing: 20))

            if expanded {
                collectionLink(.favorites, title: Text("Favorites"), symbol: "star.fill", tint: Theme.favorite,
                               count: library.active.filter(\.info.isFavorite).count)
                ForEach(library.folders) { folder in
                    folderLink(folder)
                }
                Button {
                    name = ""
                    creating = true
                } label: {
                    CollectionRow(title: Text("New Folder"), symbol: "folder.badge.plus", tint: Theme.record, count: nil)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("new-folder")
                .collectionRowStyle()
                collectionLink(.recentlyDeleted, title: Text("Recently Deleted"), symbol: "trash", tint: Theme.textSecondary,
                               count: library.recentlyDeleted.count)
            }
        }
    }

    private func collectionLink(_ scope: LibraryScope, title: Text, symbol: String, tint: Color, count: Int) -> some View {
        NavigationLink(value: Route.scope(scope)) {
            CollectionRow(title: title, symbol: symbol, tint: tint, count: count)
        }
        .accessibilityIdentifier("scope-\(scope.testName)")
        .collectionRowStyle()
    }

    private func folderLink(_ folder: RecordingFolder) -> some View {
        NavigationLink(value: Route.scope(.folder(folder.id))) {
            CollectionRow(title: Text(folder.name), symbol: "folder", tint: Theme.textPrimary,
                          count: library.active.filter { $0.info.folderID == folder.id }.count)
        }
        .accessibilityIdentifier("folder-\(folder.name)")
        .collectionRowStyle()
        .swipeActions {
            Button(role: .destructive) {
                deleting = folder
            } label: {
                Label("Delete Folder", systemImage: "trash")
            }
            Button {
                name = folder.name
                renaming = folder
            } label: {
                Label("Rename", systemImage: "pencil")
            }
        }
        .contextMenu {
            Button {
                name = folder.name
                renaming = folder
            } label: {
                Label("Rename Folder…", systemImage: "pencil")
            }
            Button(role: .destructive) {
                deleting = folder
            } label: {
                Label("Delete Folder", systemImage: "trash")
            }
        }
    }
}

/// One compact collection row: symbol, name, count (the list adds the chevron).
private struct CollectionRow: View {
    var title: Text
    var symbol: String
    var tint: Color
    var count: Int?

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(tint)
                .frame(width: 26)
            title
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 8)
            if let count {
                Text(count, format: .number)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(minHeight: 40)
        .contentShape(Rectangle())
    }
}

private extension View {
    func collectionRowStyle() -> some View {
        listRowBackground(Theme.background)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
    }
}

/// A quiet section title inside a list (a row, not a sticky header).
struct SectionTitle: View {
    var key: LocalizedStringKey
    init(_ key: LocalizedStringKey) { self.key = key }

    var body: some View {
        Text(key)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.textSecondary)
            .accessibilityAddTraits(.isHeader)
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
                Text("Names and folders were reset. Your recordings are not affected. The unreadable file was kept.")
            }
            .alert("Changes could not be saved", isPresented: $library.saveFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Your last change to names or folders may be lost when the app closes.")
            }
    }
}
