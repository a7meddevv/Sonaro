import SwiftUI

/// The folders on the home screen (1.0 (10): no separate Folders screen). One compact, collapsible
/// row above the recordings: a title with New Folder (+) and a chevron, and a horizontal strip of
/// tiles (Favorites, Recently Deleted, then each folder with its count). A tile opens that
/// collection; a folder tile's context menu renames or deletes it. Collapsing is remembered (a layout
/// preference only, nothing about recordings). The recordings stay in view on every iPhone.
struct HomeFoldersSection: View {
    @Binding var creating: Bool
    @Binding var renaming: RecordingFolder?
    @Binding var deleting: RecordingFolder?
    @Binding var name: String
    /// Searching or selecting: the row stays in the list at zero height.
    var isHidden = false

    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("home.foldersExpanded") private var expanded = true

    private var library: RecordingLibrary { services.library }

    /// One list row that is always there: collapsing changes only its height. (Inserting and
    /// removing list rows with an animation could leave the list's collection view inconsistent and
    /// crash; CI run 50.)
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.leading, 20)
                .padding(.trailing, 12)
            if expanded {
                strip
                    .padding(.vertical, 6)
                    .transition(.opacity)
            }
        }
        .padding(.top, 10)
        .frame(height: isHidden ? 0 : nil, alignment: .top)
        .clipped()
        .opacity(isHidden ? 0 : 1)
        .accessibilityHidden(isHidden)
        .selectionDisabled()
        .listRowSeparator(.hidden)
        .listRowBackground(Theme.background)
        .listRowInsets(EdgeInsets())
    }

    private var header: some View {
        HStack(spacing: 4) {
            Button {
                withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .snappy(duration: 0.28)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    SectionTitle("Folders")
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.textSecondary)
                        .rotationEffect(.degrees(expanded ? 0 : -90))
                        .flipsForRightToLeftLayoutDirection(true)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Folders"))
            .accessibilityValue(expanded ? Text("Expanded") : Text("Collapsed"))
            .accessibilityIdentifier("folders-toggle")
            Button {
                name = ""
                creating = true
            } label: {
                Image(systemName: "folder.badge.plus")
                    .font(.body.weight(.medium))
                    .foregroundStyle(Theme.record)
                    .frame(width: 44, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("New Folder"))
            .accessibilityIdentifier("new-folder")
        }
    }

    private var strip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                tile(.favorites, title: Text("Favorites"), symbol: "star.fill", tint: Theme.favorite,
                     count: library.active.filter(\.info.isFavorite).count)
                    .accessibilityIdentifier("scope-favorites")
                tile(.recentlyDeleted, title: Text("Recently Deleted"), symbol: "trash", tint: Theme.textSecondary,
                     count: library.recentlyDeleted.count)
                    .accessibilityIdentifier("scope-deleted")
                ForEach(library.folders) { folder in
                    tile(.folder(folder.id), title: Text(folder.name), symbol: "folder", tint: Theme.textPrimary,
                         count: library.active.filter { $0.info.folderID == folder.id }.count)
                        .accessibilityIdentifier("folder-\(folder.name)")
                        .contextMenu { folderActions(folder) }
                }
            }
        }
        .contentMargins(.horizontal, 20, for: .scrollContent)
        .scrollIndicators(.hidden)
    }

    private func tile(_ scope: LibraryScope, title: Text, symbol: String, tint: Color, count: Int) -> some View {
        NavigationLink(value: Route.scope(scope)) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: symbol)
                        .font(.body.weight(.medium))
                        .foregroundStyle(tint)
                    Spacer(minLength: 6)
                    Text(count, format: .number)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                }
                title
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8) // "Recently Deleted" fits in most languages
            }
            .padding(12)
            .frame(width: 144, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func folderActions(_ folder: RecordingFolder) -> some View {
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
