import SwiftUI

// MARK: - Hero Studio Stage

public struct HeroStageView: View {
    @Environment(VehicleStore.self) private var store
    @Environment(\.nordicPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var drlOpacity: Double = 0
    @State private var drlScale: CGFloat = 1.0
    @State private var drlFlashTask: Task<Void, Never>?
    @State private var isStageVisible = false

    public init() {}

    public var body: some View {
        let angleBinding = Binding<VehicleCameraAngle>(
            get: { store.cameraAngle },
            set: { newAngle in
                guard store.cameraAngle != newAngle else { return }
                withAnimation(NordicAnimation.nordicEase(duration: 0.30)) {
                    store.cameraAngle = newAngle
                }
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
            .frame(height: 240)
            #else
            studio2DStage(for: store.cameraAngle)
                .frame(height: 240)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 24)
                        .onEnded { value in
                            guard abs(value.translation.width) > abs(value.translation.height) * 1.25 else {
                                return
                            }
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

            // Tappable 3-dot swipe position indicator
            HStack(spacing: 2) {
                ForEach(VehicleCameraAngle.allCases) { angle in
                    let isSelected = store.cameraAngle == angle
                    Button {
                        angleBinding.wrappedValue = angle
                    } label: {
                        Capsule(style: .continuous)
                            .fill(isSelected ? palette.accentPine : palette.textTertiary.opacity(0.32))
                            .frame(width: isSelected ? 16 : 5, height: 4)
                            .animation(NordicAnimation.nordicEase(duration: 0.25), value: store.cameraAngle)
                            .frame(minWidth: 28, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, -12)
                    .accessibilityLabel("\(angle.title) camera view")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .sensoryFeedback(.selection, trigger: store.cameraAngle)
        .onChange(of: store.drlFlashCount) { _, _ in
            runDRLDoubleFlash()
        }
        .onAppear {
            isStageVisible = true
        }
        .onDisappear {
            isStageVisible = false
            drlFlashTask?.cancel()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            "\(store.state.specs.modelName) in \(store.state.specs.paintName), \(store.cameraAngle.title) view"
        )
        .accessibilityValue(store.cameraAngle.title)
        .accessibilityAdjustableAction { direction in
            let angles = VehicleCameraAngle.allCases
            guard let idx = angles.firstIndex(of: store.cameraAngle) else { return }
            switch direction {
            case .increment:
                if idx + 1 < angles.count { angleBinding.wrappedValue = angles[idx + 1] }
            case .decrement:
                if idx - 1 >= 0 { angleBinding.wrappedValue = angles[idx - 1] }
            @unknown default:
                break
            }
        }
    }

    private func studio2DStage(for angle: VehicleCameraAngle) -> some View {
        let isNight = store.themeMode == .night
        let resolved = angle.resolvedStudioAssetName(
            for: store.state,
            isDarkMode: isNight,
            assetExists: NordicAssetImage.exists(named:)
        )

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

                // 3. Ground Contact Shadow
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
                    .frame(height: 36)
                    .padding(.horizontal, 34)
                    .padding(.bottom, 18)
                }
                .allowsHitTesting(false)
            }

            // 4. Unified 16:9 Studio Vehicle + Image-Space Overlays (identical scale & framing in Light & Dark)
            ZStack {
                Group {
                    if resolved.isFullDarkStudio {
                        NordicAssetImage(resolved.name, contentMode: .fit)
                            .mask(
                                LinearGradient(
                                    stops: [
                                        .init(color: .clear, location: 0.0),
                                        .init(color: .black, location: 0.09),
                                        .init(color: .black, location: 0.90),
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
                                        .init(color: .black, location: 0.06),
                                        .init(color: .black, location: 0.94),
                                        .init(color: .clear, location: 1.0)
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .overlay(
                                EllipticalGradient(
                                    stops: [
                                        .init(color: .clear, location: 0.0),
                                        .init(color: .clear, location: 0.50),
                                        .init(color: palette.bgPrimary.opacity(0.62), location: 0.80),
                                        .init(color: palette.bgPrimary, location: 0.99)
                                    ],
                                    center: UnitPoint(x: 0.5, y: 0.50),
                                    startRadiusFraction: 0.0,
                                    endRadiusFraction: 0.72
                                )
                                .allowsHitTesting(false)
                            )
                    } else {
                        NordicAssetImage(resolved.name, contentMode: .fit)
                            .brightness(isNight ? -0.03 : 0.0)
                            .contrast(isNight ? 1.05 : 1.0)
                            .background {
                                if store.state.isSentryArmed && !resolved.name.contains("sentry") {
                                    SentryFloorRingBackground(
                                        angle: angle,
                                        sentryRed: palette.sentryRed,
                                        isDarkMode: isNight,
                                        isAnimating: isAngleAnimating(angle)
                                    )
                                }
                            }
                    }
                }
                .id(resolved.name)
                .transition(.opacity)
                .animation(NordicAnimation.nordicEase(duration: 0.36), value: resolved.name)

                // Image-Space Dynamic Overlays (outside .id(resolved.name) so state crossfades don't reset animations)
                imageSpaceOverlays(for: angle, isDarkMode: isNight)

                // Matrix LED DRL Flash & Climate Mist locked to 16:9 image bounds
                GeometryReader { imgProxy in
                    let imgSize = imgProxy.size
                    ZStack {
                        drlOverlay(in: imgSize, angle: angle)

                        ClimateMistOverlay(
                            isActive: store.state.isClimateActive,
                            isHeating: store.state.isClimateHeatingMist,
                            isAnimating: isAngleAnimating(angle),
                            primaryColor: store.state.isClimateHeatingMist ? palette.heatMistPrimary : palette.coolMistPrimary,
                            secondaryColor: store.state.isClimateHeatingMist ? palette.heatMistSecondary : palette.coolMistSecondary
                        )
                        .frame(width: imgSize.width * 0.50, height: imgSize.height * 0.36)
                        .position(climateMistAnchor(in: imgSize, angle: angle))
                    }
                }
                .allowsHitTesting(false)
            }
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: 236)
        }
    }

    private func isAngleAnimating(_ angle: VehicleCameraAngle) -> Bool {
        store.cameraAngle == angle && isStageVisible && scenePhase == .active && !reduceMotion
    }

    @ViewBuilder
    private func imageSpaceOverlays(for angle: VehicleCameraAngle, isDarkMode: Bool) -> some View {
        let canAnimate = isAngleAnimating(angle)
        ZStack {
            ElectricCableFlowOverlay(
                angle: angle,
                isActive: store.state.isCharging,
                isAnimating: canAnimate,
                chargePowerKW: store.state.liveChargePowerKW,
                isDarkMode: isDarkMode,
                electricBlue: palette.chargingBlue,
                deepBlue: palette.chargingBlueDeep,
                coreWhiteBlue: palette.chargingBlueCore
            )
            ChargePortStateAuraOverlay(
                angle: angle,
                chargingState: store.state.chargingState,
                isChargePortOpen: store.state.isChargePortOpen,
                isAnimating: canAnimate,
                electricBlue: palette.chargingBlue,
                coreWhiteBlue: palette.chargingBlueCore,
                warningAmber: palette.warningAmber
            )
            if angle != .rear34 {
                SentryArmedOverlay(
                    angle: angle,
                    isActive: store.state.isSentryArmed,
                    isAnimating: canAnimate,
                    sentryRed: palette.sentryRed,
                    isDarkMode: isDarkMode
                )
            }
        }
        .allowsHitTesting(false)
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
        guard !reduceMotion else {
            drlOpacity = 0.0
            drlScale = 1.0
            return
        }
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
}

// MARK: - Ambient Animated State Overlays

private struct ClimateMistOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isActive: Bool
    let isHeating: Bool
    let isAnimating: Bool
    let primaryColor: Color
    let secondaryColor: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isActive || !isAnimating || reduceMotion)) { timeline in
            let wave = (!isAnimating || reduceMotion) ? 0.5 : sinePhase(date: timeline.date, period: 3.4)
            let lift = (!isAnimating || reduceMotion) ? 0.0 : -8.0 * wave
            let scale = (!isAnimating || reduceMotion) ? 1.0 : (1.0 + 0.05 * wave)

            Ellipse()
                .fill(
                    RadialGradient(
                        stops: [
                            .init(color: primaryColor.opacity(0.85), location: 0.0),
                            .init(color: secondaryColor.opacity(0.55), location: 0.42),
                            .init(color: secondaryColor.opacity(0.18), location: 0.70),
                            .init(color: Color.clear, location: 1.0)
                        ],
                        center: UnitPoint(x: 0.5, y: 0.65),
                        startRadius: 2,
                        endRadius: 112
                    )
                )
                .scaleEffect(isActive ? scale : 0.96)
                .offset(y: isActive ? lift : 0)
                .opacity(isActive ? 0.68 : 0.0)
                .animation(.easeInOut(duration: 0.55), value: isActive)
                .animation(.easeInOut(duration: 0.45), value: isHeating)
        }
        .allowsHitTesting(false)
    }
}

/// Live electric-blue cable energy flow (hairline core + traveling kW-scaled pulses + socket micro-sparks + floor ripple).
internal struct ElectricCableFlowOverlay: View {
    let angle: VehicleCameraAngle
    let isActive: Bool
    let isAnimating: Bool
    let chargePowerKW: Double
    let isDarkMode: Bool
    let electricBlue: Color
    let deepBlue: Color
    let coreWhiteBlue: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isSupportedAngle: Bool {
        angle == .rear34 || angle == .front34
    }

    var body: some View {
        if isActive && isSupportedAngle {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isAnimating || reduceMotion)) { timeline in
                Canvas { context, size in
                    drawCableFlow(in: &context, size: size, elapsed: timeline.date.timeIntervalSinceReferenceDate)
                }
            }
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    private func drawCableFlow(in context: inout GraphicsContext, size: CGSize, elapsed: TimeInterval) {
        let w = size.width
        let path = cablePath(in: size)
        let socketPt = angle.chargeSocketAnchor(in: size)
        let rippleCenter = floorRippleCenter(in: size)

        // Layer D: Subtle concentric floor ripple + soft floor bounce beneath rear-left port
        let breath = reduceMotion ? 0.6 : (0.5 - 0.5 * cos(elapsed * .pi * 0.9))
        let bounceRect = CGRect(
            x: rippleCenter.x - w * 0.068,
            y: rippleCenter.y - w * 0.025,
            width: w * 0.136,
            height: w * 0.050
        )
        context.fill(
            Path(ellipseIn: bounceRect),
            with: .radialGradient(
                Gradient(stops: [
                    .init(color: electricBlue.opacity(0.20 + 0.12 * breath), location: 0.0),
                    .init(color: deepBlue.opacity(0.08 + 0.05 * breath), location: 0.55),
                    .init(color: .clear, location: 1.0)
                ]),
                center: rippleCenter,
                startRadius: 1,
                endRadius: w * 0.070
            )
        )

        if !reduceMotion {
            for rippleIdx in 0..<2 {
                let phase = (elapsed * 0.42 + Double(rippleIdx) * 0.5).truncatingRemainder(dividingBy: 1.0)
                let scale = 0.38 + 0.95 * phase
                let rx = w * 0.058 * scale
                let ry = w * 0.020 * scale
                let ringAlpha = sin(phase * .pi) * (1.0 - phase * 0.45) * (isDarkMode ? 0.42 : 0.34)
                let ringRect = CGRect(x: rippleCenter.x - rx, y: rippleCenter.y - ry, width: rx * 2, height: ry * 2)
                context.stroke(
                    Path(ellipseIn: ringRect),
                    with: .color(electricBlue.opacity(ringAlpha)),
                    style: StrokeStyle(lineWidth: 1.1)
                )
            }
        }

        // Layer A: Ultra-minimal hairline luminous streak along the cable
        context.stroke(
            path,
            with: .color(deepBlue.opacity(isDarkMode ? 0.28 : 0.22)),
            style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round)
        )
        context.stroke(
            path,
            with: .color(electricBlue.opacity(isDarkMode ? 0.52 : 0.62)),
            style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round)
        )

        guard !reduceMotion else { return }

        // Layer B: Traveling electric-blue pulses moving INTO the car (speed scaled by live kW)
        let normalizedKW = min(1.0, max(0.0, (chargePowerKW - 7.0) / 143.0))
        let cyclesPerSecond = 0.55 + 0.60 * normalizedKW

        for idx in 0..<3 {
            let t = (elapsed * cyclesPerSecond + Double(idx) / 3.0).truncatingRemainder(dividingBy: 1.0)
            let fadeIn = min(1.0, t / 0.08)
            let fadeOut = min(1.0, (1.0 - t) / 0.06)
            let envelope = min(fadeIn, fadeOut)
            guard envelope > 0.01 else { continue }

            let tailStart = max(0.0, t - 0.16)
            let pulseSeg = path.trimmedPath(from: tailStart, to: t)
            let headSeg = path.trimmedPath(from: max(0.0, t - 0.055), to: t)

            context.stroke(
                pulseSeg,
                with: .color(deepBlue.opacity(0.42 * envelope)),
                style: StrokeStyle(lineWidth: 6.0, lineCap: .round, lineJoin: .round)
            )
            context.stroke(
                pulseSeg,
                with: .color(electricBlue.opacity(0.88 * envelope)),
                style: StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round)
            )
            context.stroke(
                headSeg,
                with: .color(coreWhiteBlue.opacity(0.95 * envelope)),
                style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)
            )

