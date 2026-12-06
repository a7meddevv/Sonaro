import SwiftUI

/// One recording in a list. A tap opens the player right below the name, in the list itself (no
/// separate screen or sheet); another tap on the name area closes it. When open, the name can be
/// renamed in place by tapping it, and `menu` holds the remaining actions.
struct RecordingCell<Menu: View>: View {
    var recording: RecordingSummary
    var erasureDate: Date?
    var isExpanded: Bool
    /// Selection mode: the row only selects, it never opens.
    var isEditing: Bool
    var onToggle: () -> Void
    @ViewBuilder var menu: () -> Menu

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if isExpanded {
                InlinePlayerPanel(recording: recording)
                    .padding(.top, 14)
                    .padding(.bottom, 4)
                    // The controls settle in from just under the name while the row grows, and fade
                    // out in place while it shrinks: nothing pops or jumps.
                    .transition(reduceMotion ? .opacity
                                : .asymmetric(insertion: .opacity.combined(with: .offset(y: -8)),
                                              removal: .opacity))
            }
        }
        .padding(.vertical, 4)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if isExpanded && !recording.isDeleted {
                        EditableTitle(recording: recording)
                    } else {
                        Text(recording.title)
                            .font(.body.weight(.semibold))
                            .lineLimit(isExpanded ? 3 : 1)
                            .accessibilityAddTraits(isEditing ? [] : .isButton)
                            .accessibilityHint(isEditing ? Text(verbatim: "") : Text("Opens the player"))
                            .accessibilityAction { if !isEditing { onToggle() } }
                    }
                    if recording.info.isFavorite {
                        Image(systemName: "star.fill")
                            .font(.caption2)
                            .foregroundStyle(Theme.favorite)
                            .accessibilityLabel(Text("Favorite"))
                    }
                }
                HStack(alignment: .firstTextBaseline) {
                    subtitle
                        .accessibilityAction(named: Text("Close player")) { if isExpanded { onToggle() } }
                    Spacer(minLength: 8)
                    if !isExpanded {
                        Text(verbatim: recording.duration.clockString)
                            .monospacedDigit()
                            .environment(\.layoutDirection, .leftToRight)
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                problem
            }
            if isExpanded {
                SwiftUI.Menu(content: menu) {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.primary)
                .accessibilityLabel(Text("More"))
                .accessibilityIdentifier("more")
            }
        }
        .contentShape(Rectangle())
        // In selection mode the list handles the tap (select), so the row adds no gesture.
        .gesture(TapGesture().onEnded(onToggle), including: isEditing ? .none : .all)
    }

    @ViewBuilder
    private var subtitle: some View {
        if let erasureDate {
            Text("Erased \(erasureDate, format: .relative(presentation: .named))")
        } else {
            Text(recording.metadata.createdAt, format: .dateTime.day().month(.abbreviated).year().hour().minute())
        }
    }

    @ViewBuilder
    private var problem: some View {
        switch recording.integrity {
        case .recovered:
            Label("Recovered", systemImage: "bandage")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .unreadable:
            Label("Unreadable", systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(Theme.record)
        case .complete:
            EmptyView()
        }
    }
}

/// Waveform, times, transport and Share for the open recording. Only this view reads playback
/// time, inside its own `TimelineView`, so the rest of the list stays still while audio plays.
private struct InlinePlayerPanel: View {
    var recording: RecordingSummary

    @Environment(AppServices.self) private var services
    @State private var scrubFraction: Double?

    private var player: EncryptedAudioPlayer { services.player }
    private var inline: InlinePlayerController { services.inline }
    private var isLoaded: Bool { player.loadedID == recording.id }
    private var blocked: Bool { services.engine.state.isActive }

    var body: some View {
        VStack(spacing: 14) {
            TimelineView(.animation(minimumInterval: nil, paused: !(isLoaded && player.isPlaying))) { _ in
                timeline
            }
            transport
            notices
        }
    }

    /// Flags added while recording, in seconds from the start.
    private var flags: [TimelineEvent] {
        recording.events.filter { $0.event.kind == .marker }
    }

    private var timeline: some View {
        let duration = isLoaded ? player.duration : recording.duration
        let current = scrubFraction.map { $0 * duration } ?? (isLoaded ? player.currentTime : 0)
        let progress = duration > 0 ? current / duration : 0
        return VStack(spacing: 6) {
            OverviewWaveformView(peaks: inline.overviews[recording.id], progress: progress,
                                 isEnabled: isLoaded && !blocked) { fraction, ended in
                if ended {
                    player.seek(to: fraction * duration)
                    scrubFraction = nil
                } else {
                    scrubFraction = fraction
                }
            }
            .frame(height: 44)
            .accessibilityElement()
            .accessibilityLabel(Text("Playback position"))
            .accessibilityValue(Text(verbatim: current.clockString))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: player.skip(by: 15)
                case .decrement: player.skip(by: -15)
                @unknown default: break
                }
            }
            .accessibilityIdentifier("player-waveform")
            if !flags.isEmpty {
                FlagStrip(flags: flags, duration: duration, isEnabled: isLoaded && !blocked) { seconds in
                    player.seek(to: seconds)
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
        }
        // Audio time runs left to right in every language.
        .environment(\.layoutDirection, .leftToRight)
    }

