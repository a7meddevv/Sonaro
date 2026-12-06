import SwiftUI

/// Player for one recording. Decryption happens in memory, chunk by chunk, just ahead of playback.
struct RecordingDetailView: View {
    let recordingID: UUID

    @Environment(AppServices.self) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var scrubFraction: Double?
    @State private var overview: [Float]?
    @State private var loadError = false
    @State private var showingEditor = false
    @State private var showTechnical = false

    private var player: EncryptedAudioPlayer { services.player }
    private var recording: RecordingSummary? { services.library.recording(recordingID) }
    private var isLoaded: Bool { player.loadedID == recordingID }
    private var recordingActive: Bool { services.engine.state.isActive }

    var body: some View {
        if let recording {
            content(recording)
        } else {
            ContentUnavailableView("Recording not available", systemImage: "waveform.slash")
        }
    }

    private func content(_ recording: RecordingSummary) -> some View {
        List {
            Section {
                PlayerHeader(recording: recording, overview: overview, scrubFraction: $scrubFraction,
                             isLoaded: isLoaded, playbackBlocked: recordingActive)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 12, trailing: 20))
            }
            notices(recording)
            if !recording.events.isEmpty {
                Section {
                    ForEach(recording.events) { item in
                        Button {
                            if isLoaded { player.seek(to: item.seconds) }
                        } label: {
                            EventRow(item: item)
                        }
                        .buttonStyle(.plain)
                        .disabled(!isLoaded)
                    }
                } header: {
                    Text("Timeline")
                }
            }
            Section {
                DisclosureGroup("Technical details", isExpanded: $showTechnical) {
                    TechnicalRows(recording: recording)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(Text(verbatim: "")) // the title is shown large in the player header
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar(recording) }
        .sheet(isPresented: $showingEditor) {
            EditRecordingView(recordingID: recordingID)
        }
        .task(id: recordingID) { await load(recording) }
        .alert("Playback could not start.", isPresented: $loadError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The recording is still safe on this iPhone. Try again, or restart Sonaro if it keeps happening.")
        }
    }

    @ViewBuilder
    private func notices(_ recording: RecordingSummary) -> some View {
        if recording.isDeleted, let date = services.library.erasureDate(of: recording) {
            Section {
                Text("In Recently Deleted. It will be erased on \(date, format: .dateTime.day().month().year()).")
                    .font(.footnote)
                Button {
                    services.library.restore([recordingID])
                } label: {
                    Label("Restore", systemImage: "arrow.uturn.backward")
                }
            }
        }
        if recording.integrity != .complete {
            Section {
                Label(recording.integrity == .recovered
                      ? LocalizedStringKey("This recording was recovered after the app or iPhone stopped unexpectedly. Audio up to the last saved moment is intact.")
                      : LocalizedStringKey("This recording could not be read."),
                      systemImage: recording.integrity == .recovered ? "bandage" : "exclamationmark.triangle")
                    .font(.footnote)
            }
        }
        if isLoaded, let failure = player.failure {
            Section {
                Label(failure, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(Theme.record)
            }
        }
    }

    @ToolbarContentBuilder
    private func toolbar(_ recording: RecordingSummary) -> some ToolbarContent {
        if !recording.isDeleted {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    services.sharing.share(recording, services: services)
                } label: {
                    ShareButtonLabel(busy: services.sharing.isBusy(with: recordingID))
                }
                .disabled(recording.integrity == .unreadable || services.sharing.isBusy(with: recordingID))
                .accessibilityLabel(Text("Share"))
                .accessibilityIdentifier("share")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    services.library.setFavorite([recordingID], !recording.info.isFavorite)
                } label: {
                    Image(systemName: recording.info.isFavorite ? "star.fill" : "star")
                        .foregroundStyle(recording.info.isFavorite ? Theme.favorite : Color.accentColor)
                }
                .accessibilityLabel(recording.info.isFavorite ? Text("Unfavorite") : Text("Favorite"))
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showingEditor = true
                    } label: {
                        Label("Edit Details", systemImage: "slider.horizontal.3")
                    }
                    .accessibilityIdentifier("edit-details")
                    Divider()
                    Button(role: .destructive) {
                        if isLoaded { player.unload() }
                        services.library.moveToRecentlyDeleted([recordingID])
                        dismiss()
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel(Text("More"))
                .accessibilityIdentifier("more")
            }
        }
    }

    private func load(_ recording: RecordingSummary) async {
        guard recording.integrity != .unreadable, let context = services.lock.context else { return }
        if !isLoaded {
            do {
                let source = try await services.library.playbackSource(for: recordingID, context: context)
                player.load(source, id: recordingID)
            } catch {
                loadError = true
                return
            }
        }
        // The overview reads its own copy of the source: the player's readers belong to its queue.
        guard overview == nil else { return }
        do {
            overview = try await services.library.overview(for: recordingID)
        } catch {
            // The waveform is optional; playback does not depend on it.
        }
    }
}

