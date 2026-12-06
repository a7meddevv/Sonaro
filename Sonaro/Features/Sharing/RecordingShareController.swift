import Observation
import SwiftUI
import UIKit

/// Share a recording as a lossless audio file (see `AudioExporter`). The copy is prepared only when
/// the person taps Share, in the background, with progress and cancel for long recordings; the
/// system share sheet then offers it, and the copy is deleted when the sheet closes, on cancel or
/// failure, when the library locks, and at the next launch. The original is never changed.
/// Nothing here uses the network: the share sheet's targets are chosen by the person.
@MainActor
@Observable
final class RecordingShareController {
    enum Phase: Equatable {
        case idle
        case preparing(UUID)
        case presenting(UUID)
    }

    private(set) var phase: Phase = .idle
    private(set) var progress: Double = 0
    /// Shown only when preparing takes a moment, so short recordings go straight to the sheet.
    var showsProgress = false
    var errorMessage: String?
    /// The one-time notice that a shared copy is not protected by Sonaro.
    var pendingNotice: RecordingSummary?

    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var exportTask: Task<(folder: URL, files: [URL]), Error>?
    @ObservationIgnored private var ready: (folder: URL, files: [URL])?
    /// Held until the sheet closes, so a refused presentation can be detected and retried.
    @ObservationIgnored private var sheet: UIViewController?
    @ObservationIgnored private var sheetShown = false
    @ObservationIgnored private let defaults: UserDefaults
    private static let noticeKey = "share.unprotectedNoticeShown"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Preparing the copy (the share sheet is not up yet).
    func isBusy(with id: UUID) -> Bool {
        phase == .preparing(id)
    }

    /// Starts sharing. A second tap while a copy is being prepared or shown does nothing, so repeated
    /// taps never create extra copies.
    func share(_ recording: RecordingSummary, services: AppServices) {
        // A sheet closed in a way that did not report back (it is no longer on screen): tidy up.
        if case .presenting = phase, sheetShown, sheet?.presentingViewController == nil { finish() }
        guard phase == .idle, services.lock.isUnlocked else { return }
        if !defaults.bool(forKey: Self.noticeKey) {
            pendingNotice = recording
            return
        }
        start(recording, services: services)
    }

    /// After the one-time notice.
    func confirmNotice(services: AppServices) {
        defaults.set(true, forKey: Self.noticeKey)
        guard let recording = pendingNotice else { return }
        pendingNotice = nil
        start(recording, services: services)
    }

    private func start(_ recording: RecordingSummary, services: AppServices) {
        let id = recording.id
        let name = recording.title
        phase = .preparing(id)
        progress = 0
        errorMessage = nil
        work = Task { [weak self] in
            // Instant feedback is the button's spinner; the progress sheet appears only if it takes a while.
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, self.phase == .preparing(id) else { return }
            self.showsProgress = true
        }
        let relay = ProgressRelay { [weak self] value in self?.progress = value }
        exportTask = Task.detached(priority: .utility) {
            let source = try await services.library.exportSource(for: id)
            return try AudioExporter.export(source, name: name, progress: { relay.report($0) },
                                            isCancelled: { Task.isCancelled })
        }
        let task = exportTask
        Task { [weak self] in
            guard let task else { return }
            do {
                let result = try await task.value
                self?.didPrepare(result, id: id)
            } catch {
                self?.didFail(error)
            }
        }
    }

    private func didPrepare(_ result: (folder: URL, files: [URL]), id: UUID) {
        guard phase == .preparing(id) else {
            AudioExporter.remove(result.folder) // cancelled meanwhile
            return
        }
        ready = result
        phase = .presenting(id)
        if showsProgress {
            showsProgress = false // the sheet's onDismiss presents the share sheet
            Task { [weak self] in
                // If the progress sheet was hidden before it appeared, onDismiss may never come.
                try? await Task.sleep(for: .seconds(1))
                guard let self, self.phase == .presenting(id), !self.sheetShown else { return }
                self.presentShareSheet()
            }
        } else {
            presentShareSheet()
        }
    }

    /// Called when the progress sheet has gone.
    func progressDismissed() {
        if case .presenting = phase, ready != nil, !sheetShown { presentShareSheet() }
    }

