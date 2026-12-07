import SwiftUI
import WatchKit

@main
struct SonaroWatchApp: App {
    @Environment(\.scenePhase) private var scenePhase
    private let services = WatchServices.shared

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .onOpenURL { url in
                    // sonaro://record — a complication, the Smart Stack widget or a control opened
                    // Sonaro to record: start at once (no second tap). sonaro://recorder only opens.
                    guard url.scheme == "sonaro", url.host() == "record", !services.engine.state.isActive else { return }
                    services.toggleFromButton()
                }
                .task {
                    await services.library.reload(excluding: services.engine.activeRecordingID)
                }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { services.publishState() }
        }
    }
}

/// Three vertical pages (Digital Crown or swipe): record on the watch, record on the iPhone, the
/// recordings kept on the watch. The watch's own recorder is first: one tap records.
struct WatchRootView: View {
    @State private var page = WatchRootView.initialPage

    /// CI screenshots open a given page (`-SonaroWatchPage 1`); always the recorder in Release.
    private static var initialPage: Int {
        #if DEBUG
        return min(2, max(0, UserDefaults.standard.integer(forKey: "SonaroWatchPage")))
        #else
        return 0
        #endif
    }
    private let services = WatchServices.shared

    var body: some View {
        NavigationStack {
            TabView(selection: $page) {
                WatchRecorderView()
                    .tag(0)
                WatchPhoneView(isVisible: page == 1)
                    .tag(1)
                WatchRecordingsView()
                    .tag(2)
            }
            .tabViewStyle(.verticalPage)
        }
        .overlay(alignment: .top) {
            if let notice = services.notice {
                Text(notice)
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Theme.fill))
                    .transition(.opacity)
                    .task {
                        try? await Task.sleep(for: .seconds(1.6))
                        services.notice = nil
                    }
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .alert(Text("Recording problem"), isPresented: Binding(get: { services.failure != nil },
                                                               set: { if !$0 { services.failure = nil } })) {
            Button("OK", role: .cancel) { services.failure = nil }
        } message: {
            if let failure = services.failure { Text(failure) }
        }
    }
}