/// Title, waveform, times and transport. Kept separate so it redraws at display rate on its own.
private struct PlayerHeader: View {
    var recording: RecordingSummary
    var overview: [Float]?
    @Binding var scrubFraction: Double?
    var isLoaded: Bool
    var playbackBlocked: Bool

    @Environment(AppServices.self) private var services
    private var player: EncryptedAudioPlayer { services.player }

    var body: some View {
        VStack(spacing: 22) {
            VStack(spacing: 6) {
                EditableTitle(recording: recording)
                Text(recording.metadata.createdAt, format: .dateTime.weekday(.wide).day().month(.wide).year().hour().minute())
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)

            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !player.isPlaying)) { _ in
                timeline
            }

            transport

            if playbackBlocked {
                Text("Playback is paused while a recording is in progress.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var timeline: some View {
        let duration = isLoaded ? player.duration : recording.duration
        let current = scrubFraction.map { $0 * duration } ?? (isLoaded ? player.currentTime : 0)
        let progress = duration > 0 ? current / duration : 0
        return VStack(spacing: 10) {
            OverviewWaveformView(peaks: overview, progress: progress, isEnabled: isLoaded && !playbackBlocked) { fraction, ended in
                if ended {
                    player.seek(to: fraction * duration)
                    scrubFraction = nil
                } else {
                    scrubFraction = fraction
                }
            }
            .frame(height: 56)
            .accessibilityElement()
            .accessibilityLabel(Text("Playback position"))
            .accessibilityValue(Text(current.clockString))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: player.skip(by: 15)
                case .decrement: player.skip(by: -15)
                @unknown default: break
                }
            }
            HStack {
                Text(verbatim: current.clockString)
                    .accessibilityLabel(Text("Current time \(current.clockString)"))
                Spacer()
                Text(verbatim: duration.clockString)
                    .accessibilityLabel(Text("Duration \(duration.clockString)"))
            }
            .font(.footnote.monospacedDigit())
            .foregroundStyle(.secondary)
            .environment(\.layoutDirection, .leftToRight)
        }
    }

    private var transport: some View {
        HStack(spacing: 0) {
            speedMenu
                .frame(maxWidth: .infinity)
            Button { player.skip(by: -15) } label: {
                Image(systemName: "gobackward.15").font(.title2)
                    .frame(width: 52, height: 52)
            }
            .accessibilityLabel(Text("Back 15 seconds"))
            Button { player.togglePlay() } label: {
                Image(systemName: player.isPlaying && isLoaded ? "pause.fill" : "play.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 76, height: 76)
                    .foregroundStyle(Color(uiColor: .systemBackground))
                    .background(Color.primary, in: Circle())
            }
            .buttonStyle(PressableStyle())
            .padding(.horizontal, 18)
            .accessibilityLabel(player.isPlaying ? Text("Pause") : Text("Play"))
            .accessibilityIdentifier("play-pause")
            Button { player.skip(by: 15) } label: {
                Image(systemName: "goforward.15").font(.title2)
                    .frame(width: 52, height: 52)
            }
            .accessibilityLabel(Text("Forward 15 seconds"))
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: 1)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .disabled(!isLoaded || playbackBlocked)
        .environment(\.layoutDirection, .leftToRight) // back on the left, forward on the right, like time
    }

    private var speedMenu: some View {
        Menu {
            Picker("Playback speed", selection: Binding(get: { player.rate }, set: { player.rate = $0 })) {
                ForEach(EncryptedAudioPlayer.rates, id: \.self) { rate in
                    Text(verbatim: rate.formatted(.number.precision(.fractionLength(0...2))) + "×").tag(rate)
                }
            }
        } label: {
            Text(verbatim: player.rate.formatted(.number.precision(.fractionLength(0...2))) + "×")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .fixedSize()
                .dynamicTypeSize(...DynamicTypeSize.accessibility1) // never wraps "1×" onto two lines
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.fill.tertiary, in: Capsule())
        }
        .opacity(player.supportsRateChange ? 1 : 0)
        .disabled(!player.supportsRateChange)
        .accessibilityLabel(Text("Playback speed"))
    }
}

