import Foundation
import LocalAuthentication
import Observation

/// Opens the recording library. Sonaro has no app lock (removed in 1.0 (9)): the library opens at
/// launch without a prompt, and recordings stay encrypted at rest with the library key in the Secure
/// Enclave (see SECURITY.md).
///
/// The only prompt left is a one-time step for people who turned Face ID on in an earlier build:
/// their library key needs Face ID / passcode for every use, so the system must authenticate once
/// to move the recording keys to the key that needs none. Nothing is bypassed and nothing is
/// deleted before the move has succeeded (see `AppServices.migrateLibraryKeys`).
@MainActor
@Observable
final class LibraryAccess {
    private(set) var isOpen = false
    private(set) var isAuthenticating = false
    private(set) var lastFailure: String?
    @ObservationIgnored private(set) var context: LAContext?
    /// The context has passed Face ID / passcode (only during the one-time migration).
    @ObservationIgnored private(set) var contextIsAuthenticated = false

    /// Opens the library. `authenticate` is true only while a key from the earlier Face ID setting
    /// still exists; then the system asks once (Face ID, Touch ID or passcode).
    func open(authenticate: Bool) async {
        guard !isOpen, !isAuthenticating else { return }
        guard authenticate else {
            context = LAContext()
            contextIsAuthenticated = false
            isOpen = true
            lastFailure = nil
            return
        }
        if let ctx = await authenticateOnce() {
            context = ctx
            contextIsAuthenticated = true
            isOpen = true
        }
    }

    /// After the one-time move: later key uses need no authentication, so a plain context replaces
    /// the authenticated one.
    func finishMigration() {
        context?.invalidate()
        context = LAContext()
        contextIsAuthenticated = false
    }

    private func authenticateOnce() async -> LAContext? {
        isAuthenticating = true
        defer { isAuthenticating = false }
        let ctx = LAContext()
        if DebugSeed.skipsAuthentication {
            // Debug Simulator UI tests only: the Simulator has nothing to authenticate against.
            return ctx
        }
        do {
            if try await ctx.evaluatePolicy(.deviceOwnerAuthentication,
                                            localizedReason: String(localized: "Confirm once to finish updating your recordings")) {
                lastFailure = nil
                return ctx
            }
        } catch let error as LAError where error.code == .userCancel || error.code == .appCancel || error.code == .systemCancel {
            lastFailure = nil
        } catch {
            lastFailure = String(localized: "That didn’t work. Try again.")
        }
        return nil
    }
}
