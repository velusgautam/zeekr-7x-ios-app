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
                    store.setCameraAngle(newAngle)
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
        let snapshot = VehicleStateMachine.stageSnapshot(
            for: store.state,
            angle: angle,
            isDarkMode: isNight,
            assetExists: NordicAssetImage.exists(named:)
        )

        return ZStack {
            if !snapshot.isFullDarkStudio {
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

                if isNight {
                    // 2. Subtle Nordic Studio Floor Horizon & Pine Glow (Dark transparent fallback only)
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
                }
            }

            // 3. Unified 16:9 Studio Vehicle + Image-Space Ground Shadow & Overlays (identical scale & framing in Light & Dark)
            ZStack {
                if !snapshot.isFullDarkStudio {
                    VehicleGroundShadowView(angle: angle, isDarkMode: isNight)
                }

                Group {
                    if snapshot.isFullDarkStudio {
                        NordicAssetImage(snapshot.assetName, contentMode: .fit)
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
                        NordicAssetImage(snapshot.assetName, contentMode: .fit)
                            .brightness(isNight ? -0.03 : 0.0)
                            .contrast(isNight ? 1.05 : 1.0)
                            .background {
                                if snapshot.overlays.showsSentryFloorRingFallback {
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
                .id(snapshot.assetName)
                .transition(.opacity)
                .animation(NordicAnimation.nordicEase(duration: 0.36), value: snapshot.assetName)

                // Image-Space Dynamic Overlays (outside .id(snapshot.assetName) so state crossfades don't reset animations)
                imageSpaceOverlays(for: angle, isDarkMode: isNight, overlays: snapshot.overlays)

                // Matrix LED DRL Flash & Climate Mist locked to 16:9 image bounds
                GeometryReader { imgProxy in
                    let imgSize = imgProxy.size
                    ZStack {
                        drlOverlay(in: imgSize, angle: angle)

                        ClimateMistOverlay(
                            isActive: snapshot.overlays.showsClimateMist,
                            isHeating: snapshot.overlays.isClimateHeatingMist,
                            isAnimating: isAngleAnimating(angle),
                            primaryColor: snapshot.overlays.isClimateHeatingMist ? palette.heatMistPrimary : palette.coolMistPrimary,
                            secondaryColor: snapshot.overlays.isClimateHeatingMist ? palette.heatMistSecondary : palette.coolMistSecondary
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
    private func imageSpaceOverlays(for angle: VehicleCameraAngle, isDarkMode: Bool, overlays: VehicleOverlaySet) -> some View {
        let canAnimate = isAngleAnimating(angle)
        ZStack {
            ElectricCableFlowOverlay(
                angle: angle,
                isActive: overlays.showsCableFlow,
                isAnimating: canAnimate,
                chargePowerKW: store.state.liveChargePowerKW,
                isDarkMode: isDarkMode,
                electricBlue: palette.chargingBlue,
                deepBlue: palette.chargingBlueDeep,
                coreWhiteBlue: palette.chargingBlueCore
            )
            ChargePortStateAuraOverlay(
                angle: angle,
                auraMode: overlays.portAuraMode,
                isAnimating: canAnimate,
                chargePowerKW: store.state.liveChargePowerKW,
                isDarkMode: isDarkMode,
                electricBlue: palette.chargingBlue,
                warningAmber: palette.warningAmber
            )
            SentryArmedOverlay(
                angle: angle,
                isActive: overlays.showsSentryAccents,
                isAnimating: canAnimate,
                sentryRed: palette.sentryRed,
                isDarkMode: isDarkMode
            )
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

private func chargingPulseCyclesPerSecond(for chargePowerKW: Double) -> Double {
    let normalizedKW = min(1.0, max(0.0, (chargePowerKW - 7.0) / 143.0))
    return 0.28 + 0.30 * normalizedKW
}

/// Realistic, luxury specular energy micro-glints gliding along the exact charging cable centerline
/// and dissolving into the plug handle collar (zero static blue line, zero bubbles, zero round-cap blobs).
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

    var body: some View {
        if isActive {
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
        guard !reduceMotion else { return }

        let path = cablePath(in: size)
        let cyclesPerSecond = chargingPulseCyclesPerSecond(for: chargePowerKW)
        let pulseSpan = 0.11
        let sliceCount = 14

        var glowCtx = context
        glowCtx.blendMode = isDarkMode ? .plusLighter : .normal

        // Two widely spaced specular micro-glints gliding smoothly INTO the handle collar
        for idx in 0..<2 {
            let t = (elapsed * cyclesPerSecond + Double(idx) * 0.5).truncatingRemainder(dividingBy: 1.0)
            let fadeIn = min(1.0, t / 0.14)
            let fadeOut = min(1.0, (1.0 - t) / 0.12)
            let rawEnv = min(fadeIn, fadeOut)
            let env = rawEnv * rawEnv * (3.0 - 2.0 * rawEnv)
            guard env > 0.01 else { continue }

            let tailStart = max(0.0, t - pulseSpan)
            let activeSpan = t - tailStart
            guard activeSpan > 0.002 else { continue }

            for step in 0..<sliceCount {
                let s0 = tailStart + activeSpan * (Double(step) / Double(sliceCount))
                let s1 = tailStart + activeSpan * (Double(step + 1) / Double(sliceCount))
                guard s1 > s0 else { continue }

                let u = (Double(step) + 0.5) / Double(sliceCount)
                let profile = pow(u, 1.8) * sin(u * .pi)
                guard profile > 0.01 else { continue }

                // Slightly overlap each micro-slice to avoid hairline seams between segments
                let seg = path.trimmedPath(from: max(0.0, s0 - 0.002), to: min(1.0, s1 + 0.002))

                glowCtx.stroke(
                    seg,
                    with: .color(deepBlue.opacity((isDarkMode ? 0.18 : 0.12) * profile * env)),
                    style: StrokeStyle(lineWidth: 2.2 * (0.45 + 0.55 * profile), lineCap: .round, lineJoin: .round)
                )
                glowCtx.stroke(
                    seg,
                    with: .color(electricBlue.opacity((isDarkMode ? 0.62 : 0.68) * profile * env)),
                    style: StrokeStyle(lineWidth: 1.15 * (0.35 + 0.65 * profile), lineCap: .round, lineJoin: .round)
                )
                if profile > 0.45 {
                    let peakFactor = (profile - 0.45) / 0.55
                    glowCtx.stroke(
                        seg,
                        with: .color(coreWhiteBlue.opacity((isDarkMode ? 0.45 : 0.32) * peakFactor * env)),
                        style: StrokeStyle(lineWidth: 0.70, lineCap: .round, lineJoin: .round)
                    )
                }
            }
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
        case .front34:
            path.move(to: pt(1.000, 0.731))
            path.addCurve(to: pt(0.916, 0.732), control1: pt(0.960, 0.731), control2: pt(0.936, 0.734))
            path.addCurve(to: pt(0.856, 0.638), control1: pt(0.882, 0.728), control2: pt(0.863, 0.692))
            path.addCurve(to: pt(0.834, 0.456), control1: pt(0.849, 0.585), control2: pt(0.842, 0.515))
        case .side:
            path.move(to: pt(1.000, 0.765))
            path.addCurve(to: pt(0.873, 0.765), control1: pt(0.945, 0.765), control2: pt(0.905, 0.765))
            path.addCurve(to: pt(0.797, 0.682), control1: pt(0.840, 0.763), control2: pt(0.813, 0.739))
            path.addCurve(to: pt(0.761, 0.482), control1: pt(0.784, 0.632), control2: pt(0.773, 0.552))
        case .rear34:
            path.move(to: pt(0.625, 1.000))
            path.addCurve(to: pt(0.511, 0.838), control1: pt(0.580, 0.960), control2: pt(0.531, 0.920))
            path.addCurve(to: pt(0.526, 0.618), control1: pt(0.501, 0.785), control2: pt(0.502, 0.700))
        }
        return path
    }
}

/// Tight socket LED reception breath synchronized to the exact arrival phase of each cable micro-glint.
internal struct ChargePortStateAuraOverlay: View {
    let angle: VehicleCameraAngle
    let auraMode: VehiclePortAuraMode
    let isAnimating: Bool
    let chargePowerKW: Double
    let isDarkMode: Bool
    let electricBlue: Color
    let warningAmber: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if auraMode != .none {
            let isCharging = auraMode == .charging
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isCharging || !isAnimating || reduceMotion)) { timeline in
                GeometryReader { proxy in
                    let arrivalWave: Double = {
                        guard isCharging && isAnimating && !reduceMotion else { return 0.35 }
                        let elapsed = timeline.date.timeIntervalSinceReferenceDate
                        let cyclesPerSecond = chargingPulseCyclesPerSecond(for: chargePowerKW)
                        let phase = (elapsed * cyclesPerSecond).truncatingRemainder(dividingBy: 1.0)
                        // Peak softly just after each glint enters the plug collar (0.04 & 0.54)
                        func peak(at center: Double) -> Double {
                            var dist = abs(phase - center)
                            if dist > 0.5 { dist = 1.0 - dist }
                            return exp(-pow(dist / 0.14, 2.0))
                        }
                        return min(1.0, peak(at: 0.04) + peak(at: 0.54))
                    }()

                    let anchor = angle.chargeSocketAnchor(in: proxy.size)
                    let baseSize = max(14.0, proxy.size.width * 0.036)
                    let scale: CGFloat = isCharging ? (0.96 + 0.06 * arrivalWave) : 1.0
                    let opacity: Double = {
                        switch auraMode {
                        case .charging:
                            return 0.10 + 0.24 * arrivalWave
                        case .connectedIdle:
                            return 0.28
                        case .portOpen:
                            return 0.20
                        case .none:
                            return 0.0
                        }
                    }()

                    Circle()
                        .fill(auraGradient(radius: baseSize * 0.5))
                        .frame(width: baseSize, height: baseSize)
                        .scaleEffect(scale)
                        .opacity(opacity)
                        .blendMode(isDarkMode ? .plusLighter : .normal)
                        .position(anchor)
                }
            }
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 0.35), value: auraMode)
        }
    }

    private func auraGradient(radius: CGFloat) -> RadialGradient {
        let stops: [Gradient.Stop]
        switch auraMode {
        case .charging:
            stops = [
                .init(color: electricBlue.opacity(0.42), location: 0.0),
                .init(color: electricBlue.opacity(0.16), location: 0.48),
                .init(color: Color.clear, location: 1.0)
            ]
        case .connectedIdle:
            stops = [
                .init(color: warningAmber.opacity(0.46), location: 0.0),
                .init(color: warningAmber.opacity(0.18), location: 0.48),
                .init(color: Color.clear, location: 1.0)
            ]
        case .portOpen, .none:
            stops = [
                .init(color: Color.white.opacity(0.40), location: 0.0),
                .init(color: Color.white.opacity(0.14), location: 0.48),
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

/// Image-space layered studio floor shadow anchored to the exact normalized tire contact points
/// of each camera angle, eliminating the floating gap on Light-mode transparent cutouts.
internal struct VehicleGroundShadowView: View {
    let angle: VehicleCameraAngle
    let isDarkMode: Bool

    var body: some View {
        let spec = VehicleAngleGeometry.forAngle(angle).groundShadow
        let ink = isDarkMode ? Color.black : Color(hex: 0x0E1512)

        Canvas { context, size in
            drawLayer(spec.ambientEllipses, in: &context, size: size, ink: ink, blurRadius: size.width * 0.022)
            drawLayer(spec.underbodyEllipses, in: &context, size: size, ink: ink, blurRadius: size.width * 0.011)
            drawLayer(spec.tireContacts, in: &context, size: size, ink: ink, blurRadius: size.width * 0.0045)
        }
        .allowsHitTesting(false)
    }

    private func drawLayer(
        _ ellipses: [GroundShadowEllipse],
        in context: inout GraphicsContext,
        size: CGSize,
        ink: Color,
        blurRadius: CGFloat
    ) {
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: blurRadius))
            for ellipse in ellipses {
                let cx = ellipse.center.x * size.width
                let cy = ellipse.center.y * size.height
                let ew = ellipse.size.width * size.width
                let eh = ellipse.size.height * size.height
                let opacityScale = isDarkMode ? 1.25 : 1.0
                let peak = min(1.0, ellipse.opacity * opacityScale)

                var ellipseCtx = layer
                ellipseCtx.translateBy(x: cx, y: cy)
                ellipseCtx.rotate(by: .degrees(ellipse.rotationDegrees))
                ellipseCtx.scaleBy(x: max(1, ew / 2.0), y: max(1, eh / 2.0))
                ellipseCtx.fill(
                    Path(ellipseIn: CGRect(x: -1, y: -1, width: 2, height: 2)),
                    with: .radialGradient(
                        Gradient(stops: [
                            .init(color: ink.opacity(peak), location: 0.0),
                            .init(color: ink.opacity(peak * 0.62), location: 0.48),
                            .init(color: .clear, location: 1.0)
                        ]),
                        center: .zero,
                        startRadius: 0,
                        endRadius: 1.0
                    )
                )
            }
        }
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
            return CGPoint(x: size.width * 0.557, y: size.height * 0.578)
        case .front34:
            return CGPoint(x: size.width * 0.812, y: size.height * 0.448)
        case .side:
            return CGPoint(x: size.width * 0.752, y: size.height * 0.455)
        }
    }
}
