import CryptoKit
import Foundation
import LocalAuthentication
import Security

enum KeyStoreError: Error {
    case keychain(OSStatus)
    case accessControlUnavailable
    case inconsistentKeyState
    case corruptKey
    /// Face ID / passcode protection needs a device passcode.
    case passcodeRequired
}

/// Which library key pair. Each lives under its own keychain accounts, so switching modes never
/// overwrites a key that recordings may still need until the switch has finished (see `LibraryKeySwitch`).
enum LibraryKeySlot: String, CaseIterable, Sendable {
    /// Key created by builds before Face ID became optional: Secure Enclave with user presence
    /// (or without, on a device that had no passcode). Read once to migrate, then removed.
    case legacy
    /// The library key (the only one since 1.0 (9)): Secure Enclave key usable whenever the iPhone
    /// is unlocked, without a prompt.
    case open
    /// Face ID on, in builds 1.0 (4)–1.0 (8): Secure Enclave key that needs Face ID / Touch ID /
    /// passcode for every use. Never created by the app any more; read once (one authentication)
    /// to move its recordings to `open`, then removed.
    case protected
}

/// Owns the library key pairs. The public half (usable while the phone is locked) lets the engine
/// wrap new recording keys; the private half lives in the Secure Enclave on device.
/// Encryption never depends on the mode: only whether using the private key needs authentication.
final class LibraryKeyStore: @unchecked Sendable {
    private let service: String
    private let activeAccount = "library.active"
    private let lock = NSLock()
    private var cachedPublicKey: P256.KeyAgreement.PublicKey?

    private let allowsSecureEnclave: Bool

    /// `secureEnclave: false` is for unit tests and Debug Simulator UI tests only: they exercise the
    /// slot and keyring logic with software keys, because a Simulator without a passcode cannot
    /// create a Secure Enclave key that needs user presence. The app always passes `true` in Release.
    init(service: String = "com.sonaro.recorder.keys", secureEnclave: Bool = true) {
        self.service = service
        self.allowsSecureEnclave = secureEnclave
    }

    /// True on devices (and on Apple-silicon Simulators); false for test stores.
    var usesSecureEnclave: Bool { allowsSecureEnclave && SecureEnclave.isAvailable }

    // MARK: - Slots

    private func privateAccount(_ slot: LibraryKeySlot) -> String {
        slot == .legacy ? "library.private" : "library.\(slot.rawValue).private"
    }

    private func publicAccount(_ slot: LibraryKeySlot) -> String {
        slot == .legacy ? "library.public" : "library.\(slot.rawValue).public"
    }

    private let legacyFlagsAccount = "library.flags"

    /// The slot new recordings are wrapped to. `nil` before the first recording or organisation.
    func activeSlot() -> LibraryKeySlot? {
        lock.lock(); defer { lock.unlock() }
        return try? unlockedActiveSlot()
    }

    /// Throws on keychain errors (for example before the first unlock after a restart), so a
    /// temporary failure is never mistaken for "no key yet".
    private func unlockedActiveSlot() throws -> LibraryKeySlot? {
        if let data = try read(account: activeAccount), let name = String(data: data, encoding: .utf8),
           let slot = LibraryKeySlot(rawValue: name), try slotExists(slot) {
            return slot
        }
        // Installs from before optional Face ID have only the legacy key and no marker.
        return try slotExists(.legacy) ? .legacy : nil
    }

    /// Checked through the public half: it stays readable while the iPhone is locked (a widget or the
    /// Action Button can start a recording then), unlike the private half.
    private func slotExists(_ slot: LibraryKeySlot) throws -> Bool {
        try read(account: publicAccount(slot)) != nil
    }

