import CryptoKit
import Foundation

/// Recording keys that were set aside when the library key changed (Face ID turned on or off, or
/// the one-time migration from the original always-protected key).
///
/// A recording's header holds its key wrapped to the library key that was active when it was made,
/// and headers are authenticated, so they are never rewritten. When the library key changes, the
/// keys of existing recordings are collected into this file, sealed to the new library key, and the
/// old library key is deleted. Without the new private key nothing here can be read.
///
/// File `keyring.snrk`, version 1 — same construction as the library index:
///   "SNRK" | version u16 | blob(ephemeral public key) | blob(sealed file key) | AES-GCM combined(JSON)
struct LibraryKeyring: Equatable, Sendable {
    /// Raw 256-bit recording keys by recording ID.
    var keys: [UUID: Data] = [:]

    func key(for id: UUID) -> SymmetricKey? {
        keys[id].map { SymmetricKey(data: $0) }
    }

    mutating func set(_ key: SymmetricKey, for id: UUID) {
        keys[id] = key.withUnsafeBytes { Data($0) }
    }
}

extension LibraryKeyring: Codable {
    private struct Entry: Codable {
        var id: UUID
        var key: Data
    }

    init(from decoder: Decoder) throws {
        let entries = try decoder.singleValueContainer().decode([Entry].self)
        keys = Dictionary(entries.map { ($0.id, $0.key) }, uniquingKeysWith: { first, _ in first })
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(keys.map { Entry(id: $0.key, key: $0.value) }.sorted { $0.id.uuidString < $1.id.uuidString })
    }
}

struct LibraryKeyringStore: Sendable {
    static let magic = Data("SNRK".utf8)
    static let currentVersion: UInt16 = 1
    /// Domain separation for the key wrap: never a recording ID, never the index binding.
    static let bindingID = UUID(uuidString: "53A0F1D0-1DE0-4000-8000-000000000002")!

    let url: URL

    static func live() throws -> LibraryKeyringStore {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        return try LibraryKeyringStore(directory: support.appendingPathComponent("Library", isDirectory: true))
    }

    init(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        url = directory.appendingPathComponent("keyring.snrk")
    }

    var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    /// Tries each key in turn (active first). Returns nil when there is no keyring.
    /// Throws `LibraryIndexError.unreadable` if none of the keys opens it.
    func load(privateKeys: [any KeyAgreementPrivateKey]) throws -> LibraryKeyring? {
        guard exists else { return nil }
        let data = try Data(contentsOf: url)
        var damage = LibraryIndexError.unreadable
        for key in privateKeys {
            do {
                return try SealedLibraryFile.open(data, magic: Self.magic, version: Self.currentVersion,
                                                  bindingID: Self.bindingID, privateKey: key, as: LibraryKeyring.self)
            } catch let error as LibraryIndexError {
                damage = error
            }
        }
        throw damage
    }

    func save(_ keyring: LibraryKeyring, publicKey: P256.KeyAgreement.PublicKey) throws {
        if keyring.keys.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return
        }
        let sealed = try SealedLibraryFile.seal(keyring, magic: Self.magic, version: Self.currentVersion,
                                                bindingID: Self.bindingID, to: publicKey)
        try sealed.write(to: url, options: [.atomic, .completeFileProtection])
    }
}

/// Seal/open shared by the library index and the keyring: a fresh file key per save, wrapped to the
/// library public key, AES-GCM over JSON with the header authenticated as associated data.
enum SealedLibraryFile {
    static func seal<T: Encodable>(_ value: T, magic: Data, version: UInt16, bindingID: UUID,
                                   to publicKey: P256.KeyAgreement.PublicKey) throws -> Data {
        let key = SymmetricKey(size: .bits256)
        let wrapped = try KeyWrapping.wrap(key, for: publicKey, recordingID: bindingID)
        var header = ByteWriter()
        header.append(raw: magic)
        header.append(version)
        header.appendBlob(wrapped.ephemeralPublicKey)
        header.appendBlob(wrapped.sealedKey)
        let plaintext = try JSONEncoder().encode(value)
        guard let combined = try AES.GCM.seal(plaintext, using: key, authenticating: header.data).combined else {
            throw LibraryIndexError.malformed
        }
        return header.data + combined
    }

    static func open<T: Decodable>(_ data: Data, magic: Data, version expected: UInt16, bindingID: UUID,
                                   privateKey: any KeyAgreementPrivateKey, as type: T.Type) throws -> T {
        var reader = ByteReader(data)
        let wrapped: WrappedKey
        do {
            guard try reader.readRaw(magic.count) == magic else { throw LibraryIndexError.malformed }
            let version = try reader.read(UInt16.self)
            guard version == expected else { throw LibraryIndexError.unsupportedVersion(version) }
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
            return try JSONDecoder().decode(T.self, from: plaintext)
        } catch {
            throw LibraryIndexError.unreadable
        }
    }
}

/// Finds the key of a recording: from the keyring first, otherwise by unwrapping its header with
/// any available library private key (the active one first). Lives in memory only while unlocked.
final class RecordingKeys: @unchecked Sendable {
    let keyring: LibraryKeyring
    let privateKeys: [(slot: LibraryKeySlot?, key: any KeyAgreementPrivateKey)]

    init(keyring: LibraryKeyring = LibraryKeyring(), privateKeys: [(slot: LibraryKeySlot?, key: any KeyAgreementPrivateKey)]) {
        self.keyring = keyring
        self.privateKeys = privateKeys
    }

    /// One private key and no keyring (tests, tools).
    convenience init(_ privateKey: any KeyAgreementPrivateKey) {
        self.init(privateKeys: [(slot: nil, key: privateKey)])
    }

    func key(for id: UUID, wrapped: WrappedKey) throws -> SymmetricKey {
        if let key = keyring.key(for: id) { return key }
        var lastError: Error = KeyWrappingError.unwrapFailed
        for entry in privateKeys {
            do { return try KeyWrapping.unwrap(wrapped, recordingID: id, using: entry.key) }
            catch { lastError = error }
        }
        throw lastError
    }
}

/// Collects the keys of every recording on disk, for a keyring sealed to a new library key.
enum LibraryKeyCollector {
    /// Returns the keyring to keep and the recordings whose key could not be found (unreadable files).
    static func collect(store: RecordingStore, keys: RecordingKeys) -> (keyring: LibraryKeyring, missing: [UUID]) {
        var keyring = LibraryKeyring()
        var missing: [UUID] = []
        for id in store.recordingIDs() {
            var found: SymmetricKey?
            for url in store.segmentURLs(id) {
                guard let reader = try? SegmentReader(url: url), reader.header.recordingID == id else { continue }
                if let key = try? keys.key(for: id, wrapped: reader.header.wrappedKey) {
                    found = key
                    break
                }
            }
            if let found { keyring.set(found, for: id) } else { missing.append(id) }
        }
        return (keyring, missing)
    }
}
