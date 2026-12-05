import Foundation

/// File layout: Application Support/Recordings/<uuid>/segment-00000.snra …
/// The whole tree is excluded from device backups (keys are device-bound anyway).
struct RecordingStore: Sendable {
    let root: URL

    static let segmentExtension = "snra"

    static func live() throws -> RecordingStore {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        return try RecordingStore(root: support.appendingPathComponent("Recordings", isDirectory: true))
    }

    init(root: URL) throws {
        self.root = root
        try Self.makeDirectory(root)
    }

    func recordingDirectory(_ id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    func createRecordingDirectory(_ id: UUID) throws -> URL {
        let dir = recordingDirectory(id)
        try Self.makeDirectory(dir)
        return dir
    }

    func segmentURL(_ id: UUID, index: UInt32) -> URL {
        recordingDirectory(id).appendingPathComponent(String(format: "segment-%05u.%@", index, Self.segmentExtension))
    }

    /// Encrypted waveform peaks for the player (see `PlaybackSource.cachedOverview`).
    func overviewURL(_ id: UUID) -> URL {
        recordingDirectory(id).appendingPathComponent("overview.snrw")
    }

    func recordingIDs() -> [UUID] {
        let items = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return items.compactMap { UUID(uuidString: $0.lastPathComponent) }
    }

    func segmentURLs(_ id: UUID) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: recordingDirectory(id), includingPropertiesForKeys: nil)) ?? []
        return items.filter { $0.pathExtension == Self.segmentExtension }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func size(of id: UUID) -> Int64 {
        segmentURLs(id).reduce(0) { total, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return total + Int64(size)
        }
    }

    /// Removes all files of a recording. The wrapped key lives only in these files, so deleting them
    /// also discards the only copy of the recording key (cryptographic erasure, best effort on flash).
    func delete(_ id: UUID) throws {
        try FileManager.default.removeItem(at: recordingDirectory(id))
    }

    /// Upgrades finished segments to complete protection. Fails harmlessly while the device is locked.
    func upgradeProtection(_ id: UUID) {
        for url in segmentURLs(id) {
            try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        }
    }

    private static func makeDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.completeUnlessOpen])
        var mutable = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutable.setResourceValues(values)
    }
}