    func exists(_ slot: LibraryKeySlot) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return (try? slotExists(slot)) ?? false
    }

    func existingSlots() -> [LibraryKeySlot] {
        LibraryKeySlot.allCases.filter(exists)
    }

    /// Whether using this slot's private key needs authentication.
    func requiresUserPresence(_ slot: LibraryKeySlot) -> Bool {
        switch slot {
        case .open: return false
        case .protected: return true
        case .legacy: return ((try? read(account: legacyFlagsAccount)) ?? nil)?.first != 0
        }
    }

    /// Whether opening the library needs authentication right now (Face ID on, or the legacy key).
    var activeRequiresUserPresence: Bool {
        guard let slot = activeSlot() else { return false }
        return requiresUserPresence(slot)
    }

    // MARK: - Keys

    /// Returns the active public key, creating an `open` key pair on first use (Face ID is off by default).
    func publicKey() throws -> P256.KeyAgreement.PublicKey {
        lock.lock(); defer { lock.unlock() }
        if let cachedPublicKey { return cachedPublicKey }
        if let slot = try unlockedActiveSlot() {
            let key = try readPublicKey(slot)
            cachedPublicKey = key
            return key
        }
        let key = try unlockedCreate(.open)
        try writeActive(.open)
        cachedPublicKey = key
        return key
    }

    func publicKey(_ slot: LibraryKeySlot) throws -> P256.KeyAgreement.PublicKey {
        lock.lock(); defer { lock.unlock() }
        return try readPublicKey(slot)
    }

    private func readPublicKey(_ slot: LibraryKeySlot) throws -> P256.KeyAgreement.PublicKey {
        guard let data = try read(account: publicAccount(slot)) else { throw KeyStoreError.inconsistentKeyState }
        guard let key = try? P256.KeyAgreement.PublicKey(x963Representation: data) else { throw KeyStoreError.corruptKey }
        return key
    }

    /// Loads the active private key. On device it is bound to `context`; for a slot that needs user
    /// presence the context must already be authenticated (otherwise the system prompts on first use).
    func privateKey(context: LAContext) throws -> any KeyAgreementPrivateKey {
        guard let slot = activeSlot() else { throw KeyStoreError.inconsistentKeyState }
        return try privateKey(slot, context: context)
    }

    func privateKey(_ slot: LibraryKeySlot, context: LAContext) throws -> any KeyAgreementPrivateKey {
        guard let data = try read(account: privateAccount(slot)) else { throw KeyStoreError.inconsistentKeyState }
        if usesSecureEnclave {
            return try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: data, authenticationContext: context)
        }
        return try P256.KeyAgreement.PrivateKey(rawRepresentation: data)
    }

    /// Every private key that can be used now without showing a prompt: the active one (with the
    /// caller's context) plus inactive keys that need no authentication. Active first.
    func availablePrivateKeys(context: LAContext, contextIsAuthenticated: Bool) -> [(LibraryKeySlot, any KeyAgreementPrivateKey)] {
        let active = activeSlot()
        var result: [(LibraryKeySlot, any KeyAgreementPrivateKey)] = []
        let ordered = (active.map { [$0] } ?? []) + LibraryKeySlot.allCases.filter { $0 != active }
        for slot in ordered where exists(slot) {
            guard slot == active || contextIsAuthenticated || !requiresUserPresence(slot) else { continue }
            if let key = try? privateKey(slot, context: context) { result.append((slot, key)) }
        }
        return result
    }

    /// Creates a key pair in `slot`, replacing an unfinished one left by an interrupted switch.
    func create(_ slot: LibraryKeySlot) throws -> P256.KeyAgreement.PublicKey {
        precondition(slot != .legacy, "the legacy slot is never created again")
        lock.lock(); defer { lock.unlock() }
        return try unlockedCreate(slot)
    }

    /// Makes `slot` the one new recordings and the index are sealed to.
    func activate(_ slot: LibraryKeySlot) throws {
        lock.lock(); defer { lock.unlock() }
        try writeActive(slot)
        cachedPublicKey = nil
    }

    /// Deletes a key pair. Only after every recording it could open is in the keyring.
    func delete(_ slot: LibraryKeySlot) {
        lock.lock(); defer { lock.unlock() }
        remove(account: privateAccount(slot))
        remove(account: publicAccount(slot))
        if slot == .legacy { remove(account: legacyFlagsAccount) }
        cachedPublicKey = nil
    }

    #if DEBUG
    /// Tests only: recreates the key layout of builds before optional Face ID (legacy accounts, no
    /// active marker) to exercise the migration.
    func createLegacyForTesting(userPresence: Bool) throws -> P256.KeyAgreement.PublicKey {
        lock.lock(); defer { lock.unlock() }
        let key = P256.KeyAgreement.PrivateKey()
        try store(key.rawRepresentation, account: privateAccount(.legacy), accessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly)
        try store(key.publicKey.x963Representation, account: publicAccount(.legacy), accessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
        try store(Data([userPresence ? 1 : 0]), account: legacyFlagsAccount, accessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
        return key.publicKey
    }

    /// Tests only: removes everything this store wrote.
    func removeAllForTesting() {
        for slot in LibraryKeySlot.allCases { delete(slot) }
        lock.lock(); defer { lock.unlock() }
        remove(account: activeAccount)
        cachedPublicKey = nil
    }
    #endif

    private func writeActive(_ slot: LibraryKeySlot) throws {
        remove(account: activeAccount)
        try store(Data(slot.rawValue.utf8), account: activeAccount, accessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
    }

    private func unlockedCreate(_ slot: LibraryKeySlot) throws -> P256.KeyAgreement.PublicKey {
        let userPresence = slot == .protected
        let privateData: Data
        let publicKey: P256.KeyAgreement.PublicKey

        if usesSecureEnclave {
            let key: SecureEnclave.P256.KeyAgreement.PrivateKey
            do {
                key = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: accessControl(userPresence: userPresence))
            } catch {
                // User presence cannot be enforced without a device passcode.
                if userPresence { throw KeyStoreError.passcodeRequired }
                throw error
            }
            privateData = key.dataRepresentation
            publicKey = key.publicKey
        } else {
            let key = P256.KeyAgreement.PrivateKey()
            privateData = key.rawRepresentation
            publicKey = key.publicKey
        }

        remove(account: privateAccount(slot))
        remove(account: publicAccount(slot))
        try store(privateData, account: privateAccount(slot), accessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly)
        try store(publicKey.x963Representation, account: publicAccount(slot), accessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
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

    private func remove(account: String) {
        SecItemDelete(baseQuery(account: account) as CFDictionary)
    }
}
