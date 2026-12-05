import Foundation
import LocalAuthentication
import Observation

/// Gate in front of the recording library.
///
/// With Face ID off (the default) the library opens without a prompt: the library key needs no
/// authentication, and recordings stay encrypted at rest. With Face ID on, authentication produces
/// the `LAContext` that the Secure Enclave key needs before it will open any recording key — the
/// lock is enforced cryptographically, not only visually.
@MainActor
@Observable
final class AppLock {
    enum Availability: Equatable {
        case biometricsOrPasscode
        /// No passcode on the device: Face ID protection cannot be turned on.
        case noPasscode
    }

    private(set) var isUnlocked = false
    private(set) var isAuthenticating = false
    private(set) var availability: Availability = .biometricsOrPasscode
    private(set) var lastFailure: String?
    /// Face ID, Touch ID, Optic ID, or none (passcode only).
    private(set) var biometry: LABiometryType = .none
    @ObservationIgnored private(set) var context: LAContext?
    /// The context has passed Face ID / passcode (keys that need user presence open without a prompt).
    @ObservationIgnored private(set) var contextIsAuthenticated = false

    init() {
        refreshAvailability()
    }

    func refreshAvailability() {
        var error: NSError?
        let probe = LAContext()
        let ok = probe.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
        biometry = probe.biometryType
        if DebugSeed.skipsAuthentication {
            // Debug Simulator UI tests only: behave like a device with a passcode.
            availability = .biometricsOrPasscode
        } else if !ok, let code = error.map({ LAError.Code(rawValue: $0.code) }), code == .passcodeNotSet {
            availability = .noPasscode
        } else {
            availability = .biometricsOrPasscode
        }
    }

    /// Opens the library. Prompts only when `requiresAuthentication` (Face ID on).
    func unlock(requiresAuthentication: Bool) async {
        guard !isUnlocked, !isAuthenticating else { return }
        guard requiresAuthentication else {
            context = LAContext()
            contextIsAuthenticated = false
            isUnlocked = true
            lastFailure = nil
            return
        }
        if let ctx = await authenticate(reason: String(localized: "Unlock your recordings")) {
            context = ctx
            contextIsAuthenticated = true
            isUnlocked = true
        }
    }

    /// Asks for Face ID / Touch ID / passcode. Returns the authenticated context, or nil if the
    /// user cancelled or failed (then `lastFailure` says why, except for a cancel).
    func authenticate(reason: String) async -> LAContext? {
        guard !isAuthenticating else { return nil }
        refreshAvailability()
        isAuthenticating = true
        defer { isAuthenticating = false }

        let ctx = LAContext()
        ctx.touchIDAuthenticationAllowableReuseDuration = 10
        if DebugSeed.skipsAuthentication {
            // Debug Simulator UI tests only: the Simulator has nothing to authenticate against.
            return ctx
        }
        do {
            if try await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) {
                lastFailure = nil
                return ctx
            }
        } catch let error as LAError where error.code == .userCancel || error.code == .appCancel || error.code == .systemCancel {
            lastFailure = nil
        } catch {
            lastFailure = String(localized: "Authentication failed. Try again.")
        }
        return nil
    }

    /// Uses a context that was just authenticated (after turning Face ID on) for this session.
    func adopt(_ ctx: LAContext, authenticated: Bool) {
        context?.invalidate()
        context = ctx
        contextIsAuthenticated = authenticated
        isUnlocked = true
    }

    func lock() {
        context?.invalidate()
        context = nil
        contextIsAuthenticated = false
        isUnlocked = false
    }
}