private struct TechnicalRows: View {
    var recording: RecordingSummary

    var body: some View {
        LabeledContent("Sample rate", value: AudioFormatText.sampleRate(recording.sampleRate))
        LabeledContent("Channels", value: AudioFormatText.channels(recording.channelCount))
        LabeledContent("Format", value: String(localized: "Linear PCM, 32-bit float"))
        LabeledContent("Encryption") { Text(verbatim: "AES-256-GCM") }
        LabeledContent("Input", value: recording.metadata.inputName)
        LabeledContent("Mode", value: String(localized: recording.metadata.mode.title))
        LabeledContent("Segments", value: recording.segmentCount.formatted())
        LabeledContent("Size", value: recording.sizeBytes.formatted(.byteCount(style: .file)))
        LabeledContent("Created", value: recording.metadata.createdAt.formatted(date: .long, time: .standard))
        if let note = recording.damageNote {
            LabeledContent("Integrity note", value: note)
        }
    }
}

private struct EventRow: View {
    var item: TimelineEvent

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .frame(width: 22)
                .foregroundStyle(tint)
            title
            Spacer()
            Text(item.seconds.clockString)
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var icon: String {
        switch item.event.kind {
        case .marker: "flag.fill"
        case .paused: "pause.fill"
        case .resumed: "play.fill"
        case .interruptionBegan, .interruptionEnded: "phone.badge.waveform"
        case .routeChanged: "cable.connector"
        case .droppedFrames: "exclamationmark.triangle.fill"
        case .mediaServicesReset: "arrow.clockwise"
        case .writeFailure: "externaldrive.badge.exclamationmark"
        }
    }

    private var tint: Color {
        switch item.event.kind {
        case .droppedFrames, .writeFailure: Theme.record
        case .marker: .primary
        default: .secondary
        }
    }

    private var title: Text {
        switch item.event.kind {
        case .marker: Text("Marker")
        case .paused: Text("Paused")
        case .resumed: Text("Resumed")
        case .interruptionBegan: Text("Interrupted by the system")
        case .interruptionEnded: Text("Interruption ended")
        case .routeChanged: Text("Input changed: \(item.event.detail ?? "")")
        case .droppedFrames:
            Text("Gap: \(item.event.droppedFrames ?? 0) frames lost")
        case .mediaServicesReset: Text("Audio system restarted")
        case .writeFailure: Text("Write failure")
        }
    }
}

/// The recording's name. Tap to rename in place: the keyboard opens with the whole name selected;
/// Return or Done saves, Cancel restores it. Saving changes only the encrypted library index (the
/// audio is not re-encrypted, the recording keeps its ID). An empty name is not saved.
private struct EditableTitle: View {
    var recording: RecordingSummary

    @Environment(AppServices.self) private var services
    @State private var isEditing = false
    @State private var text = ""
    @State private var selection: TextSelection?
    @FocusState private var focused: Bool
    @State private var cancelled = false

    var body: some View {
        Group {
            if isEditing {
                TextField("Name", text: $text, selection: $selection)
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .submitLabel(.done)
                    .focused($focused)
                    .onSubmit(save)
                    .onAppear { focused = true }
                    .onChange(of: focused) { _, isFocused in
                        if isFocused {
                            // Select the whole name once the field has focus (focusing places the
                            // caret at the end), so typing replaces it.
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(60))
                                selection = TextSelection(range: text.startIndex..<text.endIndex)
                            }
                        } else if isEditing {
                            cancelled ? finish() : save()
                        }
                    }
                    .toolbar {
                        ToolbarItemGroup(placement: .keyboard) {
                            Button("Cancel") {
                                cancelled = true
                                focused = false
                            }
                            Spacer()
                            Button("Done", action: save)
                                .fontWeight(.semibold)
                        }
                    }
                    .accessibilityIdentifier("title-field")
            } else {
                Button(action: begin) {
                    Text(recording.title)
                        .font(.title2.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
                .disabled(recording.isDeleted)
                .accessibilityHint(Text("Double-tap to rename"))
                .accessibilityIdentifier("title")
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func begin() {
        text = recording.title
        selection = TextSelection(range: text.startIndex..<text.endIndex)
        cancelled = false
        isEditing = true
    }

    private func save() {
        guard isEditing else { return }
        services.library.rename(recording.id, to: text)
        finish()
    }

    private func finish() {
        isEditing = false
        focused = false
        cancelled = false
    }
}
