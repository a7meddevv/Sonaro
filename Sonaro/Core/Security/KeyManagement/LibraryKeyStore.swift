import CryptoKit
import Foundation
import LocalAuthentication
import Security

enum KeyStoreError: Error {
    case keychain(OSStatus)
    case accessControlUnavailable
    case inconsistentKeyState
    case corruptKey
}

/// Owns the library key pair. The public half (usable while the phone is locked) lets the engine
/// wrap new recording keys; the private half lives in the Secure Enclave and requires user presence.
final class LibraryKeyStore: @unchecked Sendable {
    private let service: String
    private let privateAccount = "library.private"
    private let publicAccount = "library.public"
    private let flagsAccount = "library.flags"
    private let lock = NSLock()
    private var cachedPublicKey: P256.KeyAgreement.PublicKey?

    init(service: String = "com.sonaro.recorder.keys") {
        self.service = service
    }

    /// True on devices; false in the Simulator (development fallback, see SECURITY.md).
    var usesSecureEnclave: Bool { SecureEnclave.isAvailable }

    /// True if the key was created on a device without a passcode (no user-presence protection).
    var isProtectedByUserPresence: Bool {
        (try? read(account: flagsAccount)).flatMap { $0.first } != 0
    }

    /// Returns the library public key, creating the key pair on first use.
    func publicKey() throws -> P256.KeyAgreement.PublicKey {
        lock.lock(); defer { lock.unlock() }
        if let cachedPublicKey { return cachedPublicKey }
        if let data = try read(account: publicAccount) {
            guard let key = try? P256.KeyAgreement.PublicKey(x963Representation: data) else { throw KeyStoreError.corruptKey }
            cachedPublicKey = key
            return key
        }
        // A private key without its public half would orphan existing recordings; never regenerate silently.
        if try read(account: privateAccount) != nil { throw KeyStoreError.inconsistentKeyState }
        let key = try createKeyPair()
        cachedPublicKey = key
        return key
    }

    /// Loads the private key. On device this is bound to `context`, which must already be authenticated
    /// (otherwise the system prompts for Face ID / passcode when the key is used).
    func privateKey(context: LAContext) throws -> any KeyAgreementPrivateKey {
        guard let data = try read(account: privateAccount) else { throw KeyStoreError.inconsistentKeyState }
        if usesSecureEnclave {
            return try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: data, authenticationContext: context)
        }
        return try P256.KeyAgreement.PrivateKey(rawRepresentation: data)
    }

    // MARK: - Creation

    private func createKeyPair() throws -> P256.KeyAgreement.PublicKey {
        let privateData: Data
        let publicKey: P256.KeyAgreement.PublicKey
        var userPresence = true

        if usesSecureEnclave {
            let key: SecureEnclave.P256.KeyAgreement.PrivateKey
            if let strict = try? SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: accessControl(userPresence: true)) {
                key = strict
            } else {
                // Device without a passcode: user presence cannot be enforced. The UI warns about this.
                key = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: accessControl(userPresence: false))
                userPresence = false
            }
            privateData = key.dataRepresentation
            publicKey = key.publicKey
        } else {
            let key = P256.KeyAgreement.PrivateKey()
            privateData = key.rawRepresentation
            publicKey = key.publicKey
        }

        try store(privateData, account: privateAccount, accessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly)
        try store(publicKey.x963Representation, account: publicAccount, accessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
        try store(Data([userPresence ? 1 : 0]), account: flagsAccount, accessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
        return publicKey
    }

    private func accessControl(userPresence: Bool) throws -> SecAccessControl {
        var flags: SecAccessControlCreateFlags = [.privateKeyUsage]
        if userPresence { flags.insert(.userPresence) }
        var error: Unmanaged<CFError>?
        guard let control = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, flags, &error) else {
            throw KeyStoreError.accessControlUnavailable
        }
        return control
    }

    // MARK: - Keychain

    private func baseQuery(account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: kCFBooleanFalse as Any]
    }

    private func read(account: String) throws -> Data? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess: return result as? Data
        case errSecItemNotFound: return nil
        default: throw KeyStoreError.keychain(status)
        }
    }

    private func store(_ data: Data, account: String, accessible: CFString) throws {
        var query = baseQuery(account: account)
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = accessible
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeyStoreError.keychain(status) }
    }
}