    private var transport: some View {
        HStack(spacing: 0) {
            speedMenu
                .frame(maxWidth: .infinity)
            Button { player.skip(by: -15) } label: {
                Image(systemName: "gobackward.15").font(.title3)
                    .frame(width: 48, height: 48)
            }
            .accessibilityLabel(Text("Back 15 seconds"))
            Button { player.togglePlay() } label: {
                Image(systemName: player.isPlaying && isLoaded ? "pause.fill" : "play.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 60, height: 60)
                    .foregroundStyle(Color(uiColor: .systemBackground))
                    .background(Color.primary, in: Circle())
            }
            .buttonStyle(PressableStyle())
            .padding(.horizontal, 12)
            .accessibilityLabel(player.isPlaying && isLoaded ? Text("Pause") : Text("Play"))
            .accessibilityIdentifier("play-pause")
            Button { player.skip(by: 15) } label: {
                Image(systemName: "goforward.15").font(.title3)
                    .frame(width: 48, height: 48)
            }
            .accessibilityLabel(Text("Forward 15 seconds"))
            shareButton
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.primary)
        .disabled(!isLoaded || blocked)
        .environment(\.layoutDirection, .leftToRight) // back on the left, forward on the right, like time
    }

    @ViewBuilder
    private var shareButton: some View {
        if recording.isDeleted {
            Color.clear.frame(width: 44, height: 44)
        } else {
            Button {
                services.sharing.share(recording, services: services)
            } label: {
                ShareButtonLabel(busy: services.sharing.isBusy(with: recording.id))
                    .font(.title3)
                    .frame(width: 44, height: 44)
            }
            // Sharing does not need the player: only an unreadable recording cannot be shared.
            .disabled(recording.integrity == .unreadable || services.sharing.isBusy(with: recording.id))
            .accessibilityLabel(Text("Share"))
            .accessibilityIdentifier("share")
        }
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
        .accessibilityIdentifier("speed")
    }

    /// Only real problems: playback blocked by a recording, a failed load, recovered or damaged
    /// audio, and gaps (never hidden).
    @ViewBuilder
    private var notices: some View {
        let gaps = recording.events.filter { $0.event.kind == .droppedFrames || $0.event.kind == .writeFailure }
        if blocked || inline.loadFailed || (isLoaded && player.failure != nil) || recording.integrity == .recovered || !gaps.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if blocked {
                    Text("Playback is paused while a recording is in progress.")
                        .foregroundStyle(.secondary)
                }
                if inline.loadFailed {
                    Label("Playback could not start.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Theme.record)
                } else if isLoaded, let failure = player.failure {
                    Label(failure, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Theme.record)
                }
                if recording.integrity == .recovered {
                    Label("Recovered after the app or iPhone stopped unexpectedly. Audio up to the last saved moment is intact.",
                          systemImage: "bandage")
                        .foregroundStyle(.secondary)
                }
                ForEach(gaps.prefix(3)) { gap in
                    gapLine(gap)
                }
            }
            .font(.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func gapLine(_ gap: TimelineEvent) -> some View {
        Button {
            if isLoaded { player.seek(to: gap.seconds) }
        } label: {
            Label {
                if gap.event.kind == .writeFailure {
                    Text("Write failure at \(gap.seconds.clockString)")
                } else {
                    Text("Gap at \(gap.seconds.clockString): \(gap.event.droppedFrames ?? 0) frames lost")
                }
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            .foregroundStyle(Theme.record)
        }
        .buttonStyle(.borderless)
    }
}

/// The recording's name in the open row. Tap to rename in place: the keyboard opens with the whole
/// name selected; Return or Done saves, Cancel restores it. Saving changes only the encrypted library
/// index (the audio is not re-encrypted, the recording keeps its ID). An empty name is not saved.
struct EditableTitle: View {
    var recording: RecordingSummary

    @Environment(AppServices.self) private var services
    @State private var isEditing = false
    @State private var text = ""
    @State private var selection: TextSelection?
    @FocusState private var focused: Bool
    @State private var cancelled = false

    var body: some View {
        if isEditing {
            TextField("Name", text: $text, selection: $selection)
                .font(.body.weight(.semibold))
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
                    .font(.body.weight(.semibold))
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
                    .foregroundStyle(.primary)
            }
            .buttonStyle(.borderless)
            .tint(.primary) // a name, not a red link
            .foregroundStyle(.primary)
            .accessibilityHint(Text("Double-tap to rename"))
            .accessibilityIdentifier("title")
        }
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

/// Flags from the recording, as small marks under the waveform at their moment. Tapping one jumps
/// there. Nothing else: no list, no separate timeline screen.
private struct FlagStrip: View {
    var flags: [TimelineEvent]
    var duration: TimeInterval
    var isEnabled: Bool
    var onSelect: (TimeInterval) -> Void

    var body: some View {
        GeometryReader { geo in
            ForEach(flags) { flag in
                let fraction = CGFloat(duration > 0 ? min(1, max(0, flag.seconds / duration)) : 0)
                Button {
                    onSelect(flag.seconds)
                } label: {
                    Image(systemName: "flag.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.record)
                        .frame(width: 28, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(!isEnabled)
                .position(x: WaveformStyle.barWidth / 2 + fraction * (geo.size.width - WaveformStyle.barWidth), y: 11)
                .accessibilityLabel(Text("Flag at \(flag.seconds.clockString)"))
                .accessibilityIdentifier("flag-mark")
            }
        }
        .frame(height: 22)
        .padding(.top, -4)
        .environment(\.layoutDirection, .leftToRight)
    }
}
