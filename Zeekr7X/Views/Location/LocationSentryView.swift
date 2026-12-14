import SwiftUI

public struct LocationSentryView: View {
    @Environment(VehicleStore.self) private var store
    @Environment(\.nordicPalette) private var palette

    @State private var haloPulse = false
    @State private var sentryEyePulse = false

    private let twoColumnGrid = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            NordicNavHeader(title: "Location & Sentry") {
                EmptyView()
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: NordicSpacing.lg) {
                    stockholmMapCard

                    sentryModeCard

                    tirePressureSection

                    privilegeSpecsSection
                }
                .padding(.horizontal, NordicSpacing.horizontalMargin)
                .padding(.top, NordicSpacing.xs)
                .padding(.bottom, NordicSpacing.bottomSafeScroll)
            }
        }
        .background(palette.bgPrimary.ignoresSafeArea())
        .nordicHideNavigationBar()
        .onAppear {
            withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) {
                haloPulse = true
            }
            updateSentryPulse(isArmed: store.state.isSentryArmed)
        }
        .onChange(of: store.state.isSentryArmed) { _, isArmed in
            updateSentryPulse(isArmed: isArmed)
        }
    }

    private func updateSentryPulse(isArmed: Bool) {
        if isArmed {
            withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
                sentryEyePulse = true
            }
        } else {
            withAnimation(.easeOut(duration: 0.2)) {
                sentryEyePulse = false
            }
        }
    }

    // MARK: - Nordic Vector Map Card (Stockholm / Lake Mälaren)

    private var stockholmMapCard: some View {
        ZStack(alignment: .bottom) {
            GeometryReader { geometry in
                let width = geometry.size.width
                let height = geometry.size.height
                let pinPoint = CGPoint(
                    x: width * (152.0 / 340.0),
                    y: height * (86.0 / 210.0)
                )

                ZStack {
                    // Vector Lake Mälaren + Stockholm Road Network
                    Canvas { context, size in
                        let sx = size.width / 340.0
                        let sy = size.height / 210.0
                        let strokeScale = (sx + sy) / 2.0

                        // Lake Mälaren polygon: M 0 155 Q 80 135 145 170 T 340 160 L 340 210 L 0 210 Z
                        var waterPath = Path()
                        waterPath.move(to: CGPoint(x: 0 * sx, y: 155 * sy))
                        waterPath.addQuadCurve(
                            to: CGPoint(x: 145 * sx, y: 170 * sy),
                            control: CGPoint(x: 80 * sx, y: 135 * sy)
                        )
                        // Reflected control point of (80, 135) across (145, 170) is (210, 205)
                        waterPath.addQuadCurve(
                            to: CGPoint(x: 340 * sx, y: 160 * sy),
                            control: CGPoint(x: 210 * sx, y: 205 * sy)
                        )
                        waterPath.addLine(to: CGPoint(x: 340 * sx, y: 210 * sy))
                        waterPath.addLine(to: CGPoint(x: 0 * sx, y: 210 * sy))
                        waterPath.closeSubpath()
                        context.fill(waterPath, with: .color(palette.mapWater))

                        // Road 1: M -10 40 L 350 95 (stroke-width 5)
                        var road1 = Path()
                        road1.move(to: CGPoint(x: -10 * sx, y: 40 * sy))
                        road1.addLine(to: CGPoint(x: 350 * sx, y: 95 * sy))
                        context.stroke(
                            road1,
                            with: .color(palette.mapRoad),
                            style: StrokeStyle(lineWidth: 5 * strokeScale, lineCap: .round)
                        )

                        // Road 2: M 65 -10 L 125 220 (stroke-width 4)
                        var road2 = Path()
                        road2.move(to: CGPoint(x: 65 * sx, y: -10 * sy))
                        road2.addLine(to: CGPoint(x: 125 * sx, y: 220 * sy))
                        context.stroke(
                            road2,
                            with: .color(palette.mapRoad),
                            style: StrokeStyle(lineWidth: 4 * strokeScale, lineCap: .round)
                        )

                        // Road 3: M 210 -10 L 175 220 (stroke-width 3)
                        var road3 = Path()
                        road3.move(to: CGPoint(x: 210 * sx, y: -10 * sy))
                        road3.addLine(to: CGPoint(x: 175 * sx, y: 220 * sy))
                        context.stroke(
                            road3,
                            with: .color(palette.mapRoad),
                            style: StrokeStyle(lineWidth: 3 * strokeScale, lineCap: .round)
                        )

                        // Road 4: M 20 115 Q 150 90 320 130 (stroke-width 2.5)
                        var road4 = Path()
                        road4.move(to: CGPoint(x: 20 * sx, y: 115 * sy))
                        road4.addQuadCurve(
                            to: CGPoint(x: 320 * sx, y: 130 * sy),
                            control: CGPoint(x: 150 * sx, y: 90 * sy)
                        )
                        context.stroke(
                            road4,
                            with: .color(palette.mapRoad),
                            style: StrokeStyle(lineWidth: 2.5 * strokeScale, lineCap: .round)
                        )
                    }

                    // Pulsing Vehicle Pin at (152/340, 86/210)
                    ZStack {
                        Circle()
                            .fill(palette.mapPinDot.opacity(haloPulse ? 0.10 : 0.22))
                            .frame(width: 44, height: 44)
                            .scaleEffect(haloPulse ? 1.24 : 0.92)

                        Circle()
                            .fill(palette.mapPinDot.opacity(0.18))
                            .frame(width: 30, height: 30)

                        Circle()
                            .fill(palette.mapPinDot)
                            .frame(width: 14, height: 14)
                            .overlay(
                                Circle()
                                    .strokeBorder(palette.mapPinStroke, lineWidth: 2.5)
                            )
                            .shadow(color: palette.mapPinDot.opacity(0.45), radius: 6, x: 0, y: 0)
                    }
                    .position(pinPoint)
                }
            }

            // Bottom Frosted Floating Location Pill
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.state.location.locality)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)

                    Text(store.state.location.formattedCoordinates)
                        .font(.system(size: 11, weight: .regular))
                        .nordicTabular()
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Text("Parked")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.accentPine)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(palette.accentPineSoft)
                    )
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: NordicRadii.card, style: .continuous)
                        .fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: NordicRadii.card, style: .continuous)
                        .fill(palette.toolbarBg.opacity(0.75))
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: NordicRadii.card, style: .continuous)
                    .strokeBorder(palette.borderHairline, lineWidth: 1)
            )
            .padding(12)
        }
        .frame(height: 210)
        .background(palette.mapBg)
        .clipShape(RoundedRectangle(cornerRadius: NordicRadii.map, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: NordicRadii.map, style: .continuous)
                .strokeBorder(palette.borderHairline, lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Vehicle Location: \(store.state.location.locality), Parked")
    }

    // MARK: - Sentry Mode Card

    private var sentryModeCard: some View {
        let isArmed = store.state.isSentryArmed
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text("Sentry Mode")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)

                    if isArmed {
                        Circle()
                            .fill(palette.sentryRed)
                            .frame(width: 6, height: 6)
                            .shadow(color: palette.sentryRed.opacity(0.7), radius: 4, x: 0, y: 0)
                            .opacity(sentryEyePulse ? 1.0 : 0.35)
                    }
                }

                Text(isArmed ? "Armed · Monitoring 360° Perimeter" : "Standby · 360° Cameras Ready")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(isArmed ? palette.accentPine : palette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.88)
            }

            Spacer(minLength: 8)

            HStack(spacing: 5) {
                Circle()
                    .fill(isArmed ? palette.accentPine : palette.textTertiary)
                    .frame(width: 6, height: 6)

                Text(isArmed ? "Armed" : "Standby")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isArmed ? palette.accentPine : palette.textSecondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6.5)
            .background(
                Capsule()
                    .fill(isArmed ? palette.accentPineSoft : palette.bgSurface)
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isArmed ? palette.accentPineBorder : palette.borderHairline,
                        lineWidth: 1
                    )
            )
            .accessibilityLabel(isArmed ? "Sentry Mode Armed, read-only status" : "Sentry Mode Standby, read-only status")
        }
        .padding(NordicSpacing.md)
        .background(
            RoundedRectangle(cornerRadius: NordicRadii.card, style: .continuous)
                .fill(palette.bgElevated)
        )
        .overlay(
            RoundedRectangle(cornerRadius: NordicRadii.card, style: .continuous)
                .strokeBorder(
                    isArmed ? palette.accentPineBorder : palette.borderHairline,
                    lineWidth: 1
                )
        )
    }

    // MARK: - Tire Pressure Grid

    private var tirePressureSection: some View {
        let pressures = store.state.tirePressures
        return VStack(alignment: .leading, spacing: 10) {
            NordicSectionHeader(title: #"TIRE PRESSURE (21" 265/40R21)"#)

            LazyVGrid(columns: twoColumnGrid, spacing: 10) {
                tireCard(corner: "Front Left", bar: pressures.frontLeftBar)
                tireCard(corner: "Front Right", bar: pressures.frontRightBar)
                tireCard(corner: "Rear Left", bar: pressures.rearLeftBar)
                tireCard(corner: "Rear Right", bar: pressures.rearRightBar)
            }
        }
    }

    private func tireCard(corner: String, bar: Double) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(corner)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(palette.textSecondary)

                Text("Nominal")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.accentPine)
            }

            Spacer(minLength: 4)

            Text(String(format: "%.1f bar", bar))
                .font(.system(size: 14, weight: .semibold))
                .nordicTabular()
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: NordicRadii.card, style: .continuous)
                .fill(palette.bgElevated)
        )
        .overlay(
            RoundedRectangle(cornerRadius: NordicRadii.card, style: .continuous)
                .strokeBorder(palette.borderHairline, lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(corner) tire pressure \(String(format: "%.1f", bar)) bar, Nominal")
    }

    // MARK: - 2026 Privilege AWD Specs Summary Card

    private var privilegeSpecsSection: some View {
        let specs = store.state.specs
        let formattedTow = specs.brakedTowingKg.formatted(
            .number.grouping(.automatic).locale(Locale(identifier: "en_US"))
        )

        return VStack(alignment: .leading, spacing: 10) {
            NordicSectionHeader(title: "2026 PRIVILEGE AWD TELEMETRY")

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    specCell(
                        label: "Powertrain",
                        value: "\(specs.maxPowerKW) kW · \(specs.maxTorqueNm) Nm"
                    )

                    Rectangle()
                        .fill(palette.borderHairline)
                        .frame(width: 1)

                    specCell(
                        label: "0–100 km/h",
                        value: String(format: "%.1f s · %d km/h", specs.zeroToHundredSeconds, specs.topSpeedKmh)
                    )
                }

                Rectangle()
                    .fill(palette.borderHairline)
                    .frame(height: 1)

                HStack(spacing: 0) {
                    specCell(
                        label: "WLTP Range",
                        value: String(format: "%d km · %.1f kWh/100km", specs.wltpRangeKm, specs.wltpConsumptionKWhPer100Km)
                    )

                    Rectangle()
                        .fill(palette.borderHairline)
                        .frame(width: 1)

                    specCell(
                        label: "Cargo / Tow",
                        value: "\(specs.tailgateVolumeLiters) L + \(specs.frunkVolumeLiters) L · \(formattedTow) kg"
                    )
                }
            }
            .background(
                RoundedRectangle(cornerRadius: NordicRadii.card, style: .continuous)
                    .fill(palette.bgElevated)
            )
            .clipShape(RoundedRectangle(cornerRadius: NordicRadii.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: NordicRadii.card, style: .continuous)
                    .strokeBorder(palette.borderHairline, lineWidth: 1)
            )
        }
    }

    private func specCell(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.textTertiary)

            Text(value)
                .font(.system(size: 12.5, weight: .semibold))
                .nordicTabular()
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}
