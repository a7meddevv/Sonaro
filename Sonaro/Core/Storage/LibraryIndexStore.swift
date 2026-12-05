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
        guard exists else { return nil }
        return try Self.open(try Data(contentsOf: url), privateKey: privateKey)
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
        let key = SymmetricKey(size: .bits256)
        let wrapped = try KeyWrapping.wrap(key, for: publicKey, recordingID: bindingID)
        var header = ByteWriter()
        header.append(raw: magic)
        header.append(currentVersion)
        header.appendBlob(wrapped.ephemeralPublicKey)
        header.appendBlob(wrapped.sealedKey)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let plaintext = try encoder.encode(index)
        guard let combined = try AES.GCM.seal(plaintext, using: key, authenticating: header.data).combined else {
            throw LibraryIndexError.malformed
        }
        return header.data + combined
    }

    static func open(_ data: Data, privateKey: any KeyAgreementPrivateKey) throws -> LibraryIndex {
        var reader = ByteReader(data)
        let wrapped: WrappedKey
        do {
            guard try reader.readRaw(magic.count) == magic else { throw LibraryIndexError.malformed }
            let version = try reader.read(UInt16.self)
            guard version == currentVersion else { throw LibraryIndexError.unsupportedVersion(version) }
            wrapped = WrappedKey(ephemeralPublicKey: try reader.readBlob(), sealedKey: try reader.readBlob())
        } catch let error as LibraryIndexError {
            throw error
        } catch {
            throw LibraryIndexError.malformed
        }
        let headerLength = reader.offset
        let bytes = Data(data)
        let header = bytes.prefix(headerLength)
        let body = bytes.dropFirst(headerLength)

        // Key-agreement errors (for example a cancelled authentication) are not damage: rethrow them
        // unchanged so the caller retries later instead of setting the file aside.
        let key: SymmetricKey
        do {
            key = try KeyWrapping.unwrap(wrapped, recordingID: bindingID, using: privateKey)
        } catch is KeyWrappingError {
            throw LibraryIndexError.unreadable
        }
        do {
            let plaintext = try AES.GCM.open(try AES.GCM.SealedBox(combined: body), using: key, authenticating: header)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .secondsSince1970
            return try decoder.decode(LibraryIndex.self, from: plaintext)
        } catch {
            throw LibraryIndexError.unreadable
        }
    }
}
