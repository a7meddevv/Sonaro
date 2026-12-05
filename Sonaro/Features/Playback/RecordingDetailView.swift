import SwiftUI

struct RecordingDetailView: View {
    var recording: RecordingSummary

    @Environment(AppServices.self) private var services
    @State private var scrubPosition: TimeInterval?
    @State private var loadError = false
    @State private var showTechnical = false

    private var player: EncryptedAudioPlayer { services.player }
    private var isLoaded: Bool { player.loadedID == recording.id }
    private var recordingActive: Bool { services.engine.state.isActive }
    /// The latest organisation (title, folder, tags…) of this recording.
    private var live: RecordingSummary { services.library.recording(recording.id) ?? recording }

    var body: some View {
        List {
            Section {
                playerControls
                    .listRowSeparator(.hidden)
            }

            if recording.integrity != .complete {
                Section {
                    Label(recording.integrity == .recovered
                          ? LocalizedStringKey("This recording was recovered after the app or iPhone stopped unexpectedly. Audio up to the last saved moment is intact.")
                          : LocalizedStringKey("This recording could not be read."),
                          systemImage: "bandage")
                        .font(.footnote)
                }
            }

            organisation

            if !recording.events.isEmpty {
                Section("Timeline") {
                    ForEach(recording.events) { item in
                        Button {
                            if isLoaded { player.seek(to: item.seconds) }
                        } label: {
                            EventRow(item: item)
                        }
                        .buttonStyle(.plain)
                        .disabled(!isLoaded)
                    }
                }
            }

            Section {
                DisclosureGroup("Technical details", isExpanded: $showTechnical) {
                    technicalRows
                }
            }
        }
        .navigationTitle(Binding(get: { live.title },
                                 set: { services.library.rename(recording.id, to: $0) }))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarRole(.editor)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if !live.isDeleted {
                    Button {
                        services.library.setFavorite([recording.id], !live.info.isFavorite)
                    } label: {
                        Image(systemName: live.info.isFavorite ? "star.fill" : "star")
                    }
                    .tint(live.info.isFavorite ? .yellow : nil)
                    .accessibilityLabel(live.info.isFavorite ? Text("Unfavorite") : Text("Favorite"))
                }
            }
        }
        .task(id: recording.id) { await load() }
        .alert("Playback could not start.", isPresented: $loadError) {
            Button("OK", role: .cancel) {}
        }
    }

    // MARK: - Player

    private var playerControls: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: !player.isPlaying)) { _ in
            let duration = isLoaded ? player.duration : recording.duration
            let current = scrubPosition ?? (isLoaded ? player.currentTime : 0)
            VStack(spacing: 18) {
                Slider(value: Binding(get: { current },
                                      set: { scrubPosition = $0 }),
                       in: 0...max(duration, 0.1),
                       onEditingChanged: { editing in
                           if !editing, let target = scrubPosition {
                               player.seek(to: target)
                               scrubPosition = nil
                           }
                       })
                .tint(Theme.record)
                .accessibilityLabel(Text("Playback position"))
                .accessibilityValue(Text(current.clockString))

                HStack {
                    Text(current.clockString)
                    Spacer()
                    Text("-" + max(0, duration - current).clockString)
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

                HStack(spacing: 36) {
                    Button { player.skip(by: -15) } label: {
                        Image(systemName: "gobackward.15").font(.title2)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(Text("Back 15 seconds"))

                    Button { player.togglePlay() } label: {
                        Image(systemName: player.isPlaying && isLoaded ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 60))
                            .symbolRenderingMode(.hierarchical)
                    }
                    .accessibilityLabel(player.isPlaying ? Text("Pause") : Text("Play"))

                    Button { player.skip(by: 15) } label: {
                        Image(systemName: "goforward.15").font(.title2)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(Text("Forward 15 seconds"))
                }
                .buttonStyle(.plain)
                .disabled(!isLoaded || recordingActive)

                Menu {
                    Picker("Playback speed", selection: Binding(get: { player.rate }, set: { player.rate = $0 })) {
                        ForEach(EncryptedAudioPlayer.rates, id: \.self) { rate in
                            Text(rate.formatted(.number.precision(.fractionLength(0...2))) + "×").tag(rate)
                        }
                    }
                } label: {
                    Label {
                        Text(player.rate.formatted(.number.precision(.fractionLength(0...2))) + "×")
                    } icon: {
                        Image(systemName: "gauge.with.dots.needle.50percent")
                    }
                    .font(.subheadline)
                }
                .accessibilityLabel(Text("Playback speed"))

                if recordingActive {
                    Text("Playback is paused while a recording is in progress.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 8)
        }
    }

    // MARK: - Organisation

    @ViewBuilder
    private var organisation: some View {
        if live.isDeleted {
            Section {
                if let date = services.library.erasureDate(of: live) {
                    Text("In Recently Deleted. It will be erased on \(date, format: .dateTime.day().month().year()).")
                        .font(.footnote)
                }
                Button {
                    services.library.restore([recording.id])
                } label: {
                    Label("Restore", systemImage: "arrow.uturn.backward")
                }
            }
        } else {
            Section("Organize") {
                Picker(selection: Binding(get: { live.info.folderID },
                                          set: { services.library.move([recording.id], to: $0) })) {
                    Text("No Folder").tag(UUID?.none)
                    ForEach(services.library.folders) { folder in
                        Text(folder.name).tag(Optional(folder.id))
                    }
                } label: {
                    Label("Folder", systemImage: "folder")
                }
                TagEditor(tags: live.info.tags) { services.library.setTags(recording.id, $0) }
            }
        }
    }

    private func load() async {
        guard !isLoaded, recording.integrity != .unreadable, let context = services.lock.context else { return }
        do {
            let source = try await services.library.playbackSource(for: recording.id, context: context)
            player.load(source, id: recording.id)
        } catch {
            loadError = true
        }
    }

    // MARK: - Technical

    @ViewBuilder
    private var technicalRows: some View {
        LabeledContent("Sample rate", value: AudioFormatText.sampleRate(recording.sampleRate))
        LabeledContent("Channels", value: AudioFormatText.channels(recording.channelCount))
        LabeledContent("Format", value: String(localized: "32-bit float PCM · encrypted"))
        LabeledContent("Encryption", value: "AES-256-GCM")
        LabeledContent("Input", value: recording.metadata.inputName)
        LabeledContent("Mode", value: String(localized: recording.metadata.mode.title))
        LabeledContent("Segments", value: "\(recording.segmentCount)")
        LabeledContent("Size", value: recording.sizeBytes.formatted(.byteCount(style: .file)))
        LabeledContent("Created", value: recording.metadata.createdAt.formatted(date: .long, time: .standard))
        if let note = recording.damageNote {
            LabeledContent("Integrity note", value: note)
        }
    }
}

/// Tags as removable chips plus a field to add one.
private struct TagEditor: View {
    var tags: [String]
    var onChange: ([String]) -> Void
    @State private var newTag = ""

    var body: some View {
        if !tags.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(tags, id: \.self) { tag in
                        Button {
                            onChange(tags.filter { $0 != tag })
                        } label: {
                            HStack(spacing: 4) {
                                Text("#" + tag)
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .font(.subheadline)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel(Text("Remove tag \(tag)"))
                    }
                }
            }
        }
        HStack {
            Image(systemName: "number")
                .foregroundStyle(.secondary)
            TextField("Add tag", text: $newTag)
                .submitLabel(.done)
                .autocorrectionDisabled()
                .onSubmit {
                    onChange(tags + [newTag])
                    newTag = ""
                }
        }
    }
}

private struct EventRow: View {
    var item: TimelineEvent

    var body: some View {
        HStack {
            Image(systemName: icon).frame(width: 24).foregroundStyle(tint)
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
