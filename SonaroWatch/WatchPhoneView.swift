import SwiftUI
import WatchKit

/// Record on iPhone: controls Sonaro on the paired iPhone (its microphone, its library). Kept apart
/// from the watch's own recorder so a microphone is never switched without the person seeing it.
/// The iPhone's state is shown only while fresh; "Recording on iPhone" only after the iPhone replied
/// that real samples arrived.
struct WatchPhoneView: View {
    var isVisible: Bool
    @Environment(\.isLuminanceReduced) private var dimmed
    @State private var message: LocalizedStringResource?
    @State private var detail: String?
    @State private var unreachable = false
    private let services = WatchServices.shared

    var body: some View {
        let phone = services.phone
        let status = phone.phoneStatus.flatMap { $0.isFresh() ? $0 : nil }
        let active = status?.isActive ?? false
        VStack(spacing: 6) {
            Label {
                Text(statusText(status))
            } icon: {
                Image(systemName: "iphone")
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(status?.phase == .recording ? Theme.record : Theme.textSecondary)
            .accessibilityIdentifier("watch-phone-status")

            if let status, status.isActive {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(WatchFormat.clock(status.displaySeconds(now: context.date)))
                        .font(.system(.title2, design: .rounded).weight(.semibold).monospacedDigit())
                        .environment(\.layoutDirection, .leftToRight)
                }
            } else if status != nil {
                // Fresh state, not recording: a quiet zero (never a guessed duration). With no state
                // at all there is no timer, so the "not reachable" note fits under the title.
                Text(WatchFormat.clock(0))
                    .font(.system(.title2, design: .rounded).weight(.semibold).monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
                    .environment(\.layoutDirection, .leftToRight)
                    .accessibilityHidden(true)
            }

            Spacer(minLength: 2)

            HStack {
                WatchRoundButton(systemImage: "flag.fill", label: "Flag this moment", enabled: active && !phone.isSending) {
                    Task { await run(.marker) }
                }
                Spacer(minLength: 0)
                Button {
                    Task { await run(active ? .stop : .start) }
                } label: {
                    ZStack {
                        RecordGlyph(isStop: status?.phase == .recording, size: 64, red: Theme.record)
                        if phone.isSending { ProgressView() }
                    }
                }
                .buttonStyle(.plain)
                .disabled(phone.isSending)
                .accessibilityLabel(Text(active ? "Stop recording on iPhone" : "Record on iPhone"))
                .accessibilityIdentifier("watch-phone-record")
                Spacer(minLength: 0)
                Color.clear.frame(width: 38, height: 38)
            }
            // Keeps the side buttons clear of the display's rounded corners.
            .padding(.horizontal, 8)

            if let message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let detail {
                Text(verbatim: detail)
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
            } else if unreachable {
                Text("iPhone is not reachable. Recording on Apple Watch still works.")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // Content starts under the title and never grows up into it (run 58 screenshot).
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .navigationTitle(Text("iPhone"))
        .task(id: isVisible && !dimmed) {
            // Ask for the iPhone's state only while this page is on screen (and the display is on).
            guard isVisible && !dimmed else { return }
            while !Task.isCancelled {
                await phone.refreshStatus()
                unreachable = !phone.isReachable
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func statusText(_ status: WatchLink.Status?) -> LocalizedStringResource {
        // The page title already says iPhone: the line says what is known, never repeats it.
        guard let status else { return unreachable ? "Not reachable" : "Connecting…" }
        switch status.phase {
        case .idle: return "Ready on iPhone"
        case .starting: return "Starting…"
        case .recording: return "Recording on iPhone"
        case .paused: return "Paused"
        case .interrupted: return "Interrupted"
        case .saving: return "Saving…"
        }
    }

    private func run(_ action: WatchLink.Action) async {
        message = nil
        detail = nil
        do {
            let reply = try await services.phone.send(action)
            switch reply.outcome {
            case .recording:
                WKInterfaceDevice.current().play(.start)
                message = "Recording on iPhone"
            case .alreadyRecording: message = "Already recording"
            case .saved:
                WKInterfaceDevice.current().play(.stop)
                message = "Saved on iPhone"
            case .notRecording: message = "Not recording"
            case .flagAdded:
                WKInterfaceDevice.current().play(.click)
                message = "Flag added"
            case .status: break
            case .expired, .duplicate: message = "The command arrived too late and was ignored. Try again."
            case .failed:
                WKInterfaceDevice.current().play(.failure)
                detail = reply.message
                if detail == nil { message = "Recording could not start." }
            }
        } catch {
            WKInterfaceDevice.current().play(.failure)
            unreachable = true
        }
    }
}
