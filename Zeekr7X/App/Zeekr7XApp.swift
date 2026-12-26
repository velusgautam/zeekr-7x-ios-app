import SwiftUI
#if os(iOS)
import BackgroundTasks
#endif
#if os(macOS)
import AppKit
#endif

@main
struct Zeekr7XApp: App {
    @State private var store = VehicleStore()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var systemColorScheme

    private static let tripSyncTaskIdentifier = (Bundle.main.bundleIdentifier ?? "com.nordic.zeekr7x") + ".tripSync"

    #if os(macOS)
    @NSApplicationDelegateAdaptor(MacPreviewAppDelegate.self) private var appDelegate
    #endif

    init() {
        AutomationNotifier.shared.activate()
    }

    var body: some Scene {
        WindowGroup("Zeekr 7X") {
            #if os(macOS)
            RootNavigationView()
                .environment(store)
                .nordicTheme(store.themeMode)
                .preferredColorScheme(store.preferredColorSchemeOverride)
                .frame(width: 393, height: 852)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .onAppear { store.syncSystemColorScheme(systemColorScheme) }
                .onChange(of: systemColorScheme) { _, newScheme in
                    store.syncSystemColorScheme(newScheme)
                }
            #else
            RootNavigationView()
                .environment(store)
                .nordicTheme(store.themeMode)
                .preferredColorScheme(store.preferredColorSchemeOverride)
                .onAppear { store.syncSystemColorScheme(systemColorScheme) }
                .onChange(of: systemColorScheme) { _, newScheme in
                    store.syncSystemColorScheme(newScheme)
                }
            #endif
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .active:
                store.handleScenePhaseActive()
                if !store.isInitialLoading {
                    store.refreshStatusIfStale(minInterval: 20)
                }
            case .background:
                #if os(iOS)
                scheduleNextTripSyncIfNeeded()
                #endif
            default:
                break
            }
        }
        #if os(iOS)
        .backgroundTask(.appRefresh(Self.tripSyncTaskIdentifier)) {
            await store.handleScenePhaseActive()
            await store.runBackgroundTripSync()
            await scheduleNextTripSyncFromBackground()
        }
        #endif
        #if os(macOS)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        #endif
    }

    #if os(iOS)
    @MainActor
    private func scheduleNextTripSyncIfNeeded() {
        guard store.hasPendingFutureTrips else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.tripSyncTaskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 4 * 3600)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            store.appendDiagnostic(
                APIDiagnosticEntry(
                    method: "BG",
                    path: Self.tripSyncTaskIdentifier,
                    statusCode: nil,
                    durationMs: 0,
                    isSuccess: false,
                    summary: "Failed to schedule background trip sync: \(error.localizedDescription)",
                    responsePreview: ""
                )
            )
        }
    }

    private func scheduleNextTripSyncFromBackground() async {
        await MainActor.run {
            scheduleNextTripSyncIfNeeded()
        }
    }
    #endif
}

#if os(macOS)
final class MacPreviewAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        DispatchQueue.main.async {
            if let window = NSApp.windows.first {
                window.title = "Zeekr 7X · Nordic Preview"
                window.isMovableByWindowBackground = true
                window.center()
                window.makeKeyAndOrderFront(nil)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
#endif
