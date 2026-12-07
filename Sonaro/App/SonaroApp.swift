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

/// Recordings list on top (each recording plays inline in it), the recorder within thumb reach at
/// the bottom. The recorder sits outside the navigation stack, so moving between screens never
/// touches a recording.
struct RootView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.scenePhase) private var scenePhase
    @State private var path: [Route] = []
    @State private var keyboard = KeyboardObserver()

    var body: some View {
        Group {
            if services.access.isOpen {
                NavigationStack(path: $path) {
                    RecordingsListView(scope: .all)
                        .navigationDestination(for: Route.self) { route in
                            switch route {
                            case .scope(let scope):
                                RecordingsListView(scope: scope)
                            }
                        }
                }
                .libraryStatusAlerts(services.library)
            } else if services.needsKeyMigration {
                KeyMigrationView()
            } else {
                // The library opens on its own in a moment; nothing to ask.
                Theme.background.ignoresSafeArea()
            }
        }
        .recorderDockBar {
            RecorderDock(visibility: dockVisibility)
        }
        .recordingSharing()
        .preferredColorScheme(DebugSeed.forcedColorScheme) // nil (system) outside UI tests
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
                // An active recording continues in the background.
                services.didEnterBackground()
            case .active:
                Task { await services.didBecomeActive() }
            default:
                break
            }
        }
        .onOpenURL { url in
            // sonaro://record — from widgets and the Record control when iOS needs the app open to
            // start (first microphone prompt, Live Activities off, or the control ran outside the
            // app), and from Lock Screen accessories. Starting a recording never waits for anything.
            guard url.scheme == "sonaro", url.host() == "record" else { return }
            QuickActions.startRecording(command: "WidgetLink")
        }
        .task {
            await services.openLibrary()
        }
    }

    /// Where the bottom recorder shows (one rule, by screen, not a visual trick):
    /// - while the keyboard is up: nothing (it never rides above the keyboard; an active recording
    ///   keeps running and comes back when the keyboard goes);
    /// - an active recording: its panel on every screen, so it can always be stopped;
    /// - idle: the record button only on the main Recordings list (whose folders are inline), not in
    ///   a folder, Favorites or Recently Deleted.
    private var dockVisibility: RecorderDock.Visibility {
        if keyboard.isVisible { return .hidden }
        let onHome = !services.access.isOpen || path.isEmpty
        return onHome ? .full : .activeOnly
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

private extension View {
    /// The recorder dock at the bottom. iOS 26+: a safe-area bar, so lists scrolling under it get the
    /// system edge effect instead of rows showing through the record button (1.0 (11)). Earlier
    /// iOS: the same inset without the effect. Layout only; the engine never depends on it.
    @ViewBuilder
    func recorderDockBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        if #available(iOS 26.0, *) {
            safeAreaBar(edge: .bottom, spacing: 0, content: bar)
        } else {
            safeAreaInset(edge: .bottom, spacing: 0, content: bar)
        }
    }
}
