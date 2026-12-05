import SwiftUI

struct RecordingsListView: View {
    @Environment(AppServices.self) private var services
    @State private var search = ""
    @State private var selection = Set<UUID>()
    @State private var pendingDeletion: Set<UUID>?
    @Environment(\.editMode) private var editMode

    private var library: RecordingLibrary { services.library }

    private var filtered: [RecordingSummary] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return library.recordings }
        return library.recordings.filter { $0.metadata.name.localizedStandardContains(query) }
    }

    var body: some View {
        List(selection: $selection) {
            if services.lock.availability == .noPasscode {
                Section {
                    Label("This iPhone has no passcode. Set one in Settings so your recordings can be protected.",
                          systemImage: "lock.open.trianglebadge.exclamationmark")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(filtered) { recording in
                NavigationLink(value: recording.id) {
                    RecordingRow(recording: recording)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        pendingDeletion = [recording.id]
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
                .contextMenu {
                    Button(role: .destructive) {
                        pendingDeletion = [recording.id]
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if library.recordings.isEmpty && !library.isLoading {
                ContentUnavailableView {
                    Label("No Recordings", systemImage: "waveform")
                } description: {
                    Text("Tap the record button to start. Recordings are encrypted and never leave this iPhone.")
                }
            } else if !search.isEmpty && filtered.isEmpty {
                ContentUnavailableView.search(text: search)
            }
        }
        .navigationTitle("Recordings")
        .searchable(text: $search, prompt: Text("Search recordings"))
        .refreshable { await services.refreshLibrary() }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    services.lockNow()
                } label: {
                    Image(systemName: "lock")
                }
                .accessibilityLabel(Text("Lock recordings"))
            }
            ToolbarItem(placement: .topBarTrailing) {
                if !library.recordings.isEmpty { EditButton() }
            }
            ToolbarItem(placement: .bottomBar) {
                if editMode?.wrappedValue.isEditing == true, !selection.isEmpty {
                    Button(role: .destructive) {
                        pendingDeletion = selection
                    } label: {
                        Text("Delete \(selection.count)")
                    }
                }
            }
        }
        .navigationDestination(for: UUID.self) { id in
            if let recording = library.recordings.first(where: { $0.id == id }) {
                RecordingDetailView(recording: recording)
            }
        }
        .confirmationDialog(deletionTitle, isPresented: Binding(get: { pendingDeletion != nil },
                                                               set: { if !$0 { pendingDeletion = nil } }),
                            titleVisibility: .visible) {
            Button("Delete Permanently", role: .destructive) {
                if let ids = pendingDeletion {
                    if ids.contains(where: { $0 == services.player.loadedID }) { services.player.unload() }
                    library.delete(ids)
                    selection.subtract(ids)
                }
                pendingDeletion = nil
            }
        } message: {
            Text("The audio and its encryption key are erased. This cannot be undone.")
        }
    }

    private var deletionTitle: Text {
        (pendingDeletion?.count ?? 0) > 1 ? Text("Delete \(pendingDeletion?.count ?? 0) recordings?") : Text("Delete recording?")
    }
}

struct RecordingRow: View {
    var recording: RecordingSummary

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(recording.metadata.name)
                    .font(.body.weight(.medium))
                    .lineLimit(2)
                HStack(spacing: 6) {
                    Text(recording.metadata.createdAt, format: .dateTime.day().month(.abbreviated).year().hour().minute())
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
