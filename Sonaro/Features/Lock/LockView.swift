import LocalAuthentication
import SwiftUI

/// Shown while the library is locked. Recording stays available below (writing needs only the
/// public key), but nothing about existing recordings is shown.
struct LockView: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 52, weight: .light))
                    .foregroundStyle(.secondary)
                    .symbolEffect(.pulse, isActive: services.lock.isAuthenticating)
                    .accessibilityHidden(true)
                Text("Recordings are locked")
                    .font(.title2.weight(.semibold))
                Text("Your recordings are encrypted. You can still start a new recording below.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
            }
            Button {
                Task { await services.unlock() }
            } label: {
                Text(buttonTitle)
                    .font(.headline)
                    .frame(maxWidth: 260, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(.primary)
            .foregroundStyle(Color(uiColor: .systemBackground))
            .disabled(services.lock.isAuthenticating)
            .padding(.top, 32)
            if let failure = services.lock.lastFailure {
                Text(failure)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 12)
            }
            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
    }

    private var symbol: String {
        switch services.lock.biometry {
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .opticID: "opticid"
        default: "lock.fill"
        }
    }

    private var buttonTitle: LocalizedStringKey {
        switch services.lock.biometry {
        case .faceID: "Unlock with Face ID"
        case .touchID: "Unlock with Touch ID"
        case .opticID: "Unlock with Optic ID"
        default: "Unlock"
        }
    }
}

/// Covers the UI whenever the app is not active, so the app switcher snapshot shows nothing private.
struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.background)
            Image(systemName: "waveform")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(.tertiary)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