    /// Presents the system sheet once nothing else is appearing or disappearing (UIKit silently
    /// refuses a presentation during another one, e.g. while the notice alert is closing), then
    /// checks that it really appeared. Gives up after about three seconds and deletes the copy.
    private func presentShareSheet(attempt: Int = 0) {
        guard let ready, case .presenting(let id) = phase else { return finish() }
        sheetShown = true
        switch ShareSheetPresenter.present(ready.files, completion: { [weak self] in self?.finish() }) {
        case .presented(let controller):
            sheet = controller
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(800))
                guard let self, self.phase == .presenting(id), let sheet = self.sheet else { return }
                if sheet.presentingViewController == nil { self.retry(attempt, id: id) }
            }
        case .busy:
            retry(attempt, id: id)
        case .unavailable:
            finish()
        }
    }

    private func retry(_ attempt: Int, id: UUID) {
        sheet = nil
        guard attempt < 10 else { return finish() }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, self.phase == .presenting(id) else { return }
            self.presentShareSheet(attempt: attempt + 1)
        }
    }

    private func didFail(_ error: Error) {
        let wasCancelled = error is CancellationError || phase == .idle
        finish()
        guard !wasCancelled else { return }
        switch error {
        case AudioExporter.ExportError.notEnoughSpace(let needed):
            errorMessage = String(localized: "Not enough free space to prepare this recording for sharing. It needs about \(needed.formatted(.byteCount(style: .file))).")
        default:
            errorMessage = String(localized: "The recording could not be prepared for sharing. The original is unchanged.")
        }
    }

    /// Cancels preparing, or ends sharing, and deletes the copy.
    func cancel() {
        exportTask?.cancel()
        finish()
    }

    private func finish() {
        work?.cancel()
        if let sheet, sheet.presentingViewController != nil { sheet.dismiss(animated: true) }
        sheet = nil
        sheetShown = false
        if let ready { AudioExporter.remove(ready.folder) }
        ready = nil
        exportTask = nil
        phase = .idle
        showsProgress = false
        progress = 0
    }
}

/// Hands progress from the export thread to the main actor, at most once per percent.
private final class ProgressRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var last: Double = -1
    private let update: @MainActor (Double) -> Void

    init(_ update: @escaping @MainActor (Double) -> Void) { self.update = update }

    func report(_ value: Double) {
        lock.lock()
        let send = value - last >= 0.01 || value >= 1
        if send { last = value }
        lock.unlock()
        guard send else { return }
        Task { @MainActor in update(value) }
    }
}

/// Presents the system share sheet over whatever is on screen.
@MainActor
enum ShareSheetPresenter {
    enum Result {
        case presented(UIViewController)
        /// Another presentation or dismissal is running; try again shortly.
        case busy
        case unavailable
    }

    static func present(_ files: [URL], completion: @escaping () -> Void) -> Result {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
              let root = scene.keyWindow?.rootViewController else { return .unavailable }
        var top = root
        while let next = top.presentedViewController {
            if next.isBeingDismissed || next.isBeingPresented { return .busy }
            top = next
        }
        if top.transitionCoordinator != nil || top.isBeingDismissed { return .busy }
        let controller = UIActivityViewController(activityItems: files, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in completion() }
        // Also notice a swipe-down that might not report through the handler.
        let observer = DismissObserver(completion)
        controller.presentationController?.delegate = observer
        objc_setAssociatedObject(controller, &DismissObserver.key, observer, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        controller.view.accessibilityIdentifier = "share-sheet"
        if let popover = controller.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        top.present(controller, animated: true)
        return .presented(controller)
    }
}

private final class DismissObserver: NSObject, UIAdaptivePresentationControllerDelegate {
    nonisolated(unsafe) static var key: UInt8 = 0
    private let completion: () -> Void
    init(_ completion: @escaping () -> Void) { self.completion = completion }
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { completion() }
}

/// Progress sheet, error alert and the one-time notice, attached once at the root.
struct RecordingShareModifier: ViewModifier {
    @Environment(AppServices.self) private var services

    func body(content: Content) -> some View {
        @Bindable var sharing = services.sharing
        content
            .sheet(isPresented: $sharing.showsProgress, onDismiss: { sharing.progressDismissed() }) {
                ShareProgressView(progress: sharing.progress) { sharing.cancel() }
                    .presentationDetents([.height(200)])
                    .interactiveDismissDisabled()
            }
            .alert("Sharing failed", isPresented: Binding(get: { sharing.errorMessage != nil },
                                                          set: { if !$0 { sharing.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(sharing.errorMessage ?? "")
            }
            .alert("Share a copy", isPresented: Binding(get: { sharing.pendingNotice != nil },
                                                        set: { if !$0 { sharing.pendingNotice = nil } })) {
                Button("Continue") { sharing.confirmNotice(services: services) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Sonaro shares an unencrypted copy in its original quality. Once shared, that copy is not protected by Sonaro.")
            }
    }
}

private struct ShareProgressView: View {
    var progress: Double
    var cancel: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Text("Preparing audio…")
                .font(.headline)
            ProgressView(value: progress)
                .accessibilityValue(Text(progress.formatted(.percent.precision(.fractionLength(0)))))
            Button("Cancel", role: .cancel, action: cancel)
                .accessibilityIdentifier("share-cancel")
        }
        .padding(24)
    }
}

extension View {
    func recordingSharing() -> some View { modifier(RecordingShareModifier()) }
}

/// Share button content: the system share symbol, or a spinner while this recording is prepared.
struct ShareButtonLabel: View {
    var busy: Bool

    var body: some View {
        if busy {
            ProgressView()
        } else {
            Image(systemName: "square.and.arrow.up")
        }
    }
}
