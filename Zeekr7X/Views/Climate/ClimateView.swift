import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

// MARK: - Normalized Spatial Cabin Coordinates (779:1024 Overhead Cabin Geometry)

private enum CabinSpatialLayout {
    static let aspectRatio: CGFloat = 779.0 / 1024.0

    static let windshieldDefrost = CGPoint(x: 0.50, y: 0.085)
    static let dashboardVentsLeft = CGPoint(x: 0.30, y: 0.145)
    static let dashboardVentsRight = CGPoint(x: 0.70, y: 0.145)

    static let steeringWheel = CGPoint(x: 0.299, y: 0.196)
    static let driverSeat = CGPoint(x: 0.302, y: 0.340)
    static let passengerSeat = CGPoint(x: 0.695, y: 0.340)
    static let rearLeftSeat = CGPoint(x: 0.305, y: 0.680)
    static let rearRightSeat = CGPoint(x: 0.695, y: 0.680)
}

// MARK: - Climate Screen

/// Unified Nordic Spatial Cabin climate experience:
/// - Seamless `3:4` top-down 2026 Zeekr 7X Privilege AWD cabin stage that automatically displays
///   photorealistic Nano Banana renders (`zeekr7x-cabin-overhead-dark` / `zeekr7x-cabin-overhead-light`)
///   when bundled, or a high-detail architectural Charcoal Black Nappa fallback aligned 1:1 to the same coordinates.
/// - Dynamic thermal overlay (airflow shimmer, defrost glow, wheel halo, and seat thermal auras).
/// - Precision frosted-glass spatial controls (`0 -> 1 -> 2 -> 3 -> 0` direct cycle) over steering wheel & all 4 seats.
/// - Thermal spectrum target temperature card (`16.0°C – 28.0°C`) and balanced 3-button action dock.
public struct ClimateView: View {
    @Environment(VehicleStore.self) private var store
    @Environment(\.nordicPalette) private var palette
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var draftTempC: Double = 21.0
    @State private var isDraggingTemp = false
    @State private var isVisible = false

    private let minTempC: Double = 16.0
    private let midTempC: Double = 22.0
    private let maxTempC: Double = 28.0

    private var displayedTempC: Double {
        isDraggingTemp ? draftTempC : store.state.driverTempC
    }

    private var activeComfortZoneCount: Int {
        var count = store.state.steeringWheelHeatLevel > 0 ? 1 : 0
        for zone in SeatZone.allCases where store.state.seatComfort(for: zone) != .off {
            count += 1
        }
        return count
    }

    private var climateIntentLabel: String {
        guard store.state.isClimateActive else { return "Climate standby" }
        let delta = displayedTempC - store.state.interiorTempC
        if delta > 0.5 { return "Heating cabin" }
        if delta < -0.5 { return "Cooling cabin" }
        return "Maintaining target"
    }

