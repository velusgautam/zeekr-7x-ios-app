import SwiftUI

// MARK: - Hero Studio Stage

public struct HeroStageView: View {
    @Environment(VehicleStore.self) private var store
    @Environment(\.nordicPalette) private var palette

    @State private var drlOpacity: Double = 0
    @State private var drlScale: CGFloat = 1.0
    @State private var drlFlashTask: Task<Void, Never>?

    public init() {}

    public var body: some View {
        let angleBinding = Binding<VehicleCameraAngle>(
            get: { store.cameraAngle },
            set: { newAngle in
                guard store.cameraAngle != newAngle else { return }
                withAnimation(NordicAnimation.nordicEase(duration: 0.30)) {
                    store.cameraAngle = newAngle
                }
                #if canImport(UIKit)
                let generator = UISelectionFeedbackGenerator()
                generator.selectionChanged()
                #endif
            }
        )

        VStack(spacing: 6) {
            #if os(iOS)
            TabView(selection: angleBinding) {
                ForEach(VehicleCameraAngle.allCases) { angle in
                    studio2DStage(for: angle)
                        .tag(angle)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 248)
            #else
            studio2DStage(for: store.cameraAngle)
                .frame(height: 248)
                .gesture(
                    DragGesture(minimumDistance: 24)
                        .onEnded { value in
                            let angles = VehicleCameraAngle.allCases
                            guard let idx = angles.firstIndex(of: store.cameraAngle) else { return }
                            if value.translation.width < -24, idx + 1 < angles.count {
                                angleBinding.wrappedValue = angles[idx + 1]
                            } else if value.translation.width > 24, idx - 1 >= 0 {
                                angleBinding.wrappedValue = angles[idx - 1]
                            }
                        }
                )
            #endif

            // Minimalist 3-dot swipe position indicator
            HStack(spacing: 6) {
                ForEach(VehicleCameraAngle.allCases) { angle in
                    let isSelected = store.cameraAngle == angle
                    Capsule(style: .continuous)
                        .fill(isSelected ? palette.accentPine : palette.textTertiary.opacity(0.32))
                        .frame(width: isSelected ? 16 : 5, height: 4)
                        .animation(NordicAnimation.nordicEase(duration: 0.25), value: store.cameraAngle)
                }
            }
            .accessibilityHidden(true)
        }
        .onChange(of: store.drlFlashCount) { _, _ in
            runDRLDoubleFlash()
        }
        .onDisappear {
            drlFlashTask?.cancel()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            "Zeekr 7X in Forest Green Metallic, \(store.cameraAngle.title) view"
        )
        .accessibilityHint("Swipe left or right to switch camera angle")
    }

    private func studio2DStage(for angle: VehicleCameraAngle) -> some View {
        let isNight = store.themeMode == .night
        let resolved = angle.resolvedStudioAssetName(
            for: store.state,
            isDarkMode: isNight,
            assetExists: NordicAssetImage.exists(named:)
        )
        let suspensionOffsetPt: CGFloat = 0

        return ZStack {
            if !resolved.isFullDarkStudio {
                // 1. Studio Atmosphere & Overhead Softbox Backlight (for transparent studio renders)
                EllipticalGradient(
                    stops: isNight
                        ? [
                            .init(color: Color(hex: 0x3D5A50, alpha: 0.34), location: 0.0),
                            .init(color: Color(hex: 0x1D2E29, alpha: 0.22), location: 0.44),
                            .init(color: Color.clear, location: 0.78)
                        ]
                        : [
                            .init(color: palette.heroSpotlightColor, location: 0.0),
                            .init(color: Color.clear, location: 0.72)
                        ],
                    center: UnitPoint(x: 0.5, y: isNight ? 0.34 : 0.42),
                    startRadiusFraction: 0.0,
                    endRadiusFraction: 0.78
                )
                .allowsHitTesting(false)

                if isNight {
                    EllipticalGradient(
                        stops: [
                            .init(color: Color.white.opacity(0.09), location: 0.0),
                            .init(color: Color(hex: 0x6EE7B7, alpha: 0.04), location: 0.48),
                            .init(color: Color.clear, location: 0.80)
                        ],
                        center: UnitPoint(x: 0.5, y: 0.24),
                        startRadiusFraction: 0.0,
                        endRadiusFraction: 0.52
                    )
                    .frame(height: 120)
                    .offset(y: -48)
                    .allowsHitTesting(false)
                }

                // 2. Subtle Nordic Studio Floor Horizon & Pine Glow
                VStack {
                    Spacer()
                    EllipticalGradient(
                        stops: [
                            .init(color: palette.floorGlowColor, location: 0.0),
                            .init(color: Color.clear, location: 0.75)
                        ],
                        center: .center,
                        startRadiusFraction: 0.0,
                        endRadiusFraction: 0.6
                    )
                    .frame(height: 64)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 14)
                }
                .allowsHitTesting(false)

                // 3. Air-Suspension Ground Shadow
                VStack {
                    Spacer()
                    EllipticalGradient(
                        stops: [
                            .init(color: palette.floorShadowInner, location: 0.0),
                            .init(color: palette.floorShadowMid, location: 0.55),
                            .init(color: Color.clear, location: 1.0)
                        ],
                        center: .center,
                        startRadiusFraction: 0.0,
                        endRadiusFraction: 0.55
                    )
                    .frame(height: 40)
                    .padding(.horizontal, 30)
                    .padding(.bottom, 22)
                    .scaleEffect(x: store.state.suspensionHeight.floorShadowScale, y: store.state.suspensionHeight.floorShadowScale)
                    .animation(NordicAnimation.suspensionShift, value: store.state.suspensionHeight)
                }
                .allowsHitTesting(false)
            }

            // 4. 800V Charging Floor Breathing Aura
            VStack {
                Spacer()
                ChargingFloorAuraOverlay(isActive: store.state.isCharging)
                    .padding(.horizontal, 36)
                    .padding(.bottom, 18)
            }
            .allowsHitTesting(false)

            // 5. Full-Scene Studio Image + Synced Dynamic Overlays
            GeometryReader { proxy in
                let stageSize = proxy.size

                ZStack {
                    Group {
                        if resolved.isFullDarkStudio {
                            NordicAssetImage(resolved.name, contentMode: .fill)
                                .frame(width: stageSize.width, height: 248)
                                .clipped()
                                .mask(
                                    LinearGradient(
                                        stops: [
                                            .init(color: .clear, location: 0.0),
                                            .init(color: .black, location: 0.12),
                                            .init(color: .black, location: 0.86),
                                            .init(color: .clear, location: 1.0)
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .mask(
                                    LinearGradient(
                                        stops: [
                                            .init(color: .clear, location: 0.0),
                                            .init(color: .black, location: 0.08),
                                            .init(color: .black, location: 0.92),
                                            .init(color: .clear, location: 1.0)
                                        ],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                        } else {
                            NordicAssetImage(resolved.name)
                                .frame(maxWidth: .infinity, maxHeight: 224)
                                .brightness(isNight ? -0.03 : 0.0)
                                .contrast(isNight ? 1.05 : 1.0)
                                .shadow(color: Color.black.opacity(isNight ? 0.55 : 0.28), radius: 14, x: 0, y: 10)
                        }
                    }
                    .id(resolved.name)
                    .transition(.opacity)
                    .offset(y: suspensionOffsetPt)
                    .animation(NordicAnimation.suspensionShift, value: store.state.suspensionHeight)
                    .animation(NordicAnimation.nordicEase(duration: 0.36), value: resolved.name)

                    // Overlay 1: Matrix LED DRL Double-Pulse Flash
                    drlOverlay(in: stageSize, angle: angle)
                        .offset(y: suspensionOffsetPt)

                    // Overlay 2: Climate Preconditioning Glasshouse Mist
                    ClimateMistOverlay(
                        isActive: store.state.isClimateActive,
                        isHeating: store.state.isClimateHeatingMist,
                        primaryColor: store.state.isClimateHeatingMist ? palette.heatMistPrimary : palette.coolMistPrimary,
                        secondaryColor: store.state.isClimateHeatingMist ? palette.heatMistSecondary : palette.coolMistSecondary
                    )
                    .frame(width: stageSize.width * 0.50, height: stageSize.height * 0.36)
                    .position(climateMistAnchor(in: stageSize, angle: angle))
                    .offset(y: suspensionOffsetPt)

                    // Overlay 3: 800V Charging Port Aura (only on Rear 3/4 where the rear-left port is visible)
                    ChargePortAuraOverlay(
                        isActive: angle == .rear34 && (store.state.isChargePortOpen || store.state.isCharging || store.state.isPluggedIn)
                    )
                    .position(chargePortAnchor(in: stageSize, angle: angle))
                    .offset(y: suspensionOffsetPt)

                    // Overlay 4: Sentry Mode Optical Indicator
                    SentryEyeOverlay(
                        isActive: store.state.isSentryArmed,
                        sentryRed: palette.sentryRed
                    )
                    .position(sentryEyeAnchor(in: stageSize, angle: angle))
                    .offset(y: suspensionOffsetPt)
                }
                .frame(width: stageSize.width, height: stageSize.height)
            }
            .padding(.horizontal, resolved.isFullDarkStudio ? 0 : 6)
        }
    }

    // MARK: - Matrix LED DRL Double Flash

    @ViewBuilder
    private func drlOverlay(in size: CGSize, angle: VehicleCameraAngle) -> some View {
        let layout = drlLayout(in: size, angle: angle)
        let innerColor: Color = angle == .rear34
            ? Color(hex: 0xFCA5A5, alpha: 0.95)
            : Color.white.opacity(0.98)
        let midColor: Color = angle == .rear34
            ? Color(hex: 0xEF4444, alpha: 0.68)
            : Color(hex: 0xE2F2FF, alpha: 0.72)

        Capsule(style: .continuous)
            .fill(
                RadialGradient(
                    stops: [
                        .init(color: innerColor, location: 0.0),
                        .init(color: midColor, location: 0.45),
                        .init(color: Color.clear, location: 0.80)
                    ],
                    center: .center,
                    startRadius: 2,
                    endRadius: max(layout.size.width, layout.size.height) * 0.62
                )
            )
            .frame(width: layout.size.width, height: layout.size.height)
            .blur(radius: 5)
            .rotationEffect(.degrees(layout.rotation))
            .scaleEffect(drlScale)
            .opacity(drlOpacity)
            .position(layout.position)
            .allowsHitTesting(false)
    }

    private func runDRLDoubleFlash() {
        drlFlashTask?.cancel()
        drlFlashTask = Task { @MainActor in
            drlOpacity = 0.0
            drlScale = 0.92

            withAnimation(.easeOut(duration: 0.15)) {
                drlOpacity = 1.0
                drlScale = 1.08
            }
            try? await Task.sleep(nanoseconds: 155_000_000)
            guard !Task.isCancelled else { return }

            withAnimation(.easeInOut(duration: 0.20)) {
                drlOpacity = 0.24
                drlScale = 0.98
            }
            try? await Task.sleep(nanoseconds: 205_000_000)
            guard !Task.isCancelled else { return }

            withAnimation(.easeOut(duration: 0.18)) {
                drlOpacity = 0.96
                drlScale = 1.06
            }
            try? await Task.sleep(nanoseconds: 185_000_000)
            guard !Task.isCancelled else { return }

            withAnimation(.easeOut(duration: 0.30)) {
                drlOpacity = 0.0
                drlScale = 1.0
            }
        }
    }

    // MARK: - Per-Angle Overlay Coordinates

    private func drlLayout(in size: CGSize, angle: VehicleCameraAngle) -> (position: CGPoint, size: CGSize, rotation: Double) {
        switch angle {
        case .front34:
            return (
                position: CGPoint(x: size.width * 0.28, y: size.height * 0.54),
                size: CGSize(width: size.width * 0.34, height: size.height * 0.14),
                rotation: -4
            )
        case .side:
            return (
                position: CGPoint(x: size.width * 0.14, y: size.height * 0.50),
                size: CGSize(width: size.width * 0.13, height: size.height * 0.11),
                rotation: -2
            )
        case .rear34:
            return (
                position: CGPoint(x: size.width * 0.34, y: size.height * 0.47),
                size: CGSize(width: size.width * 0.34, height: size.height * 0.11),
                rotation: 5
            )
        }
    }

    private func climateMistAnchor(in size: CGSize, angle: VehicleCameraAngle) -> CGPoint {
        switch angle {
        case .front34:
            return CGPoint(x: size.width * 0.54, y: size.height * 0.27)
        case .side:
            return CGPoint(x: size.width * 0.52, y: size.height * 0.28)
        case .rear34:
            return CGPoint(x: size.width * 0.50, y: size.height * 0.27)
        }
    }

    private func chargePortAnchor(in size: CGSize, angle: VehicleCameraAngle) -> CGPoint {
        switch angle {
        case .front34:
            return CGPoint(x: size.width * 0.84, y: size.height * 0.45)
        case .side:
            return CGPoint(x: size.width * 0.80, y: size.height * 0.44)
        case .rear34:
            return CGPoint(x: size.width * 0.55, y: size.height * 0.57)
        }
    }

    private func sentryEyeAnchor(in size: CGSize, angle: VehicleCameraAngle) -> CGPoint {
        switch angle {
        case .front34:
            return CGPoint(x: size.width * 0.44, y: size.height * 0.25)
        case .side:
            return CGPoint(x: size.width * 0.38, y: size.height * 0.28)
        case .rear34:
            return CGPoint(x: size.width * 0.54, y: size.height * 0.26)
        }
    }
}

// MARK: - Ambient Animated State Overlays

private struct ClimateMistOverlay: View {
    let isActive: Bool
    let isHeating: Bool
    let primaryColor: Color
    let secondaryColor: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isActive)) { timeline in
            let wave = sinePhase(date: timeline.date, period: 3.4)
            let lift = -8.0 * wave
            let scale = 1.0 + 0.05 * wave

            Ellipse()
                .fill(
                    RadialGradient(
                        stops: [
                            .init(color: primaryColor, location: 0.0),
                            .init(color: secondaryColor, location: 0.50),
                            .init(color: Color.clear, location: 0.80)
                        ],
                        center: UnitPoint(x: 0.5, y: 0.65),
                        startRadius: 2,
                        endRadius: 96
                    )
                )
                .blur(radius: 18)
                .scaleEffect(isActive ? scale : 0.96)
                .offset(y: isActive ? lift : 0)
                .opacity(isActive ? 0.68 : 0.0)
                .animation(.easeInOut(duration: 0.55), value: isActive)
                .animation(.easeInOut(duration: 0.45), value: isHeating)
        }
        .allowsHitTesting(false)
    }
}

private struct ChargePortAuraOverlay: View {
    let isActive: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isActive)) { timeline in
            let wave = sinePhase(date: timeline.date, period: 2.2)
            let scale = 0.94 + 0.12 * wave
            let pulseOpacity = 0.50 + 0.50 * wave

            Circle()
                .fill(
                    RadialGradient(
                        stops: [
                            .init(color: Color(hex: 0x34D399, alpha: 0.92), location: 0.0),
                            .init(color: Color(hex: 0x34D399, alpha: 0.30), location: 0.45),
                            .init(color: Color.clear, location: 0.74)
                        ],
                        center: .center,
                        startRadius: 1,
                        endRadius: 24
                    )
                )
                .frame(width: 48, height: 48)
                .blur(radius: 8)
                .scaleEffect(isActive ? scale : 0.88)
                .opacity(isActive ? pulseOpacity : 0.0)
                .animation(.easeInOut(duration: 0.4), value: isActive)
        }
        .allowsHitTesting(false)
    }
}

