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

struct RootView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.scenePhase) private var scenePhase
    @State private var returningFromBackground = false

    var body: some View {
        NavigationStack {
            Group {
                if services.lock.isUnlocked {
                    RecordingsListView()
                } else {
                    LockView()
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                RecorderPanel()
            }
        }
        .overlay {
            if scenePhase != .active {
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