            if let headPt = pulseSeg.currentPoint {
                let orbRect = CGRect(x: headPt.x - 4.5, y: headPt.y - 4.5, width: 9.0, height: 9.0)
                context.fill(
                    Path(ellipseIn: orbRect),
                    with: .radialGradient(
                        Gradient(stops: [
                            .init(color: coreWhiteBlue.opacity(0.95 * envelope), location: 0.0),
                            .init(color: electricBlue.opacity(0.45 * envelope), location: 0.50),
                            .init(color: .clear, location: 1.0)
                        ]),
                        center: headPt,
                        startRadius: 0.5,
                        endRadius: 4.5
                    )
                )
            }
        }

        // Layer C: Delicate upward-drifting socket micro-particles entering the socket ring
        for p in 0..<6 {
            let phase = (elapsed * 0.72 + Double(p) / 6.0).truncatingRemainder(dividingBy: 1.0)
            let xSpread = (Double(p) - 2.5) * 3.4
            let px = socketPt.x + (xSpread - 3.5) * (1.0 - phase) + sin(phase * .pi * 2.0 + Double(p)) * 1.6
            let py = socketPt.y + 13.0 * (1.0 - phase)
            let alpha = sin(phase * .pi) * 0.90
            let radius = 1.0 + (1.0 - phase) * 0.9

            let glowRect = CGRect(x: px - radius * 2.2, y: py - radius * 2.2, width: radius * 4.4, height: radius * 4.4)
            context.fill(Path(ellipseIn: glowRect), with: .color(electricBlue.opacity(alpha * 0.40)))
            let dotRect = CGRect(x: px - radius, y: py - radius, width: radius * 2.0, height: radius * 2.0)
            context.fill(Path(ellipseIn: dotRect), with: .color(coreWhiteBlue.opacity(alpha)))
        }
    }

    private func floorRippleCenter(in size: CGSize) -> CGPoint {
        switch angle {
        case .rear34:
            return CGPoint(x: size.width * 0.515, y: size.height * 0.90)
        case .front34, .side:
            return CGPoint(x: size.width * 0.835, y: size.height * 0.74)
        }
    }

    private func cablePath(in size: CGSize) -> Path {
        let w = size.width
        let h = size.height
        func pt(_ nx: CGFloat, _ ny: CGFloat) -> CGPoint {
            CGPoint(x: w * nx, y: h * ny)
        }

        var path = Path()
        switch angle {
        case .rear34:
            path.move(to: pt(0.620, 1.000))
            path.addCurve(to: pt(0.506, 0.805), control1: pt(0.555, 0.955), control2: pt(0.512, 0.885))
            path.addCurve(to: pt(0.553, 0.576), control1: pt(0.500, 0.720), control2: pt(0.525, 0.610))
        case .front34, .side:
            path.move(to: pt(1.000, 0.735))
            path.addCurve(to: pt(0.862, 0.655), control1: pt(0.925, 0.730), control2: pt(0.880, 0.700))
            path.addCurve(to: pt(0.813, 0.436), control1: pt(0.848, 0.595), control2: pt(0.832, 0.460))
        }
        return path
    }
}