    private var climateIntentColor: Color {
        guard store.state.isClimateActive else { return palette.textTertiary }
        let delta = displayedTempC - store.state.interiorTempC
        if delta > 0.5 { return palette.heatAccent }
        if delta < -0.5 { return palette.chargingBlue }
        return palette.accentPine
    }

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            NordicNavHeader(title: "Climate") {
                climateStatusPill
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: NordicSpacing.md) {
                    // 1. Live Cabin Telemetry Strip
                    liveTelemetryStrip

                    // 2. Immersive Seamless 3:4 Spatial Cabin Stage
                    spatialCabinStage

                    // 3. Thermal Spectrum Target Temperature Card (16.0°C – 28.0°C)
                    temperatureSpectrumCard

                    // 4. Balanced 3-Button Circular Action Dock
                    bottomActionDock

                    // 5. Cold-Weather Battery Preconditioning Card
                    batteryPreconditioningCard
                }
                .nordicReadableWidth()
                .padding(.horizontal, NordicSpacing.horizontalMargin)
                .padding(.top, NordicSpacing.xs)
                .padding(.bottom, NordicSpacing.bottomSafeScroll)
            }
            .frame(maxWidth: .infinity)
            .refreshable {
                await store.refreshStatusAsync(forceFresh: true)
            }
        }
        .background(palette.bgPrimary.ignoresSafeArea())
        .nordicHideNavigationBar()
        .onAppear {
            isVisible = true
            draftTempC = min(maxTempC, max(minTempC, store.state.driverTempC))
        }
        .onDisappear {
            isVisible = false
        }
        .onChange(of: store.state.driverTempC) { _, newValue in
            if !isDraggingTemp {
                draftTempC = min(maxTempC, max(minTempC, newValue))
            }
        }
    }

    // MARK: - Header Status Pill

    private var climateStatusPill: some View {
        let isActive = store.state.isClimateActive
        return NordicStatusPill(
            text: isActive ? "Active · \(String(format: "%.1f", displayedTempC))°C" : "Standby",
            tint: palette.accentPine,
            isHighlighted: isActive,
            softBackground: palette.accentPineSoft,
            borderTint: palette.accentPineBorder
        )
    }

    // MARK: - 1. Live Cabin Telemetry Strip

    private var liveTelemetryStrip: some View {
        let interiorText = String(format: "%.1f°C", store.state.interiorTempC)
        let exteriorText = String(format: "%.1f°C", store.state.exteriorTempC)

        return HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "thermometer.medium")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.accentPine)

                Text("Interior \(interiorText)")
                    .foregroundStyle(palette.textPrimary)

                Text("·")
                    .foregroundStyle(palette.textTertiary)

                Text("Outside \(exteriorText)")
                    .foregroundStyle(palette.textSecondary)
            }
            .font(.system(size: 11.5, weight: .medium))
            .nordicTabular()
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                Capsule(style: .continuous)
                    .fill(palette.bgElevated)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(palette.borderHairline, lineWidth: 1)
            )

            Spacer(minLength: 8)

            if store.state.isDefrostActive {
                HStack(spacing: 4) {
                    Image(systemName: "windshield.front.and.heat.waves")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("Defrost")
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(palette.heatAccent)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(palette.heatAccentSoft))
                .overlay(Capsule().strokeBorder(palette.heatAccentBorder, lineWidth: 1))
                .transition(.opacity.combined(with: .scale(scale: 0.94)))
            } else if activeComfortZoneCount > 0 {
                Text("\(activeComfortZoneCount) active")
                    .font(.system(size: 11, weight: .semibold))
                    .nordicTabular()
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(palette.accentPine)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(palette.accentPineSoft))
                    .overlay(Capsule().strokeBorder(palette.accentPineBorder, lineWidth: 1))
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
            }
        }
        .frame(minHeight: 30)
        .accessibilityElement(children: .combine)
        .animation(reduceMotion ? nil : NordicAnimation.snappyEase, value: store.state.isDefrostActive)
        .animation(reduceMotion ? nil : NordicAnimation.snappyEase, value: activeComfortZoneCount)
    }

    // MARK: - 2. Seamless Spatial Cabin Stage

    private var spatialCabinStage: some View {
        let isNight = palette.mode == .night
        let wheelLevel = store.state.steeringWheelHeatLevel
        let driverComfort = store.state.seatComfort(for: .driver)
        let passengerComfort = store.state.seatComfort(for: .passenger)
        let rearLeftComfort = store.state.seatComfort(for: .rearLeft)
        let rearRightComfort = store.state.seatComfort(for: .rearRight)

        let customAssetName = isNight ? "zeekr7x-cabin-overhead-dark" : "zeekr7x-cabin-overhead-light"
        let hasPhotorealCabin = NordicAssetImage.exists(named: customAssetName)

        return GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            ZStack {
                // Base Layer: Photoreal Overhead Cabin Render (Light / Dark) or Architectural Fallback
                if hasPhotorealCabin {
                    NordicAssetImage(customAssetName, contentMode: .fill)
                        .frame(width: w, height: h)
                        .clipped()
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0.0),
                                    .init(color: .black, location: 0.03),
                                    .init(color: .black, location: 0.97),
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
                                    .init(color: .black, location: 0.04),
                                    .init(color: .black, location: 0.96),
                                    .init(color: .clear, location: 1.0)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                } else {
                    SculptedNappaCabinArtwork(
                        isNight: isNight,
                        isDefrostActive: store.state.isDefrostActive,
                        wheelHeatLevel: wheelLevel,
                        driverComfort: driverComfort,
                        passengerComfort: passengerComfort,
                        rearLeftComfort: rearLeftComfort,
                        rearRightComfort: rearRightComfort,
                        heatAccent: palette.heatAccent,
                        ventAccent: palette.chargingBlue
                    )
                }

                // Dynamic Thermal Overlay (Airflow Shimmer, Defrost Arc, Wheel Halo, Seat Auras)
                PhotorealCabinThermalOverlay(
                    isNight: isNight,
                    isAnimating: isVisible && scenePhase == .active && !reduceMotion,
                    isClimateActive: store.state.isClimateActive,
                    isDefrostActive: store.state.isDefrostActive,
                    airflowColor: climateIntentColor,
                    wheelHeatLevel: wheelLevel,
                    driverComfort: driverComfort,
                    passengerComfort: passengerComfort,
                    rearLeftComfort: rearLeftComfort,
                    rearRightComfort: rearRightComfort,
                    heatAccent: palette.heatAccent,
                    ventAccent: palette.chargingBlue
                )
                .allowsHitTesting(false)

                // Minimal Floating Spatial Controls (0 -> 1 -> 2 -> 3 -> 0)
                // 1. Steering Wheel Heater
                minimalThermalControl(
                    icon: "steeringwheel",
                    iconSize: 16,
                    level: wheelLevel,
                    activeColor: palette.heatAccent,
                    barWidth: 7,
                    accessibilityTitle: "Steering wheel heater"
                ) {
                    let next = (wheelLevel + 1) % 4
                    store.setSteeringWheelHeat(level: next)
                }
                .position(
                    x: w * CabinSpatialLayout.steeringWheel.x,
                    y: h * CabinSpatialLayout.steeringWheel.y
                )

                // 2. Driver Seat Dual Controls (Heat + Vent side-by-side)
                frontSeatMinimalControls(
                    zoneName: "Driver seat",
                    comfort: driverComfort,
                    onTapHeat: {
                        let next = (driverComfort.heatLevel + 1) % 4
                        store.setSeatComfort(
                            zone: .driver,
                            state: next == 0 ? .off : .heating(level: next)
                        )
                    },
                    onTapVent: {
                        let next = (driverComfort.ventLevel + 1) % 4
                        store.setSeatComfort(
                            zone: .driver,
                            state: next == 0 ? .off : .ventilation(level: next)
                        )
                    }
                )
                .position(
                    x: w * CabinSpatialLayout.driverSeat.x,
                    y: h * CabinSpatialLayout.driverSeat.y
                )

                // 3. Passenger Seat Dual Controls (Heat + Vent side-by-side)
                frontSeatMinimalControls(
                    zoneName: "Passenger seat",
                    comfort: passengerComfort,
                    onTapHeat: {
                        let next = (passengerComfort.heatLevel + 1) % 4
                        store.setSeatComfort(
                            zone: .passenger,
                            state: next == 0 ? .off : .heating(level: next)
                        )
                    },
                    onTapVent: {
                        let next = (passengerComfort.ventLevel + 1) % 4
                        store.setSeatComfort(
                            zone: .passenger,
                            state: next == 0 ? .off : .ventilation(level: next)
                        )
                    }
                )
                .position(
                    x: w * CabinSpatialLayout.passengerSeat.x,
                    y: h * CabinSpatialLayout.passengerSeat.y
                )

                // 4. Rear Left Seat Heater
                minimalThermalControl(
                    icon: "flame.fill",
                    iconSize: 16,
                    level: rearLeftComfort.heatLevel,
                    activeColor: palette.heatAccent,
                    barWidth: 7,
                    accessibilityTitle: "Rear left seat heater"
                ) {
                    let next = (rearLeftComfort.heatLevel + 1) % 4
                    store.setSeatComfort(
                        zone: .rearLeft,
                        state: next == 0 ? .off : .heating(level: next)
                    )
                }
                .position(
                    x: w * CabinSpatialLayout.rearLeftSeat.x,
                    y: h * CabinSpatialLayout.rearLeftSeat.y
                )

                // 5. Rear Right Seat Heater
                minimalThermalControl(
                    icon: "flame.fill",
                    iconSize: 16,
                    level: rearRightComfort.heatLevel,
                    activeColor: palette.heatAccent,
                    barWidth: 7,
                    accessibilityTitle: "Rear right seat heater"
                ) {
                    let next = (rearRightComfort.heatLevel + 1) % 4
                    store.setSeatComfort(
                        zone: .rearRight,
                        state: next == 0 ? .off : .heating(level: next)
                    )
                }
                .position(
                    x: w * CabinSpatialLayout.rearRightSeat.x,
                    y: h * CabinSpatialLayout.rearRightSeat.y
                )
            }
        }
        .aspectRatio(CabinSpatialLayout.aspectRatio, contentMode: .fit)
        .frame(maxWidth: .infinity, maxHeight: 404)
    }

    // MARK: - Minimal Floating Spatial Controls

    private var inactiveSpatialIconColor: Color {
        palette.mode == .night
            ? Color(hex: 0xD8E0DC, alpha: 0.78)
            : Color(hex: 0x5B6660, alpha: 0.85)
    }

    private var inactiveSpatialBarColor: Color {
        palette.mode == .night
            ? Color.white.opacity(0.22)
            : Color(hex: 0x111614, alpha: 0.28)
    }

    private func minimalThermalControl(
        icon: String,
        iconSize: CGFloat,
        level: Int,
        activeColor: Color,
        barWidth: CGFloat = 7,
        hitWidth: CGFloat = 44,
        accessibilityTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        let isNight = palette.mode == .night
        let isActive = level > 0
        let glowIntensity = isActive ? (0.35 + Double(level) * 0.18) : 0.0

        return Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: iconSize, weight: .semibold))
                    .foregroundStyle(isActive ? activeColor : inactiveSpatialIconColor)
                    .shadow(
                        color: isActive
                            ? activeColor.opacity(glowIntensity)
                            : (isNight ? Color.black.opacity(0.55) : Color.white.opacity(0.85)),
                        radius: isActive ? 6 : 2,
                        y: isActive ? 0 : 1
                    )

                threeLevelBars(level: level, activeColor: activeColor, barWidth: barWidth)
            }
            .frame(width: hitWidth, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(NordicPressScaleStyle())
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: level)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(level > 0 ? "Level \(level)" : "Off")
    }

    private func frontSeatMinimalControls(
        zoneName: String,
        comfort: SeatComfortState,
        onTapHeat: @escaping () -> Void,
        onTapVent: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 4) {
            minimalThermalControl(
                icon: "flame.fill",
                iconSize: 15,
                level: comfort.heatLevel,
                activeColor: palette.heatAccent,
                barWidth: 6.5,
                hitWidth: 44,
                accessibilityTitle: "\(zoneName) heating",
                action: onTapHeat
            )

            minimalThermalControl(
                icon: "wind",
                iconSize: 15,
                level: comfort.ventLevel,
                activeColor: palette.chargingBlue,
                barWidth: 6.5,
                hitWidth: 44,
                accessibilityTitle: "\(zoneName) ventilation",
                action: onTapVent
            )
        }
    }

    private func threeLevelBars(level: Int, activeColor: Color, barWidth: CGFloat = 7) -> some View {
        HStack(spacing: 2.5) {
            ForEach(1...3, id: \.self) { step in
                Capsule(style: .continuous)
                    .fill(step <= level ? activeColor : inactiveSpatialBarColor)
                    .frame(width: barWidth, height: 2.5)
                    .shadow(
                        color: step <= level ? activeColor.opacity(0.45) : Color.clear,
                        radius: 3
                    )
            }
        }
    }

    // MARK: - 3. Thermal Spectrum Target Temperature Card

    private var temperatureSpectrumCard: some View {
        let temp = displayedTempC
        let isAtMin = temp <= minTempC + 0.01
        let isAtMax = temp >= maxTempC - 0.01

        return VStack(spacing: 14) {
            HStack(spacing: 10) {
                Button {
                    let next = max(minTempC, ((temp - 0.5) * 2.0).rounded() / 2.0)
                    draftTempC = next
                    if abs(next - store.state.driverTempC) >= 0.05 {
                        store.setCabinTemperature(celsius: next)
                    }
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(palette.bgSurface))
                        .overlay(Circle().strokeBorder(palette.borderSubtle, lineWidth: 1))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(NordicPressScaleStyle())
                .disabled(isAtMin)
                .opacity(isAtMin ? 0.35 : 1.0)
                .accessibilityLabel("Decrease cabin temperature")

                Spacer(minLength: 4)

                VStack(spacing: 2) {
                    Text("\(String(format: "%.1f", temp))°C")
                        .font(NordicFont.scaled(.largeTitle, weight: .semibold))
                        .tracking(-0.8)
                        .nordicTabular()
                        .foregroundStyle(palette.textPrimary)
                        .contentTransition(.numericText(value: temp))

                    Text(climateIntentLabel)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(climateIntentColor)
                }
                .lineLimit(1)

                Spacer(minLength: 4)

                Button {
                    let next = min(maxTempC, ((temp + 0.5) * 2.0).rounded() / 2.0)
                    draftTempC = next
                    if abs(next - store.state.driverTempC) >= 0.05 {
                        store.setCabinTemperature(celsius: next)
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(palette.bgSurface))
                        .overlay(Circle().strokeBorder(palette.borderSubtle, lineWidth: 1))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(NordicPressScaleStyle())
                .disabled(isAtMax)
                .opacity(isAtMax ? 0.35 : 1.0)
                .accessibilityLabel("Increase cabin temperature")
            }

            // Draggable Thermal Spectrum Track (16.0°C – 28.0°C)
            VStack(spacing: 6) {
                ThermalSpectrumSlider(
                    temperature: $draftTempC,
                    isDragging: $isDraggingTemp,
                    range: minTempC...maxTempC,
                    step: 0.5
                ) { committedTemp in
                    if abs(committedTemp - store.state.driverTempC) >= 0.05 {
                        store.setCabinTemperature(celsius: committedTemp)
                    }
                }

                HStack {
                    Text("\(Int(minTempC))°")
                    Spacer()
                    Text("\(Int(midTempC))°")
                    Spacer()
                    Text("\(Int(maxTempC))°")
                }
                .font(.system(size: 10.5, weight: .medium))
                .nordicTabular()
                .foregroundStyle(palette.textTertiary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 15)
        .nordicCard()
    }

    // MARK: - 4. Balanced 3-Button Circular Action Dock

    private var bottomActionDock: some View {
        let isDefrost = store.state.isDefrostActive
        let isClimateOn = store.state.isClimateActive
        let hasActiveZones = activeComfortZoneCount > 0
        let hasHeatingZones = store.state.steeringWheelHeatLevel > 0 ||
            SeatZone.allCases.contains { store.state.seatComfort(for: $0).heatLevel > 0 }
        let hasOnlyVentilation = hasActiveZones && !hasHeatingZones

        return HStack(alignment: .bottom, spacing: 0) {
            // Left: Front Windshield Defrost
            dockCircularButton(
                icon: "windshield.front.and.heat.waves",
                label: "Defrost",
                accessibilityValueText: isDefrost ? "On" : "Off",
                size: 52,
                iconSize: 19,
                isActive: isDefrost,
                activeTint: palette.heatAccent,
                activeFill: palette.heatAccentSoft,
                activeBorder: palette.heatAccentBorder
            ) {
                store.toggleDefrost()
            }
            .frame(maxWidth: .infinity)

            // Center: Primary Climate Power Orb
            dockCircularButton(
                icon: "power",
                label: isClimateOn ? "Climate On" : "Climate Off",
                accessibilityLabelText: "Climate control",
                accessibilityValueText: isClimateOn ? "On" : "Off",
                size: 66,
                iconSize: 23,
                isActive: isClimateOn,
                activeTint: palette.accentPine,
                activeFill: palette.accentPineSoft,
                activeBorder: palette.accentPineBorder,
                hasAmbientGlow: true
            ) {
                store.toggleClimate()
            }
            .frame(maxWidth: .infinity)

            // Right: Warm All / Seats Off Smart Toggle
            dockCircularButton(
                icon: hasActiveZones ? "xmark" : "sun.max.fill",
                label: hasActiveZones ? "Seats Off" : "Warm All",
                accessibilityValueText: hasActiveZones ? "Turn off all active seat zones" : "Heat seats and steering wheel",
                size: 52,
                iconSize: 18,
                isActive: hasActiveZones,
                activeTint: hasOnlyVentilation ? palette.chargingBlue : palette.heatAccent,
                activeFill: hasOnlyVentilation ? palette.chargingBlueSoft : palette.heatAccentSoft,
                activeBorder: hasOnlyVentilation ? palette.chargingBlue.opacity(0.35) : palette.heatAccentBorder
            ) {
                if hasActiveZones {
                    store.clearAllSeatComfort()
                } else {
                    store.activateWarmAll()
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.top, 2)
        .padding(.bottom, 2)
    }

    // MARK: - 5. Cold-Weather Battery Preconditioning

    private var batteryPreconditioningCard: some View {
        let isPreheating = store.state.isBatteryPreconditioningActive
        let thresholdInt = Int(store.automationSettings.batteryPreconditioningThresholdC.rounded())
        let isAtMinThreshold = thresholdInt <= 0
        let isAtMaxThreshold = thresholdInt >= 15
        let autoBinding = Binding<Bool>(
            get: { store.automationSettings.autoBatteryPreconditioningEnabled },
            set: { store.setAutoBatteryPreconditioningEnabled($0) }
        )

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Image(systemName: "battery.100percent.bolt")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(isPreheating ? palette.heatAccent : palette.textSecondary)
                        Text("Battery Preconditioning")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                    }
                    Text(
                        isPreheating
                            ? "Heating HV battery for cold weather"
                            : "Standby · Outside \(String(format: "%.1f", store.state.exteriorTempC))°C"
                    )
                    .font(.system(size: 11.5))
                    .nordicTabular()
                    .foregroundStyle(isPreheating ? palette.heatAccent : palette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                }

                Spacer(minLength: 8)

                Button {
                    store.toggleBatteryPreconditioning()
                } label: {
                    Text(isPreheating ? "On" : "Off")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .foregroundStyle(isPreheating ? palette.heatAccent : palette.textPrimary)
                        .frame(minWidth: 52, minHeight: 34)
                        .background(Capsule().fill(isPreheating ? palette.heatAccentSoft : palette.bgSurface))
                        .overlay(
                            Capsule().strokeBorder(
                                isPreheating ? palette.heatAccentBorder : palette.borderSubtle,
                                lineWidth: 1
                            )
                        )
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(NordicPressScaleStyle())
                .accessibilityLabel("Battery Preconditioning")
                .accessibilityValue(isPreheating ? "On" : "Off")
            }

            NordicHairline()

            HStack(spacing: 8) {
                Toggle(isOn: autoBinding) {
                    Text("Auto-start below \(thresholdInt)°C")
                        .font(.system(size: 12.5, weight: .medium))
                        .nordicTabular()
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .tint(palette.accentPine)

                HStack(spacing: 4) {
                    Button {
                        store.setBatteryPreconditioningThresholdC(store.automationSettings.batteryPreconditioningThresholdC - 1)
                    } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 11, weight: .bold))
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(palette.bgSurface))
                            .overlay(Circle().strokeBorder(palette.borderHairline, lineWidth: 1))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(NordicPressScaleStyle())
                    .disabled(isAtMinThreshold)
                    .opacity(isAtMinThreshold ? 0.35 : 1.0)
                    .accessibilityLabel("Decrease auto-start threshold")

                    Button {
                        store.setBatteryPreconditioningThresholdC(store.automationSettings.batteryPreconditioningThresholdC + 1)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .bold))
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(palette.bgSurface))
                            .overlay(Circle().strokeBorder(palette.borderHairline, lineWidth: 1))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(NordicPressScaleStyle())
                    .disabled(isAtMaxThreshold)
                    .opacity(isAtMaxThreshold ? 0.35 : 1.0)
                    .accessibilityLabel("Increase auto-start threshold")
                }
                .foregroundStyle(palette.textSecondary)
            }
        }
        .padding(14)
        .nordicCard(borderColor: isPreheating ? palette.heatAccentBorder : palette.borderHairline)
    }

    private func dockCircularButton(
        icon: String,
        label: String,
        accessibilityLabelText: String? = nil,
        accessibilityValueText: String? = nil,
        size: CGFloat,
        iconSize: CGFloat,
        isActive: Bool,
        activeTint: Color,
        activeFill: Color,
        activeBorder: Color,
        hasAmbientGlow: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 7) {
                ZStack {
                    Circle()
                        .fill(isActive ? activeFill : palette.bgElevated)
                        .frame(width: size, height: size)
                        .overlay(
                            Circle()
                                .strokeBorder(
                                    isActive ? activeBorder : palette.borderSubtle,
                                    lineWidth: isActive ? 1.4 : 1
                                )
                        )
                        .background {
                            if hasAmbientGlow {
                                Circle()
                                    .fill(activeTint.opacity(palette.mode == .night ? 0.24 : 0.16))
                                    .frame(width: size + 16, height: size + 16)
                                    .blur(radius: 10)
                                    .opacity(isActive ? 1 : 0)
                            }
                        }

                    Image(systemName: icon)
                        .font(.system(size: iconSize, weight: .semibold))
                        .foregroundStyle(isActive ? activeTint : palette.textSecondary)
                }
                .frame(width: size, height: 66)

                Text(label)
                    .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(isActive ? activeTint : palette.textSecondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(NordicPressScaleStyle())
        .accessibilityLabel(accessibilityLabelText ?? label)
        .accessibilityValue(accessibilityValueText ?? "")
    }
}

