import SwiftUI

/// Rename, opened only by an explicit Rename (row menu, context menu or swipe), never by tapping the
/// name. A small sheet: the keyboard is up at once with the whole name selected, so typing replaces
/// it; Save (or Return) keeps it, Cancel leaves it unchanged. An empty name cannot be saved. Saving
/// changes only the encrypted library index; every list and the player show the new name at once.
struct RenameRecordingSheet: View {
    var recording: RecordingSummary
    var onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var selection: TextSelection?
    @FocusState private var focused: Bool

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            TextField("Name", text: $text, selection: $selection)
                .font(.body)
                .submitLabel(.done)
                .focused($focused)
                .onSubmit(save)
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                .background(Color(uiColor: .secondarySystemBackground),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .frame(maxHeight: .infinity, alignment: .top)
                .accessibilityIdentifier("title-field")
                .navigationTitle("Rename Recording")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                            .accessibilityIdentifier("rename-cancel")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save", action: save)
                            .fontWeight(.semibold)
                            .disabled(trimmed.isEmpty)
                            .accessibilityIdentifier("rename-save")
                    }
                }
        }
        .presentationDetents([.height(150)])
        .presentationDragIndicator(.hidden)
        .onAppear {
            text = recording.title
            focused = true
        }
        .onChange(of: focused) { _, isFocused in
            // Focusing places the caret at the end; select the whole name once the field has focus.
            guard isFocused else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(50))
                selection = TextSelection(range: text.startIndex..<text.endIndex)
            }
        }
    }

    private func save() {
        guard !trimmed.isEmpty else { return }
        onSave(trimmed)
        dismiss()
    }
}
