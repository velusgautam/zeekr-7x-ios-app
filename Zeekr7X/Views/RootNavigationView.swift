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
                    trimSubtitle: "\(store.state.specs.trimName.uppercased()) · 800V"
                )
                    .transition(.opacity.combined(with: .scale(scale: 1.02)))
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let statusText: String
    let trimSubtitle: String

    @State private var shimmerPhase: CGFloat = -0.6
    @State private var appeared = false
    @State private var drlBloom: Double = 0.0
    @State private var dotPulse = false

    private var isDark: Bool {
        palette.mode == .night
    }

    var body: some View {
        ZStack {
            // Adaptive Nordic Night (#0B0D0C) / Nordic Frost (#F5F6F4) seamless backdrop
            palette.bgPrimary
                .ignoresSafeArea()

            // Subtle overhead architectural key-light
            EllipticalGradient(
                stops: isDark
                    ? [
                        .init(color: Color(hex: 0x1E4D3A, alpha: 0.18), location: 0.0),
                        .init(color: Color(hex: 0x11241D, alpha: 0.08), location: 0.45),
                        .init(color: .clear, location: 0.78)
                    ]
                    : [
                        .init(color: palette.heroSpotlightColor, location: 0.0),
                        .init(color: Color(hex: 0x1B5E42, alpha: 0.04), location: 0.46),
                        .init(color: .clear, location: 0.78)
                    ],
                center: UnitPoint(x: 0.5, y: 0.34),
                startRadiusFraction: 0.0,
                endRadiusFraction: 0.76
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer(minLength: 48)

                // Top Architectural Brand Lockup
                VStack(spacing: 14) {
                    ZeekrPortalEmblem()
                        .fill(
                            LinearGradient(
                                colors: isDark
                                    ? [Color(hex: 0xF4F6F5), Color(hex: 0x9CA3AF)]
                                    : [palette.textPrimary, palette.textSecondary],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            style: FillStyle(eoFill: true)
                        )
                        .frame(width: 20, height: 30)
                        .shadow(
                            color: isDark ? Color(hex: 0x34D399, alpha: 0.16) : Color.black.opacity(0.08),
                            radius: 10,
                            x: 0,
                            y: 4
                        )

                    VStack(spacing: 6) {
                        Text("ZEEKR 7X")
                            .font(.system(size: 21, weight: .medium))
                            .tracking(6.5)
                            .foregroundStyle(palette.textPrimary)

                        Text(trimSubtitle)
                            .font(.system(size: 10, weight: .medium))
                            .tracking(2.8)
                            .foregroundStyle(palette.textTertiary)
                    }
                }
                .opacity(appeared ? 1.0 : 0.0)
                .offset(y: appeared ? 0 : 6)
                .animation(NordicAnimation.nordicEase(duration: 0.52), value: appeared)

                Spacer(minLength: 20)

                // Full-Bleed Edge-to-Edge Studio Vehicle Stage
                launchVehicleStage
                    .opacity(appeared ? 1.0 : 0.0)
                    .scaleEffect(appeared ? 1.0 : 0.97)
                    .offset(y: appeared ? 0 : 10)
                    .animation(NordicAnimation.nordicEase(duration: 0.65), value: appeared)

                Spacer(minLength: 32)

                // Sleek Telemetry Sync Footer
                VStack(spacing: 12) {
                    GeometryReader { geo in
                        let width = geo.size.width
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(palette.borderHairline)

                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            palette.accentPine.opacity(0.0),
                                            palette.accentPine,
                                            palette.accentPine.opacity(0.0)
                                        ],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: width * 0.42)
                                .offset(x: shimmerPhase * width)
                        }
                        .clipShape(Capsule())
                    }
                    .frame(width: 168, height: 2)

                    HStack(spacing: 7) {
                        Circle()
                            .fill(palette.accentPine)
                            .frame(width: 5, height: 5)
                            .opacity(dotPulse ? 1.0 : 0.35)

                        Text(statusText)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(palette.textSecondary)
                            .contentTransition(.opacity)
                            .animation(.easeInOut(duration: 0.2), value: statusText)
                    }
                }
                .padding(.horizontal, NordicSpacing.horizontalMargin)
                .padding(.bottom, 52)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            appeared = true
            if reduceMotion {
                shimmerPhase = 0.29
                dotPulse = true
                drlBloom = 0.4
            } else {
                withAnimation(.easeInOut(duration: 1.45).repeatForever(autoreverses: false)) {
                    shimmerPhase = 1.05
                }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    dotPulse = true
                }
            }
        }
        .task(id: reduceMotion) {
            guard !reduceMotion else {
                drlBloom = 0.4
                return
            }
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.32)) {
                drlBloom = 0.85
            }
            try? await Task.sleep(for: .milliseconds(340))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.46)) {
                drlBloom = 0.25
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Loading Zeekr 7X. \(statusText)")
    }

    @ViewBuilder
    private var launchVehicleStage: some View {
        let hasDarkHero = NordicAssetImage.exists(named: "zeekr7x-hero-dark")

        if isDark && hasDarkHero {
            ZStack {
                // Grounded Nordic Pine floor reflection below tires
                VStack {
                    Spacer()
                    EllipticalGradient(
                        stops: [
                            .init(color: Color(hex: 0x34D399, alpha: 0.09), location: 0.0),
                            .init(color: .clear, location: 0.72)
                        ],
                        center: .center,
                        startRadiusFraction: 0.0,
                        endRadiusFraction: 0.60
                    )
                    .frame(height: 44)
                    .padding(.horizontal, 36)
                    .blur(radius: 12)
                }
                .allowsHitTesting(false)

                // Full-width uncropped studio render melted seamlessly into #0B0D0C
                ZStack {
                    NordicAssetImage("zeekr7x-hero-dark", contentMode: .fit)
                        .brightness(-0.025)
                        .contrast(1.06)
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

                    // Mathematical 4-edge rim-vignette into palette.bgPrimary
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

                    // Subtle one-shot DRL welcome light-pulse aligned over front visor
                    GeometryReader { geo in
                        let w = geo.size.width
                        let h = geo.size.height
                        Capsule(style: .continuous)
                            .fill(
                                RadialGradient(
                                    stops: [
                                        .init(color: Color.white.opacity(0.95), location: 0.0),
                                        .init(color: Color(hex: 0xE2F2FF, alpha: 0.65), location: 0.45),
                                        .init(color: .clear, location: 0.82)
                                    ],
                                    center: .center,
                                    startRadius: 1,
                                    endRadius: max(2, w * 0.19)
                                )
                            )
                            .frame(width: w * 0.30, height: h * 0.12)
                            .blur(radius: 6)
                            .rotationEffect(.degrees(-4))
                            .position(x: w * 0.28, y: h * 0.54)
                            .opacity(drlBloom)
                    }
                    .allowsHitTesting(false)
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .frame(maxWidth: .infinity)
            }
        } else {
            ZStack {
                // Soft overhead studio cyclorama glow
                EllipticalGradient(
                    stops: [
                        .init(color: palette.heroSpotlightColor, location: 0.0),
                        .init(color: .clear, location: 0.72)
                    ],
                    center: UnitPoint(x: 0.5, y: 0.42),
                    startRadiusFraction: 0.0,
                    endRadiusFraction: 0.72
                )
                .allowsHitTesting(false)

                // Grounded elliptical contact shadow beneath tires
                VStack {
                    Spacer()
                    EllipticalGradient(
                        stops: [
                            .init(color: palette.floorShadowInner, location: 0.0),
                            .init(color: palette.floorShadowMid, location: 0.55),
                            .init(color: .clear, location: 1.0)
                        ],
                        center: .center,
                        startRadiusFraction: 0.0,
                        endRadiusFraction: 0.56
                    )
                    .frame(height: 36)
                    .padding(.horizontal, 34)
                    .padding(.bottom, 12)
                }
                .allowsHitTesting(false)

                NordicAssetImage("zeekr7x-hero", contentMode: .fit)
                    .frame(maxWidth: .infinity)
            }
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .frame(maxWidth: .infinity)
        }
    }
}