// MARK: - Thermal Spectrum Slider (16.0°C – 28.0°C)

private struct ThermalSpectrumSlider: View {
    @Environment(\.nordicPalette) private var palette
    @GestureState private var isDraggingGesture = false

    @Binding var temperature: Double
    @Binding var isDragging: Bool
    let range: ClosedRange<Double>
    let step: Double
    let onCommit: (Double) -> Void

    private let trackHeight: CGFloat = 6
    private let thumbSize: CGFloat = 22

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let span = max(0.5, range.upperBound - range.lowerBound)
            let ratio = CGFloat(min(max((temperature - range.lowerBound) / span, 0), 1))
            let thumbX = min(max(thumbSize / 2, width * ratio), width - thumbSize / 2)

            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: Color(hex: 0x38BDF8), location: 0.0),
                                .init(color: Color(hex: 0x34D399), location: 0.50),
                                .init(color: Color(hex: 0xF97316), location: 1.0)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(height: trackHeight)

                Circle()
                    .fill(palette.mode == .night ? Color(hex: 0xE5E9E7) : Color.white)
                    .frame(width: thumbSize, height: thumbSize)
                    .overlay(
                        Circle()
                            .strokeBorder(palette.accentPine, lineWidth: isDragging ? 3.5 : 3)
                    )
                    .shadow(color: Color.black.opacity(palette.mode == .night ? 0.45 : 0.18), radius: 5, y: 2)
                    .scaleEffect(isDragging ? 1.14 : 1.0)
                    .position(x: thumbX, y: geo.size.height / 2)
                    .animation(NordicAnimation.interactiveSpring, value: isDragging)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isDraggingGesture) { _, state, _ in
                        state = true
                    }
                    .onChanged { gesture in
                        let progress = min(max(Double(gesture.location.x / width), 0.0), 1.0)
                        let raw = range.lowerBound + progress * span
                        let snapped = (raw / step).rounded() * step
                        let clamped = min(range.upperBound, max(range.lowerBound, snapped))
                        if abs(clamped - temperature) >= 0.01 {
                            temperature = clamped
                        }
                    }
                    .onEnded { _ in
                        isDragging = false
                        onCommit(temperature)
                    }
            )
            .onChange(of: isDraggingGesture) { _, dragging in
                isDragging = dragging
            }
        }
        .frame(height: 44)
        .sensoryFeedback(.selection, trigger: temperature)
        .accessibilityElement()
        .accessibilityLabel("Target cabin temperature")
        .accessibilityValue("\(String(format: "%.1f", temperature)) degrees Celsius")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                let next = min(range.upperBound, ((temperature + step) / step).rounded() * step)
                temperature = next
                onCommit(next)
            case .decrement:
                let next = max(range.lowerBound, ((temperature - step) / step).rounded() * step)
                temperature = next
                onCommit(next)
            @unknown default:
                break
            }
        }
    }
}

