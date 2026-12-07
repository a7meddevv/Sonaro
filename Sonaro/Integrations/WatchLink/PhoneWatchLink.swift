#if os(iOS)
import CryptoKit
import Foundation
import UIKit
import WatchConnectivity

/// The iPhone end of the Apple Watch link (1.0 (11)). Executes the watch's recording commands on the
/// one engine (through `RecordingCommands`, like every other surface), answers with the engine's real
/// state, publishes the library PUBLIC key for recordings the person sends from the watch, and
/// receives those recordings (verified before they join the library). See `WatchLinkProtocol.swift`.
@MainActor
final class PhoneWatchLink: NSObject {
    static let shared = PhoneWatchLink()

    private var ledger = WatchCommandLedger()
    private var session: WCSession? { WCSession.isSupported() ? WCSession.default : nil }

    /// Received segments wait here (still encrypted) until the whole recording has arrived and the
    /// library is open to verify it. Application Support/Incoming/<transfer>/; never backed up.
    nonisolated static var incomingRoot: URL? {
        guard let support = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                         appropriateFor: nil, create: true) else { return nil }
        return support.appendingPathComponent("Incoming", isDirectory: true)
    }

    func activate() {
        guard let session else { return }
        session.delegate = self
        session.activate()
    }

    /// Shares the library public key (not secret) so the watch can wrap recording keys to it.
    func publishPublicKey(_ key: P256.KeyAgreement.PublicKey) {
        guard let session, session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        try? session.updateApplicationContext(["sonaro.phoneKey": key.x963Representation])
    }

    // MARK: - Commands

    private func handle(_ command: WatchLink.Command) async -> WatchLink.Reply {
        let commands = RecordingCommands.self
        func reply(_ outcome: WatchLink.Outcome, _ message: String? = nil) -> WatchLink.Reply {
            WatchLink.Reply(commandID: command.id, outcome: outcome, status: Self.status(), message: message)
        }
        switch command.validity() {
        case .valid: break
        case .expired, .clockMismatch: return reply(.expired)
        }
        guard ledger.admit(command.id) else { return reply(.duplicate) }
        switch command.action {
        case .status:
            return reply(.status)
        case .start:
            do {
                let outcome = try await commands.startFromWatch()
                return reply(outcome == .alreadyRecording ? .alreadyRecording : .recording)
            } catch {
                let message = (error as? RecordingIntentError).map { String(localized: $0.localizedStringResource) }
                return reply(.failed, message ?? String(localized: "Recording could not start."))
            }
        case .stop:
            return reply(await commands.stop(command: "Watch") ? .saved : .notRecording)
        case .marker:
            return reply(commands.addMarker(command: "Watch") ? .flagAdded : .notRecording)
        }
    }

    static func status(now: Date = Date()) -> WatchLink.Status {
        let engine = AppServices.shared.engine
        let phase: WatchLink.Status.Phase
        switch engine.state {
        case .idle, .failed: phase = .idle
        case .preparing: phase = .starting
        case .recording: phase = engine.hasAudio ? .recording : .starting
        case .paused: phase = .paused
        case .interrupted: phase = .interrupted
        case .finalizing: phase = .saving
        }
        return WatchLink.Status(phase: phase, seconds: engine.state.isActive ? engine.capturedSeconds : 0, sentAt: now)
    }

    // MARK: - Recordings sent from the watch

    /// Verifies and adds every complete transfer that is waiting. Needs the library open (its keys);
    /// otherwise the files simply wait, encrypted, for the next time.
    func importPendingTransfers() async {
        // Never while the library key moves (the keyring is being rewritten).
        guard !AppServices.shared.isChangingKey, let root = Self.incomingRoot,
              let folders = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        let library = AppServices.shared.library
        for folder in folders {
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("manifest.json")),
                  let manifest = try? JSONDecoder().decode(RecordingTransferManifest.self, from: data) else { continue }
            let urls = (0 ..< manifest.segmentCount).map { Self.segmentURL(in: folder, index: $0) }
            guard urls.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { continue } // still arriving
            do {
                let digest = try await library.importFromWatch(manifest: manifest, segmentURLs: urls)
                sendReceipt(RecordingTransferReceipt(transferID: manifest.transferID, recordingID: manifest.recordingID,
                                                     accepted: true, audioDigest: digest))
                try? FileManager.default.removeItem(at: folder)
            } catch RecordingLibrary.ImportError.notLoaded {
                return // try again once the library is open
            } catch {
                // Damaged or incomplete: never added; the watch keeps its copy and may send again.
                sendReceipt(RecordingTransferReceipt(transferID: manifest.transferID, recordingID: manifest.recordingID,
                                                     accepted: false, audioDigest: nil))
                try? FileManager.default.removeItem(at: folder)
            }
        }
    }

    /// A receipt is not a command: queued delivery is fine (the watch deletes nothing without it).
    private func sendReceipt(_ receipt: RecordingTransferReceipt) {
        guard let session, session.activationState == .activated else { return }
        session.transferUserInfo(WatchLink.encode(receipt).merging(["sonaro.kind": "receipt"]) { $1 })
    }

    nonisolated static func segmentURL(in folder: URL, index: Int) -> URL {
        folder.appendingPathComponent(String(format: "segment-%05u.%@", index, RecordingStore.segmentExtension))
    }

    /// Moves a received file into the waiting area. Called on the delegate queue: the system deletes
    /// the file when the delegate method returns, so it must be moved synchronously.
    nonisolated static func stage(_ file: URL, metadata: [String: Any]?) -> Bool {
        guard let root = incomingRoot, let entry = RecordingTransferManifest.from(fileMetadata: metadata),
              entry.segment >= 0, entry.segment < entry.manifest.segmentCount else { return false }
        let manifest = entry.manifest
        let segment = entry.segment
        let folder = root.appendingPathComponent(manifest.transferID.uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var mutableRoot = root
            try? mutableRoot.setResourceValues(values)
            let target = segmentURL(in: folder, index: segment)
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: file, to: target)
            let manifestURL = folder.appendingPathComponent("manifest.json")
            if !FileManager.default.fileExists(atPath: manifestURL.path) {
                try JSONEncoder().encode(manifest).write(to: manifestURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
            return true
        } catch {
            return false
        }
    }
}

extension PhoneWatchLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
                             error: Error?) {
        guard activationState == .activated else { return }
        Task { @MainActor in AppServices.shared.publishLibraryKeyToWatch() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate() // switching to another paired watch
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in AppServices.shared.publishLibraryKeyToWatch() }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                             replyHandler: @escaping ([String: Any]) -> Void) {
        guard let command = WatchLink.decode(WatchLink.Command.self, from: message) else {
            replyHandler([:])
            return
        }
        let reply = UncheckedSendableBox(replyHandler)
        Task { @MainActor in
            let answer = await PhoneWatchLink.shared.handle(command)
            reply.value(WatchLink.encode(answer))
        }
    }

    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        guard Self.stage(file.fileURL, metadata: file.metadata) else { return }
        Task { @MainActor in await PhoneWatchLink.shared.importPendingTransfers() }
    }
}

/// Carries a WatchConnectivity reply handler to the main actor (it is called exactly once).
struct UncheckedSendableBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}
#endif
