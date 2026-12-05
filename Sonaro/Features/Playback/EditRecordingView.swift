import SwiftUI

/// Name, folder, favourite and tags of one recording. Changes apply when Done is tapped.
struct EditRecordingView: View {
    let recordingID: UUID

    @Environment(AppServices.self) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var folderID: UUID?
    @State private var isFavorite = false
    @State private var tags: [String] = []
    @State private var newTag = ""
    @State private var loaded = false
    @FocusState private var tagFieldFocused: Bool

    private var library: RecordingLibrary { services.library }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $title)
                        .font(.body.weight(.medium))
                        .submitLabel(.done)
                } header: {
                    Text("Name")
                }
                Section {
                    Picker(selection: $folderID) {
                        Text("No Folder").tag(UUID?.none)
                        ForEach(library.folders) { folder in
                            Text(folder.name).tag(Optional(folder.id))
                        }
                    } label: {
                        Label("Folder", systemImage: "folder")
                    }
                    Toggle(isOn: $isFavorite) {
                        Label("Favorite", systemImage: "star")
                    }
                }
                Section {
                    if !tags.isEmpty {
                        FlowLayout(spacing: 8) {
                            ForEach(tags, id: \.self) { tag in
                                Button {
                                    tags.removeAll { $0 == tag }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(verbatim: "#" + tag)
                                        Image(systemName: "xmark")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(.secondary)
                                    }
                                    .font(.subheadline)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(.fill.tertiary, in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(Text("Remove tag \(tag)"))
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    HStack {
                        Image(systemName: "number")
                            .foregroundStyle(.secondary)
                        TextField("Add tag", text: $newTag)
                            .focused($tagFieldFocused)
                            .submitLabel(.done)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .onSubmit(addTag)
                    }
                    let suggestions = library.allTags.filter { !tags.contains($0) }.prefix(8)
                    if !suggestions.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Array(suggestions), id: \.self) { tag in
                                    Button {
                                        tags.append(tag)
                                    } label: {
                                        Text(verbatim: "#" + tag)
                                            .font(.subheadline)
                                    }
                                    .buttonStyle(.bordered)
                                    .buttonBorderShape(.capsule)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Tags")
                }
            }
            .navigationTitle("Edit Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { save() }
                        .fontWeight(.semibold)
                }
            }
            .onAppear(perform: populate)
        }
    }

    private func populate() {
        guard !loaded, let recording = library.recording(recordingID) else { return }
        loaded = true
        title = recording.title
        folderID = recording.info.folderID
        isFavorite = recording.info.isFavorite
        tags = recording.info.tags
    }

    private func addTag() {
        let tag = newTag.trimmingCharacters(in: .whitespacesAndNewlines)
        newTag = ""
        guard !tag.isEmpty, !tags.contains(tag) else { return }
        tags.append(tag)
        tagFieldFocused = true
    }

    private func save() {
        addTag()
        guard let recording = library.recording(recordingID) else { dismiss(); return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != recording.title { library.rename(recordingID, to: trimmed) }
        if folderID != recording.info.folderID { library.move([recordingID], to: folderID) }
        if isFavorite != recording.info.isFavorite { library.setFavorite([recordingID], isFavorite) }
        if tags != recording.info.tags { library.setTags(recordingID, tags) }
        dismiss()
    }
}