// MARK: - Dynamic Photoreal Thermal Overlay Layer

private struct PhotorealCabinThermalOverlay: View {
    let isNight: Bool
    let isAnimating: Bool
    let isClimateActive: Bool
    let isDefrostActive: Bool
    let airflowColor: Color
    let wheelHeatLevel: Int
    let driverComfort: SeatComfortState
    let passengerComfort: SeatComfortState
    let rearLeftComfort: SeatComfortState
    let rearRightComfort: SeatComfortState
    let heatAccent: Color
    let ventAccent: Color

    var body: some View {
        Group {
            if isClimateActive && isAnimating {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    let phase = timeline.date.timeIntervalSinceReferenceDate
                    overlayCanvas(airflowPhase: phase)
                }
            } else {
                overlayCanvas(airflowPhase: nil)
            }
        }
        .blendMode(isNight ? .screen : .normal)
    }

    private func overlayCanvas(airflowPhase: Double?) -> some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height

            // 1. Windshield Defrost Thermal Arc Shimmer
            if isDefrostActive {
                let center = CGPoint(
                    x: w * CabinSpatialLayout.windshieldDefrost.x,
                    y: h * CabinSpatialLayout.windshieldDefrost.y
                )
                let arcRect = CGRect(
                    x: center.x - w * 0.30,
                    y: center.y - h * 0.06,
                    width: w * 0.60,
                    height: h * 0.12
                )
                context.fill(
                    Path(ellipseIn: arcRect),
                    with: .radialGradient(
                        Gradient(colors: [
                            heatAccent.opacity(isNight ? 0.38 : 0.28),
                            heatAccent.opacity(0.08),
                            Color.clear
                        ]),
                        center: center,
                        startRadius: 2,
                        endRadius: w * 0.32
                    )
                )
            }

            // 2. Climate Airflow Mist Flowing from Dashboard Vents
            if let t = airflowPhase {
                let ventCenters = [
                    CGPoint(x: w * CabinSpatialLayout.dashboardVentsLeft.x, y: h * CabinSpatialLayout.dashboardVentsLeft.y),
                    CGPoint(x: w * CabinSpatialLayout.dashboardVentsRight.x, y: h * CabinSpatialLayout.dashboardVentsRight.y)
                ]

                for (ventIdx, origin) in ventCenters.enumerated() {
                    let plumeCenter = CGPoint(x: origin.x, y: origin.y + h * 0.10)
                    context.fill(
                        Path(ellipseIn: CGRect(x: plumeCenter.x - w * 0.14, y: origin.y, width: w * 0.28, height: h * 0.28)),
                        with: .radialGradient(
                            Gradient(colors: [
                                airflowColor.opacity(isNight ? 0.18 : 0.14),
                                airflowColor.opacity(0.04),
                                Color.clear
                            ]),
                            center: origin,
                            startRadius: 2,
                            endRadius: h * 0.22
                        )
                    )

                    // Subtle flowing mist ribbons
                    for streamIdx in 0..<3 {
                        let cycle = ((t * 0.38) + Double(streamIdx) * 0.33 + Double(ventIdx) * 0.17)
                            .truncatingRemainder(dividingBy: 1.0)
                        let yStart = origin.y + CGFloat(cycle) * (h * 0.30)
                        let drift = sin(t * 1.4 + Double(streamIdx + ventIdx)) * (w * 0.025)
                        let xPos = origin.x + CGFloat(streamIdx - 1) * (w * 0.055) + drift
                        let fade = sin(cycle * .pi)
                        let ribbonRect = CGRect(x: xPos - 3, y: yStart, width: 6, height: h * 0.065)

                        context.fill(
                            Path(roundedRect: ribbonRect, cornerRadius: 3),
                            with: .linearGradient(
                                Gradient(colors: [
                                    Color.clear,
                                    airflowColor.opacity(fade * (isNight ? 0.32 : 0.24)),
                                    Color.clear
                                ]),
                                startPoint: CGPoint(x: xPos, y: ribbonRect.minY),
                                endPoint: CGPoint(x: xPos, y: ribbonRect.maxY)
                            )
                        )
                    }
                }
            }

            // 3. Steering Wheel Thermal Halo
            if wheelHeatLevel > 0 {
                let center = CGPoint(
                    x: w * CabinSpatialLayout.steeringWheel.x,
                    y: h * CabinSpatialLayout.steeringWheel.y
                )
                let intensity = 0.24 + Double(wheelHeatLevel) * 0.16
                let radius = w * (0.11 + CGFloat(wheelHeatLevel) * 0.014)
                let haloRect = CGRect(
                    x: center.x - radius,
                    y: center.y - radius * 0.68,
                    width: radius * 2,
                    height: radius * 1.36
                )
                context.fill(
                    Path(ellipseIn: haloRect),
                    with: .radialGradient(
                        Gradient(colors: [
                            heatAccent.opacity(intensity),
                            heatAccent.opacity(intensity * 0.25),
                            Color.clear
                        ]),
                        center: center,
                        startRadius: 4,
                        endRadius: radius
                    )
                )
            }

            // 4. Sculpted Seat Cushion Thermal Auras
            drawSeatAura(
                in: &context,
                center: CGPoint(x: w * CabinSpatialLayout.driverSeat.x, y: h * CabinSpatialLayout.driverSeat.y),
                rx: w * 0.145,
                ry: h * 0.125,
                comfort: driverComfort
            )
            drawSeatAura(
                in: &context,
                center: CGPoint(x: w * CabinSpatialLayout.passengerSeat.x, y: h * CabinSpatialLayout.passengerSeat.y),
                rx: w * 0.145,
                ry: h * 0.125,
                comfort: passengerComfort
            )
            drawSeatAura(
                in: &context,
                center: CGPoint(x: w * CabinSpatialLayout.rearLeftSeat.x, y: h * CabinSpatialLayout.rearLeftSeat.y),
                rx: w * 0.15,
                ry: h * 0.105,
                comfort: rearLeftComfort
            )
            drawSeatAura(
                in: &context,
                center: CGPoint(x: w * CabinSpatialLayout.rearRightSeat.x, y: h * CabinSpatialLayout.rearRightSeat.y),
                rx: w * 0.15,
                ry: h * 0.105,
                comfort: rearRightComfort
            )
        }
    }

    private func drawSeatAura(
        in context: inout GraphicsContext,
        center: CGPoint,
        rx: CGFloat,
        ry: CGFloat,
        comfort: SeatComfortState
    ) {
        let level = max(comfort.heatLevel, comfort.ventLevel)
        guard level > 0 else { return }

        let color = comfort.isVentilating ? ventAccent : heatAccent
        let intensity = (isNight ? 0.24 : 0.20) + Double(level) * 0.15
        let auraRect = CGRect(x: center.x - rx, y: center.y - ry, width: rx * 2, height: ry * 2)

        context.fill(
            Path(ellipseIn: auraRect),
            with: .radialGradient(
                Gradient(colors: [
                    color.opacity(intensity),
                    color.opacity(intensity * 0.35),
                    Color.clear
                ]),
                center: center,
                startRadius: 2,
                endRadius: max(rx, ry)
            )
        )
    }
}