private struct ChargingFloorAuraOverlay: View {
    let isActive: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isActive)) { timeline in
            let wave = sinePhase(date: timeline.date, period: 2.2)
            let scale = 0.96 + 0.08 * wave
            let pulseOpacity = 0.45 + 0.55 * wave

            EllipticalGradient(
                stops: [
                    .init(color: Color(hex: 0x34D399, alpha: 0.34), location: 0.0),
                    .init(color: Color(hex: 0x34D399, alpha: 0.08), location: 0.55),
                    .init(color: Color.clear, location: 0.82)
                ],
                center: .center,
                startRadiusFraction: 0.0,
                endRadiusFraction: 0.62
            )
            .frame(height: 36)
            .scaleEffect(isActive ? scale : 0.92)
            .opacity(isActive ? pulseOpacity : 0.0)
            .animation(.easeInOut(duration: 0.5), value: isActive)
        }
        .allowsHitTesting(false)
    }
}

private struct SentryEyeOverlay: View {
    let isActive: Bool
    let sentryRed: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isActive)) { timeline in
            let wave = sinePhase(date: timeline.date, period: 2.4)
            let scale = 0.88 + 0.24 * wave
            let pulseOpacity = 0.38 + 0.62 * wave

            Circle()
                .fill(sentryRed)
                .frame(width: 10, height: 10)
                .shadow(color: sentryRed.opacity(0.85), radius: 8, x: 0, y: 0)
                .shadow(color: Color(hex: 0x34D399, alpha: 0.35), radius: 14, x: 0, y: 0)
                .scaleEffect(isActive ? scale : 0.75)
                .opacity(isActive ? pulseOpacity : 0.0)
                .animation(.easeInOut(duration: 0.35), value: isActive)
        }
        .allowsHitTesting(false)
    }
}

private func sinePhase(date: Date, period: Double) -> Double {
    0.5 - 0.5 * cos(date.timeIntervalSinceReferenceDate * 2.0 * .pi / period)
}
