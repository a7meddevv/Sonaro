import SwiftUI
import UIKit

@main
struct SonaroApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var services = AppServices.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(services)
        }
    }
}

/// Recordings list on top (each recording plays inline in it), the recorder always within thumb reach
/// at the bottom. The recorder sits outside the navigation stack, so moving between screens never
/// touches a recording.
struct RootView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.scenePhase) private var scenePhase
    @State private var path: [Route] = []

    var body: some View {
        Group {
            if services.lock.isUnlocked {
                NavigationStack(path: $path) {
                    RecordingsListView(scope: .all)
                        .navigationDestination(for: Route.self) { route in
                            switch route {
                            case .library:
                                LibraryHomeView()
                            case .scope(let scope):
                                RecordingsListView(scope: scope)
                            }
                        }
                }
                .libraryStatusAlerts(services.library)
            } else if services.libraryNeedsAuthentication {
                LockView()
            } else {
                // Face ID off: the library opens on its own in a moment; nothing to ask.
                Color(uiColor: .systemGroupedBackground).ignoresSafeArea()
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Recently Deleted has no record button (an active recording stays visible and controllable).
            RecorderDock(showsIdleButton: !(services.lock.isUnlocked && path.last == .scope(.recentlyDeleted)))
        }
        .recordingSharing()
        .preferredColorScheme(DebugSeed.forcedColorScheme) // nil (system) outside UI tests
        .overlay {
            // With Face ID on, the app switcher snapshot shows nothing private.
            if scenePhase != .active && services.faceIDEnabled && !DebugSeed.isActive {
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
            // Locking drops everything that revealed a recording.
            if !unlocked { path = [] }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                // An active recording continues in the background.
                services.didEnterBackground()
            case .active:
                Task { await services.didBecomeActive() }
            default:
                break
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
            services.deviceDidLock()
        }
        .onOpenURL { url in
            // sonaro://record — from widgets when iOS needs the app open to start (first microphone
            // prompt, or Live Activities off), and from Lock Screen accessories. Starting a recording
            // reveals nothing, so it never waits for authentication.
            guard url.scheme == "sonaro", url.host() == "record" else { return }
            QuickActions.startRecording(command: "WidgetLink")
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

/// Home Screen Quick Action "Record" (touch and hold the app icon) and the `sonaro://record` link.
@MainActor
enum QuickActions {
    static let recordType = "com.sonaro.recorder.record"

    static func handle(_ item: UIApplicationShortcutItem) -> Bool {
        guard item.type == recordType else { return false }
        startRecording(command: "QuickAction")
        return true
    }

    static func startRecording(command: String) {
        let services = AppServices.shared
        RecordingDiagnostics.record(.openedToRecord, command: command,
                                    appState: UIApplication.shared.applicationState == .active ? "foreground" : "background")
        guard !services.engine.state.isActive else {
            RecordingDiagnostics.record(.alreadyActive, command: command)
            return
        }
        Task { await services.startRecording(command: command) }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let item = options.shortcutItem {
            MainActor.assumeIsolated { _ = QuickActions.handle(item) }
        }
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        let handled = MainActor.assumeIsolated { QuickActions.handle(shortcutItem) }
        completionHandler(handled)
    }
}
