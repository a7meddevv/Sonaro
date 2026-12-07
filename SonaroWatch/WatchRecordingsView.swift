import SwiftUI

/// Recordings kept on the watch: name, date, duration. A recording opens a small page to play it,
/// rename it, send it to the iPhone or delete it.
struct WatchRecordingsView: View {
    private let services = WatchServices.shared

    var body: some View {
        let library = services.library
        Group {
            if library.recordings.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "waveform")
                        .font(.title3)
                        .foregroundStyle(Theme.textSecondary)
                    Text("No Recordings")
                        .font(.headline)
                    Text("Recordings made on Apple Watch appear here.")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(library.recordings) { recording in
                    NavigationLink(value: recording.id) {
                        WatchRecordingRow(recording: recording, state: library.transfers[recording.id])
                    }
                    .accessibilityIdentifier("watch-recording-\(recording.title)")
                }
                .listStyle(.carousel)
            }
        }
        .navigationTitle(Text("Recordings"))
        .navigationDestination(for: UUID.self) { id in
            WatchRecordingDetailView(id: id)
        }
    }
}

struct WatchRecordingRow: View {
    var recording: RecordingSummary
    var state: WatchLibrary.TransferState?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(recording.title)
                .font(.headline)
                .lineLimit(2)
            HStack(spacing: 4) {
                Text(recording.metadata.createdAt, format: .dateTime.day().month(.abbreviated).hour().minute())
                Text(verbatim: "·")
                Text(WatchFormat.clock(recording.duration))
                    .monospacedDigit()
            }
            .font(.footnote)
            .foregroundStyle(Theme.textSecondary)
            if state == .sending {
                Label("Sending to iPhone…", systemImage: "arrow.up.circle")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            } else if recording.integrity == .recovered {
                Text("Recovered")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct WatchRecordingDetailView: View {
    var id: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var confirmDelete = false
    @State private var playFailed = false
    private let services = WatchServices.shared

    var body: some View {
        let library = services.library
        let player = services.player
        ScrollView {
            if let recording = library.recordings.first(where: { $0.id == id }) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(recording.title)
                        .font(.headline)
                    Text(recording.metadata.createdAt, format: .dateTime.day().month().year().hour().minute())
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)

                    HStack {
                        Button {
                            Task { await togglePlayback(recording) }
                        } label: {
                            Image(systemName: player.loadedID == id && player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.title3)
                                .frame(width: 44, height: 44)
                                .background(Circle().fill(Theme.textPrimary))
                                .foregroundStyle(Color.black)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(player.loadedID == id && player.isPlaying ? "Pause" : "Play"))
                        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                            let position = player.loadedID == id ? player.currentTime : 0
                            Text(verbatim: "\(WatchFormat.clock(position)) / \(WatchFormat.clock(recording.duration))")
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(Theme.textSecondary)
                                .environment(\.layoutDirection, .leftToRight)
                        }
                    }
                    .padding(.vertical, 4)

                    Button {
                        newTitle = recording.title
                        renaming = true
                    } label: {
                        Label("Rename", systemImage: "pencil")
                    }
                    .accessibilityIdentifier("watch-rename")

                    sendButton(recording)

                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .accessibilityIdentifier("watch-delete")
                }
            }
        }
        .sheet(isPresented: $renaming) {
            VStack(spacing: 8) {
                TextField(text: $newTitle) { Text("Name") }
                    .accessibilityIdentifier("watch-rename-field")
                Button("Save") {
                    library.rename(id, to: newTitle)
                    renaming = false
                }
                .disabled(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .navigationTitle(Text("Rename Recording"))
        }
        .confirmationDialog(Text("Delete this recording from Apple Watch?"), isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                if player.loadedID == id { player.unload() }
                library.delete(id)
                dismiss()
            }
        } message: {
            Text("It cannot be recovered.")
        }
        .alert(Text("No audio output"), isPresented: $playFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Connect Bluetooth headphones to listen on Apple Watch.")
        }
        .onDisappear {
            if player.loadedID == id { player.unload() }
        }
    }

    @ViewBuilder
    private func sendButton(_ recording: RecordingSummary) -> some View {
        let phone = services.phone
        let state = services.library.transfers[id]
        Button {
            Task { await send(recording) }
        } label: {
            if state == .sending {
                Label("Sending to iPhone…", systemImage: "arrow.up.circle")
            } else if state == .failed {
                Label("Send Again to iPhone", systemImage: "exclamationmark.arrow.circlepath")
            } else {
                Label("Move to iPhone", systemImage: "iphone.and.arrow.forward")
            }
        }
        .disabled(state == .sending || phone.phoneKey == nil || !phone.isCompanionInstalled || services.engine.state.isActive)
        .accessibilityIdentifier("watch-send")
        if phone.phoneKey == nil || !phone.isCompanionInstalled {
            Text("Open Sonaro on iPhone once to move recordings there.")
                .font(.footnote)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    private func send(_ recording: RecordingSummary) async {
        guard let key = services.phone.phoneKey else { return }
        do {
            let (manifest, files) = try await services.library.prepareTransfer(recording.id, to: key)
            if !services.phone.sendRecording(manifest, files: files) { services.library.transferFailed(recording.id) }
        } catch {
            services.library.transferFailed(recording.id)
        }
    }

    private func togglePlayback(_ recording: RecordingSummary) async {
        let player = services.player
        if player.loadedID == id {
            player.togglePlay()
            return
        }
        guard !services.engine.state.isActive else { return }
        guard await AudioSessionConfigurator.activateForWatchPlayback() else {
            playFailed = true
            return
        }
        guard let source = try? await services.library.playbackSource(for: recording.id) else { return }
        player.load(source, id: recording.id)
        player.play()
    }
}
