import SwiftUI

/// Shown once, only to people who turned Face ID on in an earlier build: the system confirms it is
/// them one last time so the recording keys can move to the library key that needs no Face ID.
/// Recording stays available below; nothing about existing recordings is shown until then.
struct KeyMigrationView: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(spacing: 14) {
                Image(systemName: "lock.open.rotation")
                    .font(.system(size: 48, weight: .light))
                    .foregroundStyle(.secondary)
                    .symbolEffect(.pulse, isActive: services.access.isAuthenticating)
                    .accessibilityHidden(true)
                Text("Sonaro no longer uses Face ID")
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)
                Text("Confirm once to finish updating your recordings. They stay encrypted on this iPhone.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: 340)
            Button {
                Task { await services.openLibrary(confirmed: true) }
            } label: {
                Text("Continue")
                    .font(.headline)
                    .frame(maxWidth: 260, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(.primary)
            .foregroundStyle(Color(uiColor: .systemBackground))
            .disabled(services.access.isAuthenticating)
            .padding(.top, 32)
            .accessibilityIdentifier("migration-continue")
            if let failure = services.access.lastFailure {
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
}