// MARK: - Real-Interior Architectural Fallback (3:4 Charcoal Black Perforated Nappa Cabin)

private struct SculptedNappaCabinArtwork: View {
    let isNight: Bool
    let isDefrostActive: Bool
    let wheelHeatLevel: Int
    let driverComfort: SeatComfortState
    let passengerComfort: SeatComfortState
    let rearLeftComfort: SeatComfortState
    let rearRightComfort: SeatComfortState
    let heatAccent: Color
    let ventAccent: Color

    var body: some View {
        ZStack {
            StaticSculptedNappaCabinLayer(isNight: isNight)
                .equatable()

            DynamicSculptedNappaHighlightsLayer(
                isDefrostActive: isDefrostActive,
                wheelHeatLevel: wheelHeatLevel,
                driverComfort: driverComfort,
                passengerComfort: passengerComfort,
                rearLeftComfort: rearLeftComfort,
                rearRightComfort: rearRightComfort,
                heatAccent: heatAccent,
                ventAccent: ventAccent
            )
        }
    }
}

private struct StaticSculptedNappaCabinLayer: View, Equatable {
    let isNight: Bool

    private let privilegeGold = Color(hex: 0xCAA96C)
    private let forestBodyTop = Color(hex: 0x264F3D)
    private let forestBodyBottom = Color(hex: 0x132920)

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height

            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: x / 300.0 * w, y: y / 400.0 * h)
            }
            func rect(_ x: CGFloat, _ y: CGFloat, _ rw: CGFloat, _ rh: CGFloat) -> CGRect {
                CGRect(x: x / 300.0 * w, y: y / 400.0 * h, width: rw / 300.0 * w, height: rh / 400.0 * h)
            }

            // 1. Subtle Forest Green Metallic Exterior Shoulder Silhouette + Gloss-Black Beltline
            let bodyShellRect = rect(14, 14, 272, 372)
            let bodyShellPath = Path(roundedRect: bodyShellRect, cornerRadius: 56 / 300.0 * w)
            if !isNight {
                context.drawLayer { layerCtx in
                    layerCtx.addFilter(.shadow(color: Color.black.opacity(0.16), radius: 18, x: 0, y: 8))
                    layerCtx.fill(
                        bodyShellPath,
                        with: .linearGradient(
                            Gradient(colors: [forestBodyTop, forestBodyBottom]),
                            startPoint: CGPoint(x: w * 0.5, y: bodyShellRect.minY),
                            endPoint: CGPoint(x: w * 0.5, y: bodyShellRect.maxY)
                        )
                    )
                }
            } else {
                context.fill(
                    bodyShellPath,
                    with: .linearGradient(
                        Gradient(colors: [forestBodyTop.opacity(0.75), forestBodyBottom.opacity(0.85)]),
                        startPoint: CGPoint(x: w * 0.5, y: bodyShellRect.minY),
                        endPoint: CGPoint(x: w * 0.5, y: bodyShellRect.maxY)
                    )
                )
            }
            context.stroke(bodyShellPath, with: .color(Color.white.opacity(isNight ? 0.14 : 0.25)), lineWidth: 1.0)

            let beltRect = rect(22, 22, 256, 356)
            let beltPath = Path(roundedRect: beltRect, cornerRadius: 50 / 300.0 * w)
            context.fill(
                beltPath,
                with: .linearGradient(
                    Gradient(colors: [Color(hex: 0x1A1E1C), Color(hex: 0x0E1110)]),
                    startPoint: CGPoint(x: w * 0.5, y: beltRect.minY),
                    endPoint: CGPoint(x: w * 0.5, y: beltRect.maxY)
                )
            )
            context.stroke(beltPath, with: .color(Color.white.opacity(0.08)), lineWidth: 0.9)

            // 2. Inner Carpet Floor Tub
            let tubRect = rect(31, 30, 238, 340)
            let tubPath = Path(roundedRect: tubRect, cornerRadius: 42 / 300.0 * w)
            context.fill(tubPath, with: .color(Color(hex: 0x0A0D0C)))
            context.stroke(tubPath, with: .color(Color.white.opacity(0.05)), lineWidth: 0.8)

            // 3. Door Cards with Woven Champagne-Gold Ambient Trim Strips
            for doorX in [24.5, 271.0] {
                let doorStrip = rect(doorX, 94, 4.5, 204)
                context.fill(Path(roundedRect: doorStrip, cornerRadius: 2.2), with: .color(Color(hex: 0x212725)))
                let doorGoldLine = rect(doorX + 1.5, 108, 1.5, 166)
                context.fill(Path(roundedRect: doorGoldLine, cornerRadius: 0.75), with: .color(privilegeGold.opacity(0.42)))
            }

            // 4. Windshield Glass Cowl
            let glassRect = rect(46, 26, 208, 30)
            let glassPath = Path(roundedRect: glassRect, cornerRadius: 15)
            context.fill(
                glassPath,
                with: .linearGradient(
                    Gradient(colors: [Color.white.opacity(0.07), Color.clear]),
                    startPoint: CGPoint(x: w * 0.5, y: glassRect.minY),
                    endPoint: CGPoint(x: w * 0.5, y: glassRect.maxY)
                )
            )

            // 5. Sculpted Dashboard Cowl + Gold Stitch + Center Tweeter + 16" Screen
            let dashRect = rect(38, 42, 224, 30)
            let dashPath = Path(roundedRect: dashRect, cornerRadius: 14)
            context.fill(
                dashPath,
                with: .linearGradient(
                    Gradient(colors: [Color(hex: 0x1E2422), Color(hex: 0x141817)]),
                    startPoint: CGPoint(x: w * 0.5, y: dashRect.minY),
                    endPoint: CGPoint(x: w * 0.5, y: dashRect.maxY)
                )
            )
            context.stroke(dashPath, with: .color(Color.white.opacity(0.08)), lineWidth: 0.9)

            var dashStitch = Path()
            dashStitch.move(to: pt(48, 50))
            dashStitch.addQuadCurve(to: pt(252, 50), control: pt(150, 43))
            context.stroke(
                dashStitch,
                with: .color(privilegeGold.opacity(0.38)),
                style: StrokeStyle(lineWidth: 0.9, dash: [2.5, 2.5])
            )

            var dashTrim = Path()
            dashTrim.move(to: pt(44, 62))
            dashTrim.addQuadCurve(to: pt(256, 62), control: pt(150, 57))
            context.stroke(dashTrim, with: .color(privilegeGold.opacity(0.28)), lineWidth: 1.6)

            let tweeterRect = rect(144, 46, 12, 11)
            context.fill(Path(ellipseIn: tweeterRect), with: .color(Color(hex: 0x9CA3AF).opacity(0.75)))
            context.stroke(Path(ellipseIn: tweeterRect), with: .color(Color.white.opacity(0.35)), lineWidth: 0.7)

            let binnacleRect = rect(69, 54, 42, 6.5)
            context.fill(Path(roundedRect: binnacleRect, cornerRadius: 3), with: .color(Color(hex: 0x0F1312)))
            context.stroke(Path(roundedRect: binnacleRect, cornerRadius: 3), with: .color(Color.white.opacity(0.12)), lineWidth: 0.6)

            let screenRect = rect(122, 64, 56, 9)
            context.fill(Path(roundedRect: screenRect, cornerRadius: 4), with: .color(Color(hex: 0x262E2B)))
            context.stroke(Path(roundedRect: screenRect, cornerRadius: 4), with: .color(Color.white.opacity(0.22)), lineWidth: 0.8)

            // 6. Wide Floating Center Console
            let consoleRect = rect(131, 78, 38, 134)
            let consolePath = Path(roundedRect: consoleRect, cornerRadius: 14)
            context.fill(consolePath, with: .color(Color(hex: 0x171C1A)))
            context.stroke(consolePath, with: .color(Color.white.opacity(0.08)), lineWidth: 0.9)

            let padLeft = rect(135.5, 86, 13.5, 24)
            let padRight = rect(151, 86, 13.5, 24)
            context.fill(Path(roundedRect: padLeft, cornerRadius: 4), with: .color(Color(hex: 0x101412)))
            context.fill(Path(roundedRect: padRight, cornerRadius: 4), with: .color(Color(hex: 0x101412)))

            let cupCover = rect(136, 116, 28, 30)
            context.fill(Path(roundedRect: cupCover, cornerRadius: 6), with: .color(Color(hex: 0x202624)))
            context.stroke(Path(roundedRect: cupCover, cornerRadius: 6), with: .color(Color(hex: 0x9CA3AF).opacity(0.40)), lineWidth: 0.9)
            let chromeTab = rect(145, 119, 10, 3)
            context.fill(Path(roundedRect: chromeTab, cornerRadius: 1.5), with: .color(Color(hex: 0xD1D5DB).opacity(0.65)))

            let armrest = rect(136, 152, 28, 52)
            context.fill(Path(roundedRect: armrest, cornerRadius: 8), with: .color(Color(hex: 0x1E2422)))
            context.stroke(Path(roundedRect: armrest, cornerRadius: 8), with: .color(privilegeGold.opacity(0.26)), lineWidth: 0.8)

            // 7. 3-Spoke Flat-Bottom Steering Wheel (aligned to CabinSpatialLayout.steeringWheel x: 0.299, y: 0.196 -> 89.7, 78.4)
            let wheelRect = rect(59.7, 63.4, 60, 30)
            let wheelPath = Path(roundedRect: wheelRect, cornerRadius: 14)
            context.stroke(wheelPath, with: .color(Color(hex: 0x2B3230)), lineWidth: 6.0)
            context.stroke(wheelPath, with: .color(privilegeGold.opacity(0.24)), lineWidth: 1.1)
            let bottomSpoke = rect(84.7, 89, 10, 5.5)
            context.fill(Path(roundedRect: bottomSpoke, cornerRadius: 2), with: .color(Color(hex: 0x9CA3AF).opacity(0.55)))

            // 8. Front Perforated Nappa Bucket Seats (aligned to CabinSpatialLayout driver 0.302/0.340 & passenger 0.695/0.340)
            var dotsPath = Path()
            drawStaticSeat(
                in: &context,
                shellRect: rect(47.6, 86, 86, 114),
                cushionRect: rect(56.6, 95, 68, 82),
                headrestRect: rect(69.6, 179, 42, 16),
                dotsPath: &dotsPath
            )
            drawStaticSeat(
                in: &context,
                shellRect: rect(165.5, 86, 86, 114),
                cushionRect: rect(174.5, 95, 68, 82),
                headrestRect: rect(187.5, 179, 42, 16),
                dotsPath: &dotsPath
            )

            // 9. Rear 3-Seat Sculpted Nappa Bench (aligned to CabinSpatialLayout rear seats y: 0.680 -> 272)
            let benchRect = rect(40, 232, 220, 96)
            let benchPath = Path(roundedRect: benchRect, cornerRadius: 20)
            context.fill(
                benchPath,
                with: .linearGradient(
                    Gradient(colors: [Color(hex: 0x242A28), Color(hex: 0x131716)]),
                    startPoint: CGPoint(x: benchRect.midX, y: benchRect.minY),
                    endPoint: CGPoint(x: benchRect.midX, y: benchRect.maxY)
                )
            )
            context.stroke(benchPath, with: .color(Color.white.opacity(0.11)), lineWidth: 1.0)

            drawStaticCushion(in: &context, cushionRect: rect(51.5, 240, 80, 64), dotsPath: &dotsPath)
            let midRear = rect(134, 243, 32, 56)
            context.fill(Path(roundedRect: midRear, cornerRadius: 8), with: .color(Color(hex: 0x151A18)))
            context.stroke(Path(roundedRect: midRear, cornerRadius: 8), with: .color(Color.white.opacity(0.06)), lineWidth: 0.7)
            context.fill(Path(roundedRect: rect(147, 292, 6, 4), cornerRadius: 1.5), with: .color(Color(hex: 0x374151)))
            drawStaticCushion(in: &context, cushionRect: rect(168.5, 240, 80, 64), dotsPath: &dotsPath)

            // Draw all perforated Nappa micro-dots in one batched path call
            context.fill(dotsPath, with: .color(Color.white.opacity(0.065)))

            // 3 Rear Gold-Stitched Headrests
            for hr in [rect(70.5, 307, 42, 15), rect(134, 308, 32, 13), rect(187.5, 307, 42, 15)] {
                let p = Path(roundedRect: hr, cornerRadius: 7)
                context.fill(p, with: .color(Color(hex: 0x222826)))
                context.stroke(p, with: .color(privilegeGold.opacity(0.24)), lineWidth: 0.9)
            }
        }
        .drawingGroup()
    }

    private func drawStaticSeat(
        in context: inout GraphicsContext,
        shellRect: CGRect,
        cushionRect: CGRect,
        headrestRect: CGRect,
        dotsPath: inout Path
    ) {
        let shellPath = Path(roundedRect: shellRect, cornerRadius: 19)
        context.fill(
            shellPath,
            with: .linearGradient(
                Gradient(colors: [Color(hex: 0x252B29), Color(hex: 0x131716)]),
                startPoint: CGPoint(x: shellRect.midX, y: shellRect.minY),
                endPoint: CGPoint(x: shellRect.midX, y: shellRect.maxY)
            )
        )
        context.stroke(shellPath, with: .color(Color.white.opacity(0.11)), lineWidth: 1.0)

        drawStaticCushion(in: &context, cushionRect: cushionRect, dotsPath: &dotsPath)

        let hrPath = Path(roundedRect: headrestRect, cornerRadius: 8)
        context.fill(hrPath, with: .color(Color(hex: 0x222826)))
        context.stroke(hrPath, with: .color(privilegeGold.opacity(0.26)), lineWidth: 0.9)
    }

    private func drawStaticCushion(
        in context: inout GraphicsContext,
        cushionRect: CGRect,
        dotsPath: inout Path
    ) {
        let cushionPath = Path(roundedRect: cushionRect, cornerRadius: 11)
        context.fill(
            cushionPath,
            with: .linearGradient(
                Gradient(colors: [Color(hex: 0x1B201E), Color(hex: 0x111514)]),
                startPoint: CGPoint(x: cushionRect.midX, y: cushionRect.minY),
                endPoint: CGPoint(x: cushionRect.midX, y: cushionRect.maxY)
            )
        )
        context.stroke(cushionPath, with: .color(privilegeGold.opacity(0.22)), lineWidth: 0.85)

        let stepX: CGFloat = 7.5
        let stepY: CGFloat = 7.5
        var y = cushionRect.minY + 6.5
        while y < cushionRect.maxY - 5.5 {
            var x = cushionRect.minX + 6.5
            while x < cushionRect.maxX - 5.5 {
                dotsPath.addEllipse(in: CGRect(x: x, y: y, width: 1.3, height: 1.3))
                x += stepX
            }
            y += stepY
        }
    }
}

