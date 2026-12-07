import CryptoKit
import Foundation
import Observation
import WatchConnectivity

/// The watch end of the link to Sonaro on iPhone (see `WatchLinkProtocol.swift`).
/// Recording commands go only with `sendMessage` (now or never, with a short expiry); nothing is
/// queued for later. The iPhone's state is shown only while it is fresh.
@MainActor
@Observable
final class WatchPhoneLink: NSObject {
    /// The iPhone's library PUBLIC key, for wrapping recording keys of recordings sent to it.
    private(set) var phoneKey: P256.KeyAgreement.PublicKey?
    private(set) var isReachable = false
    private(set) var isCompanionInstalled = false
    /// The last status the iPhone sent, with the time it read it.
    private(set) var phoneStatus: WatchLink.Status?
    /// A command is on its way (the buttons wait instead of sending twice).
    private(set) var isSending = false

    @ObservationIgnored var onReceipt: ((RecordingTransferReceipt) -> Void)?
    /// Segment transfers still under way, by recording.
    @ObservationIgnored private var outstanding: [UUID: Int] = [:]

    private var session: WCSession? { WCSession.isSupported() ? WCSession.default : nil }

    func activate() {
        guard let session else { return }
        session.delegate = self
        session.activate()
    }

    enum SendError: Error {
        case unreachable
        case noAnswer
    }

    /// Sends one command and waits for the iPhone's answer (a few seconds at most).
    func send(_ action: WatchLink.Action) async throws -> WatchLink.Reply {
        guard let session, session.activationState == .activated, session.isReachable else {
            isReachable = false
            throw SendError.unreachable
        }
        isSending = true
        defer { isSending = false }
        let command = WatchLink.Command(action: action)
        let message = WatchLink.encode(command)
        let reply: WatchLink.Reply = try await withCheckedThrowingContinuation { continuation in
            let once = ResumeOnce(continuation)
            session.sendMessage(message, replyHandler: { answer in
                if let reply = WatchLink.decode(WatchLink.Reply.self, from: answer) {
                    once.resume(returning: reply)
                } else {
                    once.resume(throwing: SendError.noAnswer)
                }
            }, errorHandler: { _ in
                once.resume(throwing: SendError.unreachable)
            })
            Task {
                try? await Task.sleep(for: .seconds(WatchLink.commandLifetime))
                once.resume(throwing: SendError.noAnswer)
            }
        }
        phoneStatus = reply.status
        return reply
    }

    /// Asks for the iPhone's current state (used while the iPhone page is on screen).
    func refreshStatus() async {
        guard let reply = try? await send(.status) else { return }
        phoneStatus = reply.status
    }

    /// Sends every segment of a recording (encrypted, unchanged) with its manifest.
    func sendRecording(_ manifest: RecordingTransferManifest, files: [URL]) -> Bool {
        guard let session, session.activationState == .activated, session.isCompanionAppInstalled else { return false }
        outstanding[manifest.recordingID] = files.count
        for (position, url) in files.enumerated() {
            session.transferFile(url, metadata: manifest.fileMetadata(segment: position))
        }
        return true
    }

    fileprivate func update(from session: WCSession) {
        isReachable = session.isReachable
        isCompanionInstalled = session.isCompanionAppInstalled
        if let data = session.receivedApplicationContext["sonaro.phoneKey"] as? Data {
            phoneKey = try? P256.KeyAgreement.PublicKey(x963Representation: data)
        }
    }

    fileprivate func received(userInfo: [String: Any]) {
        guard userInfo["sonaro.kind"] as? String == "receipt",
              let receipt = WatchLink.decode(RecordingTransferReceipt.self, from: userInfo) else { return }
        outstanding[receipt.recordingID] = nil
        onReceipt?(receipt)
    }

    fileprivate func transferFinished(recording id: UUID?, failed: Bool) {
        guard let id else { return }
        if failed {
            outstanding[id] = nil
            WatchServices.shared.library.transferFailed(id)
        }
    }
}

extension WatchPhoneLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
                             error: Error?) {
        Task { @MainActor in self.update(from: session) }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.update(from: session) }
    }

    nonisolated func sessionCompanionAppInstalledDidChange(_ session: WCSession) {
        Task { @MainActor in self.update(from: session) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in self.update(from: session) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        let box = SendableDictionary(userInfo)
        Task { @MainActor in self.received(userInfo: box.value) }
    }

    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        let id = RecordingTransferManifest.from(fileMetadata: fileTransfer.file.metadata)?.manifest.recordingID
        let failed = error != nil
        Task { @MainActor in self.transferFinished(recording: id, failed: failed) }
    }
}

/// Resumes a continuation once, whichever of reply, error or timeout comes first.
private final class ResumeOnce<T: Sendable>: @unchecked Sendable {
    private var continuation: CheckedContinuation<T, Error>?
    private let lock = NSLock()

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    func resume(returning value: T) {
        take()?.resume(returning: value)
    }

    func resume(throwing error: Error) {
        take()?.resume(throwing: error)
    }

    private func take() -> CheckedContinuation<T, Error>? {
        lock.lock(); defer { lock.unlock() }
        let c = continuation
        continuation = nil
        return c
    }
}

private struct SendableDictionary: @unchecked Sendable {
    let value: [String: Any]
    init(_ value: [String: Any]) { self.value = value }
}
