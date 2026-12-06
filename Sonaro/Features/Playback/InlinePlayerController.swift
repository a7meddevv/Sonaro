import Foundation
import Observation
import SwiftUI

/// Which recording is open in a list, and its player waveform. There is one expanded row in the whole
/// app and one `EncryptedAudioPlayer`: opening another recording stops and releases the previous one
/// first, so two recordings never play together. Lists only read `expandedID`; playback time is read
/// only by the open row, so the list does not redraw while audio plays.
@MainActor
@Observable
final class InlinePlayerController {
    private(set) var expandedID: UUID?
    /// The open recording could not be prepared for playback.
    private(set) var loadFailed = false
    /// Player waveforms of recently opened recordings (decrypted from the encrypted cache on demand).
    private(set) var overviews: [UUID: [Float]] = [:]

    @ObservationIgnored private var recent: [UUID] = []
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    private static let overviewLimit = 12

    func isExpanded(_ id: UUID) -> Bool { expandedID == id }

    /// Tap on a row: opens it (closing any other), or closes it when it is the open one.
    /// Playback state changes never ride on the open/close animation (they only swap symbols and
    /// times inside a panel of fixed size).
    private static func withoutAnimation(_ body: () -> Void) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction, body)
    }

    func toggle(_ recording: RecordingSummary, services: AppServices) {
        if expandedID == recording.id {
            collapse(services: services)
        } else {
            expand(recording, services: services)
        }
    }

    func expand(_ recording: RecordingSummary, services: AppServices) {
        loadTask?.cancel()
        if let loaded = services.player.loadedID, loaded != recording.id { Self.withoutAnimation { services.player.unload() } }
        expandedID = recording.id
        loadFailed = false
        let id = recording.id
        loadTask = Task { [weak self] in await self?.load(recording, id: id, services: services) }
    }

    /// Closes the open row and releases playback (audio session, decoder, buffers).
    func collapse(services: AppServices) {
        loadTask?.cancel()
        loadTask = nil
        expandedID = nil
        loadFailed = false
        if services.player.loadedID != nil { Self.withoutAnimation { services.player.unload() } }
    }

    /// Recordings that left the list (deleted, erased).
    func forget(_ ids: Set<UUID>, services: AppServices) {
        if let expandedID, ids.contains(expandedID) { collapse(services: services) }
        for id in ids { overviews[id] = nil }
        recent.removeAll { ids.contains($0) }
    }

    /// Everything: nothing that revealed a recording stays in memory.
    func reset(services: AppServices) {
        collapse(services: services)
        overviews = [:]
        recent = []
    }

    private func load(_ recording: RecordingSummary, id: UUID, services: AppServices) async {
        guard recording.integrity != .unreadable, let context = services.access.context else { return }
        if services.player.loadedID != id {
            do {
                let source = try await services.library.playbackSource(for: id, context: context)
                guard !Task.isCancelled, expandedID == id else { return }
                services.player.load(source, id: id)
            } catch {
                if !Task.isCancelled, expandedID == id { loadFailed = true }
                return
            }
        }
        guard overviews[id] == nil else { return }
        // The waveform is optional; playback never waits for it.
        guard let peaks = try? await services.library.overview(for: id), !Task.isCancelled else { return }
        remember(peaks, for: id)
    }

    private func remember(_ peaks: [Float], for id: UUID) {
        overviews[id] = peaks
        recent.removeAll { $0 == id }
        recent.append(id)
        while recent.count > Self.overviewLimit {
            overviews[recent.removeFirst()] = nil
        }
    }
}
