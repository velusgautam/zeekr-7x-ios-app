import SwiftUI
#if os(iOS)
import BackgroundTasks
import UIKit
#endif
#if os(macOS)
import AppKit
#endif

@main
struct Zeekr7XApp: App {
    @State private var store = VehicleStore()
    @Environment(\.scenePhase) private var scenePhase

    private static let tripSyncTaskIdentifier = (Bundle.main.bundleIdentifier ?? "com.nordic.zeekr7x") + ".tripSync"

    #if os(macOS)
    @NSApplicationDelegateAdaptor(MacPreviewAppDelegate.self) private var appDelegate
    #endif

    init() {
        AutomationNotifier.shared.activate()
    }

    var body: some Scene {
        WindowGroup("Zeekr 7X") {
            NordicAppRootView(store: store)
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

private struct NordicAppRootView: View {
    let store: VehicleStore
    #if os(macOS)
    @Environment(\.colorScheme) private var envColorScheme
    #endif

    var body: some View {
        #if os(macOS)
        RootNavigationView()
            .environment(store)
            .nordicTheme(store.themeMode)
            .preferredColorScheme(store.preferredColorSchemeOverride)
            .frame(width: 393, height: 852)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .onAppear { store.syncSystemColorScheme(envColorScheme) }
            .onChange(of: envColorScheme) { _, newScheme in
                store.syncSystemColorScheme(newScheme)
            }
        #else
        RootNavigationView()
            .environment(store)
            .nordicTheme(store.themeMode)
            .background(
                IOSSystemAppearanceBridge(overrideScheme: store.preferredColorSchemeOverride) { scheme in
                    store.syncSystemColorScheme(scheme)
                }
            )
        #endif
    }
}

#if os(iOS)
private struct IOSSystemAppearanceBridge: UIViewRepresentable {
    let overrideScheme: ColorScheme?
    let onSystemSchemeChange: (ColorScheme) -> Void

    private var desiredStyle: UIUserInterfaceStyle {
        switch overrideScheme {
        case .light: return .light
        case .dark: return .dark
        case nil: return .unspecified
        @unknown default: return .unspecified
        }
    }

    func makeUIView(context: Context) -> AppearanceObserverView {
        let view = AppearanceObserverView(frame: .zero)
        view.isHidden = true
        view.isUserInteractionEnabled = false
        view.onSystemSchemeChange = onSystemSchemeChange
        view.desiredOverrideStyle = desiredStyle
        return view
    }

    func updateUIView(_ uiView: AppearanceObserverView, context: Context) {
        uiView.onSystemSchemeChange = onSystemSchemeChange
        uiView.desiredOverrideStyle = desiredStyle
        uiView.applyWindowOverride()
    }
}

@MainActor
private final class AppearanceObserverView: UIView {
    var onSystemSchemeChange: ((ColorScheme) -> Void)?
    var desiredOverrideStyle: UIUserInterfaceStyle = .unspecified

    private weak var observedScene: UIWindowScene?
    private var sceneTraitRegistration: UITraitChangeRegistration?
    private var selfTraitRegistration: UITraitChangeRegistration?

    override init(frame: CGRect) {
        super.init(frame: frame)
        selfTraitRegistration = registerForTraitChanges([UITraitUserInterfaceStyle.self]) { [weak self] (view: AppearanceObserverView, _) in
            guard let self else { return }
            let style: UIUserInterfaceStyle
            if let sceneStyle = view.window?.windowScene?.traitCollection.userInterfaceStyle, sceneStyle != .unspecified {
                style = sceneStyle
            } else if self.desiredOverrideStyle == .unspecified {
                style = view.traitCollection.userInterfaceStyle
            } else {
                return
            }
            guard style != .unspecified else { return }
            self.onSystemSchemeChange?(style == .light ? .light : .dark)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        attachToCurrentSceneIfNeeded()
        applyWindowOverride()
        scheduleInitialSystemSchemeReport()
    }

    private func attachToCurrentSceneIfNeeded() {
        let scene = window?.windowScene
        guard scene !== observedScene else { return }
        if let previous = observedScene, let registration = sceneTraitRegistration {
            previous.unregisterForTraitChanges(registration)
        }
        sceneTraitRegistration = nil
        observedScene = scene

        if let scene {
            sceneTraitRegistration = scene.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { [weak self] (updatedScene: UIWindowScene, _) in
                guard let self else { return }
                let style = updatedScene.traitCollection.userInterfaceStyle
                guard style != .unspecified else { return }
                self.onSystemSchemeChange?(style == .light ? .light : .dark)
            }
        }
    }

    func applyWindowOverride() {
        attachToCurrentSceneIfNeeded()
        if let scene = window?.windowScene {
            for win in scene.windows where win.overrideUserInterfaceStyle != desiredOverrideStyle {
                win.overrideUserInterfaceStyle = desiredOverrideStyle
            }
        } else if let window, window.overrideUserInterfaceStyle != desiredOverrideStyle {
            window.overrideUserInterfaceStyle = desiredOverrideStyle
        }
    }

    private func scheduleInitialSystemSchemeReport() {
        guard let scene = window?.windowScene else { return }
        let style = scene.traitCollection.userInterfaceStyle
        guard style != .unspecified else { return }
        let scheme: ColorScheme = (style == .light) ? .light : .dark
        DispatchQueue.main.async { [weak self] in
            self?.onSystemSchemeChange?(scheme)
        }
    }
}
#endif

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