/// Port socket aura differentiating active blue charging, calm steady amber plugged-idle, and cool-white open lid.
internal struct ChargePortStateAuraOverlay: View {
    let angle: VehicleCameraAngle
    let chargingState: ChargingConnectionState
    let isChargePortOpen: Bool
    let isAnimating: Bool
    let electricBlue: Color
    let coreWhiteBlue: Color
    let warningAmber: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isVisible: Bool {
        (angle == .rear34 || angle == .front34) && (chargingState.isCableConnected || isChargePortOpen)
    }

    var body: some View {
        if isVisible {
            let isCharging = chargingState == .charging
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isCharging || !isAnimating || reduceMotion)) { timeline in
                GeometryReader { proxy in
                    let wave = (isCharging && isAnimating && !reduceMotion)
                        ? sinePhase(date: timeline.date, period: 2.1)
                        : 0.5
                    let anchor = angle.chargeSocketAnchor(in: proxy.size)
                    let baseSize = max(32.0, proxy.size.width * 0.092)
                    let scale: CGFloat = isCharging ? (0.92 + 0.14 * wave) : 1.0
                    let opacity: Double = {
                        switch chargingState {
                        case .charging:
                            return 0.58 + 0.42 * wave
                        case .connectedPaused, .completed:
                            return 0.66
                        case .unplugged:
                            return 0.52
                        }
                    }()

                    Circle()
                        .fill(auraGradient(radius: baseSize * 0.5))
                        .frame(width: baseSize, height: baseSize)
                        .scaleEffect(scale)
                        .opacity(opacity)
                        .position(anchor)
                }
            }
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 0.35), value: chargingState)
            .animation(.easeInOut(duration: 0.35), value: isChargePortOpen)
        }
    }

    private func auraGradient(radius: CGFloat) -> RadialGradient {
        let stops: [Gradient.Stop]
        switch chargingState {
        case .charging:
            stops = [
                .init(color: coreWhiteBlue.opacity(0.90), location: 0.0),
                .init(color: electricBlue.opacity(0.46), location: 0.38),
                .init(color: electricBlue.opacity(0.14), location: 0.68),
                .init(color: Color.clear, location: 1.0)
            ]
        case .connectedPaused, .completed:
            stops = [
                .init(color: warningAmber.opacity(0.82), location: 0.0),
                .init(color: warningAmber.opacity(0.36), location: 0.42),
                .init(color: Color.clear, location: 1.0)
            ]
        case .unplugged:
            stops = [
                .init(color: Color.white.opacity(0.75), location: 0.0),
                .init(color: Color.white.opacity(0.24), location: 0.44),
                .init(color: Color.clear, location: 1.0)
            ]
        }
        return RadialGradient(stops: stops, center: .center, startRadius: 1, endRadius: radius)
    }
}

