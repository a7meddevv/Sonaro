import CryptoKit
import Foundation

// Sending a watch recording to the iPhone (1.0 (11)), only when the person taps "Send to iPhone".
//
// The segment files travel byte for byte as they are on the watch: still AES-256-GCM encrypted,
// never decrypted or re-encrypted on the way. A segment header is authenticated by every chunk, so
// its wrapped key cannot be rewritten; instead the recording's key is wrapped a second time, to the
// iPhone's library PUBLIC key (the same P-256 ECDH + HKDF + AES-GCM wrap as in every header). Only the
// iPhone's private key (Secure Enclave) can unwrap it; no raw key ever leaves a device.
//
// The iPhone keeps the files apart until it has verified them: every chunk authenticates with the
// unwrapped key, the segment sequence is complete, and a SHA-256 over all decrypted audio equals the
// one the watch computed before sending. Only then does the recording join the library (its key goes
// into the sealed keyring) and the iPhone confirm; the watch deletes its copy only after that
// confirmation, and only if the confirmed digest is the one it sent.

/// A wrapped key in a Codable form (the container type itself stays binary).
struct TransferWrappedKey: Codable, Equatable, Sendable {
    var ephemeralPublicKey: Data
    var sealedKey: Data

    init(_ key: WrappedKey) {
        ephemeralPublicKey = key.ephemeralPublicKey
        sealedKey = key.sealedKey
    }

    var wrappedKey: WrappedKey { WrappedKey(ephemeralPublicKey: ephemeralPublicKey, sealedKey: sealedKey) }
}

struct RecordingTransferManifest: Codable, Equatable, Sendable {
    var transferID: UUID
    var recordingID: UUID
    var segmentCount: Int
    /// The recording key wrapped to the iPhone's library public key.
    var wrappedKey: TransferWrappedKey
    /// SHA-256 over the decrypted audio chunks of every segment, in order (computed on the watch).
    var audioDigest: Data
    var audioFrames: Int
    /// The title given on the watch, sealed with the recording key (AES-GCM); nil keeps the original.
    var sealedTitle: Data?

    private static let key = "sonaro.transfer.v1"
    private static let segmentKey = "sonaro.segment"

    /// Metadata attached to each transferred segment file.
    func fileMetadata(segment: Int) -> [String: Any] {
        guard let data = try? JSONEncoder().encode(self) else { return [:] }
        return [Self.key: data, Self.segmentKey: segment]
    }

    static func from(fileMetadata: [String: Any]?) -> (manifest: RecordingTransferManifest, segment: Int)? {
        guard let data = fileMetadata?[key] as? Data, let segment = fileMetadata?[segmentKey] as? Int,
              let manifest = try? JSONDecoder().decode(RecordingTransferManifest.self, from: data) else { return nil }
        return (manifest, segment)
    }
}

/// The iPhone's answer once a transfer was verified and saved (or rejected).
struct RecordingTransferReceipt: Codable, Equatable, Sendable {
    var transferID: UUID
    var recordingID: UUID
    var accepted: Bool
    /// The digest the iPhone computed from the received files (equals the manifest's when accepted).
    var audioDigest: Data?
}

enum RecordingTransferError: Error, Equatable {
    case segmentMismatch
    case missingSegments
    case keyUnavailable
    case digestMismatch
    case noAudio
}

enum RecordingDigest {
    struct Result: Equatable, Sendable {
        var digest: Data
        var frames: Int
    }

    /// Decrypts every audio chunk (authenticating it) and hashes the plaintext in order. Throws if a
    /// segment is out of sequence, belongs to another recording, or any chunk fails authentication.
    static func compute(segmentURLs: [URL], recordingID: UUID, key: SymmetricKey) throws -> Result {
        guard !segmentURLs.isEmpty else { throw RecordingTransferError.noAudio }
        var hasher = SHA256()
        var frames = 0
        for (position, url) in segmentURLs.enumerated() {
            let reader = try SegmentReader(url: url)
            guard reader.header.recordingID == recordingID, reader.header.segmentIndex == UInt32(position) else {
                throw RecordingTransferError.segmentMismatch
            }
            let scan = try reader.scan()
            for location in scan.chunks {
                // Every chunk must open with the key (metadata and events too): proof of integrity.
                let plaintext = try reader.open(location, key: key)
                if location.type == .audio { hasher.update(data: plaintext) }
            }
            frames += scan.audioFrames
        }
        return Result(digest: Data(hasher.finalize()), frames: frames)
    }
}

enum RecordingTransfer {
    /// Watch side: the manifest for sending `id` to the iPhone whose library public key is `recipient`.
    static func prepare(id: UUID, store: RecordingStore, keys: RecordingKeys,
                        recipient: P256.KeyAgreement.PublicKey, title: String?) throws -> RecordingTransferManifest {
        let urls = store.segmentURLs(id)
        guard let first = urls.first, let reader = try? SegmentReader(url: first) else { throw RecordingTransferError.noAudio }
        let key = try keys.key(for: id, wrapped: reader.header.wrappedKey)
        let digest = try RecordingDigest.compute(segmentURLs: urls, recordingID: id, key: key)
        guard digest.frames > 0 else { throw RecordingTransferError.noAudio }
        let wrapped = try KeyWrapping.wrap(key, for: recipient, recordingID: id)
        let sealedTitle = try title.map { try AES.GCM.seal(Data($0.utf8), using: key, authenticating: id.bytes).combined }
        return RecordingTransferManifest(transferID: UUID(), recordingID: id, segmentCount: urls.count,
                                         wrappedKey: TransferWrappedKey(wrapped), audioDigest: digest.digest,
                                         audioFrames: digest.frames, sealedTitle: sealedTitle ?? nil)
    }

    struct Verified: @unchecked Sendable {
        var key: SymmetricKey
        var title: String?
        var digest: Data
    }

    /// iPhone side: checks the received files in `segmentURLs` (in order) against the manifest with
    /// the iPhone's private keys. Nothing is accepted unless every check passes.
    static func verify(manifest: RecordingTransferManifest, segmentURLs: [URL],
                       privateKeys: [any KeyAgreementPrivateKey]) throws -> Verified {
        guard segmentURLs.count == manifest.segmentCount else { throw RecordingTransferError.missingSegments }
        var key: SymmetricKey?
        for privateKey in privateKeys {
            if let unwrapped = try? KeyWrapping.unwrap(manifest.wrappedKey.wrappedKey, recordingID: manifest.recordingID,
                                                       using: privateKey) {
                key = unwrapped
                break
            }
        }
        guard let key else { throw RecordingTransferError.keyUnavailable }
        let result = try RecordingDigest.compute(segmentURLs: segmentURLs, recordingID: manifest.recordingID, key: key)
        guard result.digest == manifest.audioDigest, result.frames == manifest.audioFrames else {
            throw RecordingTransferError.digestMismatch
        }
        var title: String?
        if let sealed = manifest.sealedTitle,
           let box = try? AES.GCM.SealedBox(combined: sealed),
           let data = try? AES.GCM.open(box, using: key, authenticating: manifest.recordingID.bytes) {
            title = String(decoding: data, as: UTF8.self)
        }
        return Verified(key: key, title: title, digest: result.digest)
    }
}
