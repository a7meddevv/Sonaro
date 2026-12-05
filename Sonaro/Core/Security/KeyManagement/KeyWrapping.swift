import CryptoKit
import Foundation

/// A P-256 key-agreement private key — Secure Enclave on device, software in tests/simulator.
protocol KeyAgreementPrivateKey {
    var publicKey: P256.KeyAgreement.PublicKey { get }
    func sharedSecretFromKeyAgreement(with publicKeyShare: P256.KeyAgreement.PublicKey) throws -> SharedSecret
}

extension P256.KeyAgreement.PrivateKey: KeyAgreementPrivateKey {}
extension SecureEnclave.P256.KeyAgreement.PrivateKey: KeyAgreementPrivateKey {}

enum KeyWrappingError: Error {
    case invalidEphemeralKey
    case unwrapFailed
}

/// Wraps per-recording keys to the library public key:
/// ECDH(ephemeral, recipient) → HKDF-SHA256 → AES-256-GCM. Writing needs only the public key.
enum KeyWrapping {
    private static let info = Data("Sonaro recording key wrap v1".utf8)

    static func wrap(_ key: SymmetricKey, for recipient: P256.KeyAgreement.PublicKey, recordingID: UUID) throws -> WrappedKey {
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let shared = try ephemeral.sharedSecretFromKeyAgreement(with: recipient)
        let kek = deriveKEK(shared, ephemeral: ephemeral.publicKey.x963Representation,
                            recipient: recipient.x963Representation, recordingID: recordingID)
        let raw = key.withUnsafeBytes { Data($0) }
        let box = try AES.GCM.seal(raw, using: kek, authenticating: recordingID.bytes)
        guard let combined = box.combined else { throw KeyWrappingError.unwrapFailed }
        return WrappedKey(ephemeralPublicKey: ephemeral.publicKey.x963Representation, sealedKey: combined)
    }

    static func unwrap(_ wrapped: WrappedKey, recordingID: UUID, using privateKey: any KeyAgreementPrivateKey) throws -> SymmetricKey {
        let ephemeral: P256.KeyAgreement.PublicKey
        do {
            ephemeral = try P256.KeyAgreement.PublicKey(x963Representation: wrapped.ephemeralPublicKey)
        } catch {
            throw KeyWrappingError.invalidEphemeralKey
        }
        let shared = try privateKey.sharedSecretFromKeyAgreement(with: ephemeral)
        let kek = deriveKEK(shared, ephemeral: wrapped.ephemeralPublicKey,
                            recipient: privateKey.publicKey.x963Representation, recordingID: recordingID)
        do {
            let box = try AES.GCM.SealedBox(combined: wrapped.sealedKey)
            let raw = try AES.GCM.open(box, using: kek, authenticating: recordingID.bytes)
            return SymmetricKey(data: raw)
        } catch {
            throw KeyWrappingError.unwrapFailed
        }
    }

    private static func deriveKEK(_ shared: SharedSecret, ephemeral: Data, recipient: Data, recordingID: UUID) -> SymmetricKey {
        shared.hkdfDerivedSymmetricKey(using: SHA256.self,
                                       salt: ephemeral + recipient,
                                       sharedInfo: info + recordingID.bytes,
                                       outputByteCount: 32)
    }
}