/// Occluded ground-plane crimson perimeter ring rendered behind transparent Light cutouts without baked-in sentry rings.
internal struct SentryFloorRingBackground: View {
    let angle: VehicleCameraAngle
    let sentryRed: Color
    let isDarkMode: Bool
    let isAnimating: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isAnimating || reduceMotion)) { timeline in
            Canvas { context, size in
                let w = size.width
                let h = size.height
                let elapsed = timeline.date.timeIntervalSinceReferenceDate
                let breath = reduceMotion ? 0.65 : (0.5 - 0.5 * cos(elapsed * .pi * 0.85))

                let ellipsePath: Path = {
                    switch angle {
                    case .side:
                        let rect = CGRect(
                            x: (0.51 - 0.45) * w,
                            y: (0.71 - 0.085) * h,
                            width: 0.90 * w,
                            height: 0.17 * h
                        )
                        return Path(ellipseIn: rect)
                    case .rear34:
                        let cx = 0.505 * w
                        let cy = 0.61 * h
                        let rx = 0.48 * w
                        let ry = 0.23 * h
                        let raw = Path(ellipseIn: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2))
                        var transform = CGAffineTransform.identity
                        transform = transform.translatedBy(x: cx, y: cy)
                        transform = transform.rotated(by: 22.0 * .pi / 180.0)
                        return raw.applying(transform)
                    case .front34:
                        let rect = CGRect(
                            x: (0.50 - 0.43) * w,
                            y: (0.72 - 0.095) * h,
                            width: 0.86 * w,
                            height: 0.19 * h
                        )
                        return Path(ellipseIn: rect)
                    }
                }()

                context.stroke(
                    ellipsePath,
                    with: .color(sentryRed.opacity((isDarkMode ? 0.22 : 0.16) + 0.10 * breath)),
                    style: StrokeStyle(lineWidth: 6.0)
                )
                context.stroke(
                    ellipsePath,
                    with: .color(sentryRed.opacity((isDarkMode ? 0.55 : 0.48) + 0.22 * breath)),
                    style: StrokeStyle(lineWidth: 1.5)
                )
            }
        }
        .allowsHitTesting(false)
        .transition(.opacity)
    }
}