private struct DynamicSculptedNappaHighlightsLayer: View {
    let isDefrostActive: Bool
    let wheelHeatLevel: Int
    let driverComfort: SeatComfortState
    let passengerComfort: SeatComfortState
    let rearLeftComfort: SeatComfortState
    let rearRightComfort: SeatComfortState
    let heatAccent: Color
    let ventAccent: Color

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height

            func rect(_ x: CGFloat, _ y: CGFloat, _ rw: CGFloat, _ rh: CGFloat) -> CGRect {
                CGRect(x: x / 300.0 * w, y: y / 400.0 * h, width: rw / 300.0 * w, height: rh / 400.0 * h)
            }

            if isDefrostActive {
                let glassRect = rect(46, 26, 208, 30)
                context.fill(
                    Path(roundedRect: glassRect, cornerRadius: 15),
                    with: .linearGradient(
                        Gradient(colors: [heatAccent.opacity(0.14), Color.clear]),
                        startPoint: CGPoint(x: w * 0.5, y: glassRect.minY),
                        endPoint: CGPoint(x: w * 0.5, y: glassRect.maxY)
                    )
                )
            }

            if wheelHeatLevel > 0 {
                let wheelPath = Path(roundedRect: rect(59.7, 63.4, 60, 30), cornerRadius: 14)
                let alpha = 0.24 + Double(wheelHeatLevel) * 0.20
                context.stroke(wheelPath, with: .color(heatAccent.opacity(alpha)), lineWidth: 9.5)
                context.stroke(wheelPath, with: .color(heatAccent.opacity(0.76)), lineWidth: 1.1)
            }

            let seatCushions: [(CGRect, SeatComfortState)] = [
                (rect(56.6, 95, 68, 82), driverComfort),
                (rect(174.5, 95, 68, 82), passengerComfort),
                (rect(51.5, 240, 80, 64), rearLeftComfort),
                (rect(168.5, 240, 80, 64), rearRightComfort)
            ]

            for (cushionRect, comfort) in seatCushions where max(comfort.heatLevel, comfort.ventLevel) > 0 {
                let glowColor = comfort.isVentilating ? ventAccent : heatAccent
                context.stroke(
                    Path(roundedRect: cushionRect, cornerRadius: 11),
                    with: .color(glowColor.opacity(0.45)),
                    lineWidth: 1.2
                )
            }
        }
    }
}
