import SwiftUI

/// Shown while the library is locked. Recording controls stay available below (writing needs only
/// the public key), but nothing about existing recordings is shown.
struct LockView: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "lock.fill")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("Recordings are locked")
                .font(.title3.weight(.semibold))
            Button {
                Task { await services.unlock() }
            } label: {
                Text("Unlock")
                    .font(.headline)
                    .frame(minWidth: 160, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .tint(.primary)
            .foregroundStyle(Color(uiColor: .systemBackground))
            .disabled(services.lock.isAuthenticating)
            if let failure = services.lock.lastFailure {
                Text(failure)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding()
    }
}

/// Covers the UI whenever the app is not active, so the app switcher snapshot shows nothing private.
struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.background)
            Image(systemName: "waveform")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(.secondary)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
