import Foundation
import LocalAuthentication
import Observation

/// Gate in front of the recording library. Authentication produces the `LAContext` that the
/// Secure Enclave key needs to unwrap recording keys — the lock is enforced cryptographically,
/// not only visually.
@MainActor
@Observable
final class AppLock {
    enum Availability: Equatable {
        case biometricsOrPasscode
        /// No passcode on the device: data protection and app lock cannot be enforced.
        case noPasscode
    }

    private(set) var isUnlocked = false
    private(set) var isAuthenticating = false
    private(set) var availability: Availability = .biometricsOrPasscode
    private(set) var lastFailure: String?
    /// Face ID, Touch ID, Optic ID, or none (passcode only).
    private(set) var biometry: LABiometryType = .none
    @ObservationIgnored private(set) var context: LAContext?

    init() {
        refreshAvailability()
    }

    func refreshAvailability() {
        var error: NSError?
        let probe = LAContext()
        let ok = probe.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
        biometry = probe.biometryType
        if !ok, let code = error.map({ LAError.Code(rawValue: $0.code) }), code == .passcodeNotSet {
            availability = .noPasscode
        } else {
            availability = .biometricsOrPasscode
        }
    }

    func unlock() async {
        guard !isUnlocked, !isAuthenticating else { return }
        refreshAvailability()
        isAuthenticating = true
        defer { isAuthenticating = false }

        let ctx = LAContext()
        ctx.touchIDAuthenticationAllowableReuseDuration = 10
        if availability == .noPasscode || DebugSeed.skipsAuthentication {
            // Nothing to authenticate against; the library key was created without user presence.
            context = ctx
            isUnlocked = true
            return
        }
        do {
            let ok = try await ctx.evaluatePolicy(.deviceOwnerAuthentication,
                                                  localizedReason: String(localized: "Unlock your recordings"))
            if ok {
                context = ctx
                isUnlocked = true
                lastFailure = nil
            }
        } catch let error as LAError where error.code == .userCancel || error.code == .appCancel || error.code == .systemCancel {
            lastFailure = nil
        } catch {
            lastFailure = String(localized: "Authentication failed. Try again.")
        }
    }

    func lock() {
        context?.invalidate()
        context = nil
        isUnlocked = false
    }
}
