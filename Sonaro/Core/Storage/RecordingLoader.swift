import CryptoKit
import Foundation

/// Reads recordings from disk after authentication. Runs off the main actor.
/// Recordings that did not close cleanly are reported as `.recovered` — every chunk that was fully
/// written is still authenticated and playable; nothing is rewritten or deleted.
enum RecordingLoader {
    static func loadAll(store: RecordingStore, keys: RecordingKeys, excluding active: UUID?) -> [RecordingSummary] {
        store.recordingIDs()
            .filter { $0 != active }
            .map { load($0, store: store, keys: keys) }
            .sorted { $0.metadata.createdAt > $1.metadata.createdAt }
    }

    static func load(_ id: UUID, store: RecordingStore, privateKey: any KeyAgreementPrivateKey) -> RecordingSummary {
        load(id, store: store, keys: RecordingKeys(privateKey))
    }

    static func load(_ id: UUID, store: RecordingStore, keys: RecordingKeys) -> RecordingSummary {
        let urls = store.segmentURLs(id)
        var summary = RecordingSummary(id: id, metadata: placeholderMetadata(for: id, store: store), duration: 0,
                                       sampleRate: 0, channelCount: 0, segmentCount: urls.count,
                                       sizeBytes: store.size(of: id), integrity: .complete, events: [])
        guard !urls.isEmpty else {
            summary.integrity = .unreadable
            return summary
        }

        var key: SymmetricKey?
        var elapsed: TimeInterval = 0
        var sawFinalComplete = false

        for (position, url) in urls.enumerated() {
            guard let reader = try? SegmentReader(url: url), reader.header.recordingID == id,
                  reader.header.segmentIndex == UInt32(position) else {
                summary.integrity = position == 0 ? .unreadable : .recovered
                summary.damageNote = "segment \(position) unreadable"
                break
            }
            if key == nil {
                key = try? keys.key(for: id, wrapped: reader.header.wrappedKey)
            }
            guard let key else {
                summary.integrity = .unreadable
                return summary
            }
            if position == 0 {
                summary.sampleRate = reader.header.sampleRate
                summary.channelCount = Int(reader.header.channelCount)
            }
            guard let scan = try? reader.scan() else {
                summary.integrity = .recovered
                break
            }
            let rate = reader.header.sampleRate
            for location in scan.chunks {
                switch location.type {
                case .metadata where position == 0:
                    if let metadata = try? reader.decode(RecordingMetadata.self, at: location, key: key) {
                        summary.metadata = metadata
                    }
                case .event:
                    if let event = try? reader.decode(RecordingEvent.self, at: location, key: key) {
                        summary.events.append(TimelineEvent(event: event, seconds: elapsed + Double(event.frame) / rate))
                    }
                case .final:
                    if let final = try? reader.decode(SegmentFinal.self, at: location, key: key), final.recordingComplete {
                        sawFinalComplete = true
                    }
                default:
                    break
                }
            }
            if let damage = scan.damage { summary.damageNote = String(describing: damage) }
            if !scan.hasFinal || scan.damage != nil { summary.integrity = .recovered }
            elapsed += Double(scan.audioFrames) / rate
        }

        summary.duration = elapsed
        if summary.integrity == .complete && !sawFinalComplete { summary.integrity = .recovered }
        return summary
    }

    private static func placeholderMetadata(for id: UUID, store: RecordingStore) -> RecordingMetadata {
        let created = (try? store.recordingDirectory(id).resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
        return RecordingMetadata(createdAt: created, name: String(localized: "Unreadable recording"),
                                 mode: .maximumQuality, inputName: "", inputPortType: "")
    }
}