/// Subtle armed Sentry accents on top of the studio image (lower DRL scan, wing-mirror camera glint, and rear light bar pulse).
/// Perimeter floor rings are baked into Dark renders / `zeekr7x-hero-sentry` or placed behind transparent Light cutouts.
internal struct SentryArmedOverlay: View {
    let angle: VehicleCameraAngle
    let isActive: Bool
    let isAnimating: Bool
    let sentryRed: Color
    let isDarkMode: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if isActive && angle != .rear34 {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isAnimating || reduceMotion)) { timeline in
                Canvas { context, size in
                    drawSentry(in: &context, size: size, elapsed: timeline.date.timeIntervalSinceReferenceDate)
                }
            }
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    private func drawSentry(in context: inout GraphicsContext, size: CGSize, elapsed: TimeInterval) {
        let w = size.width
        let h = size.height
        let mirrorPulse = reduceMotion ? 0.7 : (0.5 - 0.5 * cos(elapsed * .pi * 1.4))

        switch angle {
        case .front34:
            // Subtle crimson scanning pulse along ONLY the thin lower DRL strip (x: 0.140...0.328, y: 0.524)
            if !reduceMotion {
                let sweep = 0.5 - 0.5 * cos(elapsed * .pi * 0.95)
                let minX = w * 0.140
                let maxX = w * 0.328
                let scanX = minX + (maxX - minX) * sweep
                let scanY = h * 0.524
                let halfSpan = w * 0.032
                let segStart = max(minX, scanX - halfSpan)
                let segEnd = min(maxX, scanX + halfSpan)

                var scanPath = Path()
                scanPath.move(to: CGPoint(x: segStart, y: scanY))
                scanPath.addLine(to: CGPoint(x: segEnd, y: scanY))
                context.stroke(
                    scanPath,
                    with: .linearGradient(
                        Gradient(stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: sentryRed.opacity(isDarkMode ? 0.65 : 0.55), location: 0.30),
                            .init(color: Color(hex: 0xFCA5A5, alpha: isDarkMode ? 0.85 : 0.75), location: 0.50),
                            .init(color: sentryRed.opacity(isDarkMode ? 0.65 : 0.55), location: 0.70),
                            .init(color: .clear, location: 1.0)
                        ]),
                        startPoint: CGPoint(x: segStart, y: scanY),
                        endPoint: CGPoint(x: segEnd, y: scanY)
                    ),
                    style: StrokeStyle(lineWidth: 1.8, lineCap: .round)
                )
            }

            drawCameraGlint(in: &context, at: CGPoint(x: w * 0.544, y: h * 0.410), pulse: mirrorPulse)

        case .side:
            drawCameraGlint(in: &context, at: CGPoint(x: w * 0.376, y: h * 0.420), pulse: mirrorPulse)

        case .rear34:
            break
        }
    }

    private func drawCameraGlint(in context: inout GraphicsContext, at point: CGPoint, pulse: Double) {
        let alphaScale = 0.55 + 0.45 * pulse
        let glintRect = CGRect(x: point.x - 5.5, y: point.y - 5.5, width: 11, height: 11)
        context.fill(
            Path(ellipseIn: glintRect),
            with: .radialGradient(
                Gradient(stops: [
                    .init(color: Color(hex: 0xFCA5A5, alpha: 0.92 * alphaScale), location: 0.0),
                    .init(color: sentryRed.opacity(0.60 * alphaScale), location: 0.45),
                    .init(color: .clear, location: 1.0)
                ]),
                center: point,
                startRadius: 0.5,
                endRadius: 5.5
            )
        )
    }
}

private func sinePhase(date: Date, period: Double) -> Double {
    0.5 - 0.5 * cos(date.timeIntervalSinceReferenceDate * 2.0 * .pi / period)
}

private extension VehicleCameraAngle {
    func chargeSocketAnchor(in size: CGSize) -> CGPoint {
        switch self {
        case .rear34:
            return CGPoint(x: size.width * 0.553, y: size.height * 0.576)
        case .front34, .side:
            return CGPoint(x: size.width * 0.813, y: size.height * 0.436)
        }
    }
}
