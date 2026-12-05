import CryptoKit
import Foundation

enum LibraryIndexError: Error, Equatable {
    case malformed
    case unsupportedVersion(UInt16)
    /// Authentication failed: wrong library key, or the file was modified or damaged.
    case unreadable
}

/// The user's organisation of the library (titles, folders, tags, favourites, Recently Deleted),
/// kept in one encrypted file. No plaintext metadata ever reaches the disk.
///
/// File `index.snri`, version 1:
///   "SNRI" | version u16 | blob(ephemeral public key) | blob(sealed index key) | AES-GCM combined(JSON)
/// Every save uses a fresh random index key wrapped to the library public key (same scheme as
/// recording keys, bound to `bindingID`). The header bytes are authenticated as associated data.
struct LibraryIndexStore: Sendable {
    static let magic = Data("SNRI".utf8)
    static let currentVersion: UInt16 = 1
    /// Domain separation for the key wrap: never a recording ID.
    static let bindingID = UUID(uuidString: "53A0F1D0-1DE0-4000-8000-000000000001")!

    let url: URL

    static func live() throws -> LibraryIndexStore {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        return try LibraryIndexStore(directory: support.appendingPathComponent("Library", isDirectory: true))
    }

    init(directory: URL) throws {
        // Only read and written while the app is unlocked, so complete protection is always possible.
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        var mutable = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutable.setResourceValues(values)
        url = directory.appendingPathComponent("index.snri")
    }

    var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    /// Returns nil when no index has been saved yet.
    func load(privateKey: any KeyAgreementPrivateKey) throws -> LibraryIndex? {
        try load(privateKeys: [privateKey])
    }

    /// Tries each key in turn (active first): after an interrupted change of library key the index
    /// may still be sealed to the previous key.
    func load(privateKeys: [any KeyAgreementPrivateKey]) throws -> LibraryIndex? {
        guard exists else { return nil }
        let data = try Data(contentsOf: url)
        // Other errors (a cancelled authentication) propagate at once: they are not damage.
        var damage = LibraryIndexError.unreadable
        for key in privateKeys {
            do { return try Self.open(data, privateKey: key) }
            catch let error as LibraryIndexError { damage = error }
        }
        throw damage
    }

    func save(_ index: LibraryIndex, publicKey: P256.KeyAgreement.PublicKey) throws {
        let sealed = try Self.seal(index, to: publicKey)
        try sealed.write(to: url, options: [.atomic, .completeFileProtection])
    }

    /// Moves an unreadable index aside instead of overwriting it, so nothing is silently lost.
    func quarantine() {
        let stamp = Int(Date().timeIntervalSince1970)
        let target = url.deletingLastPathComponent().appendingPathComponent("index-unreadable-\(stamp).snri")
        try? FileManager.default.moveItem(at: url, to: target)
    }

    // MARK: - Format

    static func seal(_ index: LibraryIndex, to publicKey: P256.KeyAgreement.PublicKey) throws -> Data {
        // Dates use the default strategy (seconds since 2001 as stored by Date), which round-trips exactly.
        try SealedLibraryFile.seal(index, magic: magic, version: currentVersion, bindingID: bindingID, to: publicKey)
    }

    static func open(_ data: Data, privateKey: any KeyAgreementPrivateKey) throws -> LibraryIndex {
        try SealedLibraryFile.open(data, magic: magic, version: currentVersion, bindingID: bindingID,
                                   privateKey: privateKey, as: LibraryIndex.self)
    }
}
