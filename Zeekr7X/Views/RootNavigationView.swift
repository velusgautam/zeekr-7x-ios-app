import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - App Navigation Route

public enum AppRoute: Hashable, Sendable {
    case controls
    case climate
    case charging
    case location
    case settings
    case connection
}

// MARK: - Root Navigation Shell

public struct RootNavigationView: View {
    @Environment(VehicleStore.self) private var store
    @Environment(\.nordicPalette) private var palette

    @State private var path: [AppRoute] = []

    public init() {}

    public var body: some View {
        ZStack(alignment: .top) {
            NavigationStack(path: $path) {
                HomeView { route in
                    path.append(route)
                }
                .nordicHideNavigationBar()
                .nordicEnableInteractivePopGesture()
                .navigationDestination(for: AppRoute.self) { route in
                    destinationView(for: route)
                        .nordicHideNavigationBar()
                }
            }
            .background(palette.bgPrimary.ignoresSafeArea())
            .accessibilityHidden(store.isInitialLoading)

            if let toast = store.activeToast, !store.isInitialLoading {
                NordicToastView(toast: toast)
                    .padding(.top, path.isEmpty ? NordicSpacing.sm : 56)
                    .transition(
                        .move(edge: .top)
                        .combined(with: .opacity)
                    )
                    .zIndex(100)
                    .allowsHitTesting(false)
            }

            if store.isInitialLoading {
                LaunchLoadingView(
                    statusText: store.initialLoadStatus,
                    modelName: store.state.specs.modelName
                )
                    .transition(.opacity)
                    .zIndex(200)
            }
        }
        .animation(NordicAnimation.toastAppear, value: store.activeToast?.id)
        .animation(NordicAnimation.nordicEase(duration: 0.48), value: store.isInitialLoading)
        .onChange(of: store.activeToast?.id) { _, _ in
            #if canImport(UIKit)
            if let message = store.activeToast?.message, !store.isInitialLoading {
                UIAccessibility.post(notification: .announcement, argument: message)
            }
            #endif
        }
        .task {
            await store.performInitialLaunchLoad()
        }
    }

    @ViewBuilder
    private func destinationView(for route: AppRoute) -> some View {
        switch route {
        case .controls:
            ControlsView()
        case .climate:
            ClimateView()
        case .charging:
            ChargingView()
        case .location:
            LocationSentryView()
        case .settings:
            SettingsView { nextRoute in
                path.append(nextRoute)
            }
        case .connection:
            ConnectionSettingsView()
        }
    }
}

// MARK: - Zeekr Architectural Split-Portal Emblem

private struct ZeekrPortalEmblem: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let t = min(w, h) * 0.14
        let midL = w * 0.41
        let midR = w * 0.59

        var path = Path()
        // Outer architectural frame (rendered with even-odd fill)
        path.addRect(rect)

        // Left interior cutout (vertical -> diagonal step down-right -> vertical)
        var leftCut = Path()
        leftCut.move(to: CGPoint(x: t, y: t))
        leftCut.addLine(to: CGPoint(x: midL - t * 0.5, y: t))
        leftCut.addLine(to: CGPoint(x: midL - t * 0.5, y: h * 0.43))
        leftCut.addLine(to: CGPoint(x: midR - t * 0.5, y: h * 0.59))
        leftCut.addLine(to: CGPoint(x: midR - t * 0.5, y: h - t))
        leftCut.addLine(to: CGPoint(x: t, y: h - t))
        leftCut.closeSubpath()
        path.addPath(leftCut)

        // Right interior cutout (matches diagonal rib thickness cleanly)
        var rightCut = Path()
        rightCut.move(to: CGPoint(x: midL + t * 0.5, y: t))
        rightCut.addLine(to: CGPoint(x: w - t, y: t))
        rightCut.addLine(to: CGPoint(x: w - t, y: h - t))
        rightCut.addLine(to: CGPoint(x: midR + t * 0.5, y: h - t))
        rightCut.addLine(to: CGPoint(x: midR + t * 0.5, y: h * 0.54))
        rightCut.addLine(to: CGPoint(x: midL + t * 0.5, y: h * 0.38))
        rightCut.closeSubpath()
        path.addPath(rightCut)

        return path
    }
}

// MARK: - Adaptive Dark / Light Launch Loading Screen

private struct LaunchLoadingView: View {
    @Environment(\.nordicPalette) private var palette

    let statusText: String
    let modelName: String

    private var isDark: Bool {
        palette.mode == .night
    }

    var body: some View {
        ZStack {
            palette.bgPrimary
                .ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer(minLength: 48)

                VStack(spacing: 14) {
                    ZeekrPortalEmblem()
                        .fill(palette.textPrimary, style: FillStyle(eoFill: true))
                        .frame(width: 20, height: 30)

                    Text(modelName)
                        .font(NordicFont.scaled(.title2, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                }

                Spacer(minLength: 20)

                launchVehicleStage

                Spacer(minLength: 32)

                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(palette.textSecondary)

                    Text(statusText)
                        .font(NordicFont.scaled(.footnote, weight: .medium))
                        .foregroundStyle(palette.textSecondary)
                        .contentTransition(.opacity)
                        .animation(.easeInOut(duration: 0.2), value: statusText)
                }
                .padding(.horizontal, NordicSpacing.horizontalMargin)
                .padding(.bottom, 52)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Loading \(modelName). \(statusText)")
    }

    @ViewBuilder
    private var launchVehicleStage: some View {
        let hasDarkHero = NordicAssetImage.exists(named: "zeekr7x-hero-dark")

        if isDark && hasDarkHero {
            ZStack {
                NordicAssetImage("zeekr7x-hero-dark", contentMode: .fit)
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.0),
                                .init(color: .black, location: 0.22),
                                .init(color: .black, location: 0.72),
                                .init(color: .clear, location: 0.96)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.0),
                                .init(color: .black, location: 0.14),
                                .init(color: .black, location: 0.86),
                                .init(color: .clear, location: 1.0)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )

                EllipticalGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .clear, location: 0.46),
                        .init(color: palette.bgPrimary.opacity(0.65), location: 0.78),
                        .init(color: palette.bgPrimary, location: 0.98)
                    ],
                    center: UnitPoint(x: 0.5, y: 0.50),
                    startRadiusFraction: 0.0,
                    endRadiusFraction: 0.72
                )
                .allowsHitTesting(false)
            }
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .frame(maxWidth: .infinity)
        } else {
            ZStack {
                VehicleGroundShadowView(angle: .front34, isDarkMode: false)

                NordicAssetImage("zeekr7x-hero", contentMode: .fit)
                    .frame(maxWidth: .infinity)
            }
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .frame(maxWidth: .infinity)
        }
    }
}
