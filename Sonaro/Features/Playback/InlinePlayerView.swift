import SwiftUI

/// One recording in a list. A tap anywhere on the row's header (name, date, duration, the empty
/// space around them) opens the player right below it, in the list itself (no separate screen or
/// sheet); another tap on the header closes it. The name never turns into a text field: Rename is in
/// the row's menu, its context menu and its swipe actions.
///
/// Layout stays put while the player opens or closes: the header is identical in both states (same
/// text, same line limits, same size, the duration and the More menu always in place), and only the
/// panel below it is inserted or removed. Nothing in the
/// header reads playback state, so timer and waveform updates never touch it.
struct RecordingCell<Menu: View>: View {
    var recording: RecordingSummary
    var erasureDate: Date?
    var isExpanded: Bool
    /// Selection mode: the row only selects, it never opens.
    var isEditing: Bool
    var onToggle: () -> Void
    @ViewBuilder var menu: () -> Menu

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Accessibility text sizes: the duration moves under the name so name, duration and the menu
    /// never collide (1.0 (11)); the header is still identical open and closed.
    private var isLargeType: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if isExpanded {
                InlinePlayerPanel(recording: recording)
                    .padding(.bottom, 14)
                    .transition(panelTransition)
            }
        }
        // The header is laid out first and never depends on the panel, so only the space below it
        // grows (see `panelTransition` and `RecordingsListView.toggle`).
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// One transition only (the list animates the row's height): the panel fades in just behind
    /// the opening edge and fades out quickly when closing. No scale or slide competing with the
    /// height animation. Reduce Motion: the same short fade.
    private var panelTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.22).delay(0.06)),
                           removal: .opacity.animation(.easeIn(duration: 0.12)))
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(recording.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(2)
                        .accessibilityAddTraits(isEditing ? [] : .isButton)
                        .accessibilityHint(isEditing ? Text(verbatim: "")
                                           : isExpanded ? Text("Closes the player") : Text("Opens the player"))
                        .accessibilityIdentifier(isExpanded ? "title" : "")
                    if recording.info.isFavorite {
                        Image(systemName: "star.fill")
                            .font(.caption2)
                            .foregroundStyle(Theme.favorite)
                            .accessibilityLabel(Text("Favorite"))
                    }
                }
                subtitle
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(isLargeType ? 2 : 1)
                if isLargeType { duration }
                problem
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.vertical, 11)
        .contentShape(Rectangle())
        // In selection mode the list handles the tap (select), so the row adds no gesture.
        .gesture(TapGesture().onEnded(onToggle), including: isEditing ? .none : .all)
        .geometryGroup()
    }

    /// Duration and the row's actions menu (1.0 (11)): both always present, so the header is the
    /// same open and closed and nothing in it moves or fades. The menu has its own 44-pt tap area;
    /// the rest of the header opens the player. Hidden while selecting (the list's own controls).
    private var trailing: some View {
        HStack(spacing: 2) {
            if !isLargeType { duration }
            SwiftUI.Menu(content: menu) {
                Image(systemName: "ellipsis")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(minWidth: 36, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .padding(.trailing, -10) // the dots line up with the list's text edge
            .opacity(isEditing ? 0 : 1)
            .disabled(isEditing)
            .accessibilityHidden(isEditing)
            .accessibilityLabel(Text("More"))
            // UI tests reach the open row's menu as "more".
            .accessibilityIdentifier(isExpanded ? "more" : "row-more")
        }
        .alignmentGuide(.firstTextBaseline) { $0[.firstTextBaseline] }
    }

    private var duration: some View {
        Text(verbatim: recording.duration.clockString)
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(Theme.textSecondary)
            .environment(\.layoutDirection, .leftToRight)
            .fixedSize()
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

/// Waveform, times, transport and Share for the open recording, on one quiet rounded surface that
/// reads as part of the row (no cards inside it, no border, no shadow, no glass over the waveform).
/// Only this view reads playback time, inside its own `TimelineView`, so the rest of the list stays
/// still while audio plays. Every part has a fixed height from the first frame (the waveform shows
/// flat bars until its peaks arrive), so loading never changes the panel's size mid-animation.
private struct InlinePlayerPanel: View {
    var recording: RecordingSummary

    @Environment(AppServices.self) private var services
    @State private var scrubFraction: Double?

    private var player: EncryptedAudioPlayer { services.player }
    private var inline: InlinePlayerController { services.inline }
    private var isLoaded: Bool { player.loadedID == recording.id }
    private var blocked: Bool { services.engine.state.isActive }

    var body: some View {
        VStack(spacing: 8) {
            TimelineView(.animation(minimumInterval: nil, paused: !(isLoaded && player.isPlaying))) { _ in
                timeline
            }
            transport
            notices
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 10)
        .background(Theme.playerSurface, in: RoundedRectangle(cornerRadius: Theme.playerCorner, style: .continuous))
        .geometryGroup()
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
            .frame(height: 40)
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
            .foregroundStyle(Theme.textSecondary)
        }
        // Audio time runs left to right in every language.
        .environment(\.layoutDirection, .leftToRight)
    }

    private var transport: some View {
        HStack(spacing: 0) {
            speedMenu
                .frame(maxWidth: .infinity)
            Button { player.skip(by: -15) } label: {
                Image(systemName: "gobackward.15").font(.title3.weight(.medium))
                    .frame(width: 48, height: 48)
            }
            .accessibilityLabel(Text("Back 15 seconds"))
            Button { player.togglePlay() } label: {
                Image(systemName: player.isPlaying && isLoaded ? "pause.fill" : "play.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 54, height: 54)
                    .foregroundStyle(Theme.surface)
                    .background(Theme.textPrimary, in: Circle())
            }
            .buttonStyle(PressableStyle())
            .padding(.horizontal, 10)
            .accessibilityLabel(player.isPlaying && isLoaded ? Text("Pause") : Text("Play"))
            .accessibilityIdentifier("play-pause")
            Button { player.skip(by: 15) } label: {
                Image(systemName: "goforward.15").font(.title3.weight(.medium))
                    .frame(width: 48, height: 48)
            }
            .accessibilityLabel(Text("Forward 15 seconds"))
            shareButton
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(Theme.textPrimary)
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
                    .font(.title3.weight(.medium))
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
                .background(Theme.fill, in: Capsule())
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
