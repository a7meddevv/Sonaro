import SwiftUI

@main
struct SonaroApp: App {
    @State private var services = AppServices.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(services)
        }
    }
}

/// Library navigation on top, the recorder always within thumb reach at the bottom. The recorder
/// sits outside the navigation stack, so moving between screens never touches a recording.
struct RootView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.scenePhase) private var scenePhase
    @State private var returningFromBackground = false
    /// Opens on All Recordings, one tap back to folders and collections.
    @State private var path: [Route] = [.scope(.all)]

    var body: some View {
        Group {
            if services.lock.isUnlocked {
                NavigationStack(path: $path) {
                    LibraryHomeView()
                        .navigationDestination(for: Route.self) { route in
                            switch route {
                            case .scope(let scope):
                                RecordingsListView(scope: scope)
                            case .recording(let id):
                                RecordingDetailView(recordingID: id)
                            }
                        }
                }
            } else {
                LockView()
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            RecorderDock()
        }
        .preferredColorScheme(DebugSeed.forcedColorScheme) // nil (system) outside UI tests
        .overlay {
            if scenePhase != .active && !DebugSeed.isActive {
                PrivacyCover()
            }
        }
        .alert("Recording problem", isPresented: failureBinding) {
            Button("OK", role: .cancel) { services.engine.acknowledgeFailure() }
        } message: {
            if case .failed(let failure) = services.engine.state {
                Text(failure.message)
            }
        }
        .onChange(of: services.lock.isUnlocked) { _, unlocked in
            // Locking drops everything that revealed a recording; unlocking starts at the library.
            if !unlocked { path = [.scope(.all)] }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                // Lock the library; an active recording continues in the background.
                services.lockNow()
                returningFromBackground = true
            case .active:
                services.lock.refreshAvailability()
                // Only prompt when returning from the background; the Face ID sheet itself makes the
                // scene inactive, and re-prompting after a cancel would loop.
                if returningFromBackground {
                    returningFromBackground = false
                    Task { await services.unlock() }
                }
            default:
                break
            }
        }
        .onOpenURL { url in
            // sonaro://record — from lock-screen widgets (which open the app rather than run intents).
            // Starting a recording reveals nothing, so it does not wait for authentication.
            guard url.scheme == "sonaro", url.host() == "record", !services.engine.state.isActive else { return }
            Task { await services.startRecording() }
        }
        .task {
            guard !DebugSeed.startsLocked else { return }
            await services.unlock()
        }
    }

    private var failureBinding: Binding<Bool> {
        Binding(get: {
            if case .failed = services.engine.state { return true }
            return false
        }, set: { presented in
            if !presented { services.engine.acknowledgeFailure() }
        })
    }
}
