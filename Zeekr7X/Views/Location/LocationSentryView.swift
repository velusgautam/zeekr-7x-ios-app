import MapKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

public struct LocationSentryView: View {
    @Environment(VehicleStore.self) private var store
    @Environment(\.nordicPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @AppStorage("zeekr7x.tirePressureUnit") private var tirePressureUnitRaw: String = TirePressureUnit.bar.rawValue

    @State private var haloPulse = false
    @State private var sentryEyePulse = false
    @State private var isVisible = false
    @State private var showDisarmSentryConfirmation = false
    @State private var pendingAuthTask: Task<Void, Never>?
    @State private var zonePendingDeletion: TrustedZone?
    @State private var zoneEditorMode: TrustedZoneEditorMode?
    @State private var isShowingExpandedMap = false
    @State private var inlineMapPosition: MapCameraPosition = .automatic

    private var tirePressureUnit: TirePressureUnit {
        TirePressureUnit(rawValue: tirePressureUnitRaw) ?? .bar
    }

    private func toggleTirePressureUnit() {
        withAnimation(reduceMotion ? nil : NordicAnimation.snappyEase) {
            tirePressureUnitRaw = tirePressureUnit.toggled.rawValue
        }
    }

    private let twoColumnGrid = [
        GridItem(.flexible(), spacing: NordicSpacing.gridGap),
        GridItem(.flexible(), spacing: NordicSpacing.gridGap)
    ]

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            NordicNavHeader(title: "Location & Sentry") {
                EmptyView()
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: NordicSpacing.lg) {
                    vehicleLocationMapCard

                    sentryModeCard

                    autoSentrySection

                    tirePressureSection

                    privilegeSpecsSection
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
        .sensoryFeedback(.selection, trigger: tirePressureUnitRaw)
        .confirmationDialog(
            "Disarm Sentry Mode?",
            isPresented: $showDisarmSentryConfirmation,
            titleVisibility: .visible
        ) {
            Button("Disarm Sentry Mode", role: .destructive) {
                pendingAuthTask?.cancel()
                pendingAuthTask = store.performDeviceAuthenticatedAction(reason: "Authenticate to disarm Sentry Mode.") {
                    store.setSentry(armed: false)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will stop 360° perimeter monitoring while your vehicle is parked.")
        }
        .onDisappear {
            pendingAuthTask?.cancel()
            pendingAuthTask = nil
        }
        .confirmationDialog(
            "Remove Trusted Area?",
            isPresented: Binding(
                get: { zonePendingDeletion != nil },
                set: { if !$0 { zonePendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let zone = zonePendingDeletion {
                Button("Remove \(zone.name)", role: .destructive) {
                    store.removeTrustedZone(id: zone.id)
                    zonePendingDeletion = nil
                }
            }
            Button("Cancel", role: .cancel) {
                zonePendingDeletion = nil
            }
        } message: {
            if let zone = zonePendingDeletion {
                Text("Auto-Sentry will trigger notifications normally when parked near \(zone.name).")
            }
        }
        .onAppear {
            isVisible = true
            updateHaloPulse()
            updateSentryPulse(isArmed: store.state.isSentryArmed)
            store.refreshLocationAddressIfNeeded()
            store.resolveMissingTrustedZoneAddresses()
            syncInlineMapCamera()
        }
        .onDisappear {
            isVisible = false
            haloPulse = false
            sentryEyePulse = false
        }
        .onChange(of: scenePhase) { _, _ in
            updateHaloPulse()
            updateSentryPulse(isArmed: store.state.isSentryArmed)
        }
        .onChange(of: reduceMotion) { _, _ in
            updateHaloPulse()
            updateSentryPulse(isArmed: store.state.isSentryArmed)
        }
        .onChange(of: [store.state.location.latitude, store.state.location.longitude]) { _, _ in
            syncInlineMapCamera()
        }
        .onChange(of: store.state.isSentryArmed) { _, isArmed in
            updateSentryPulse(isArmed: isArmed)
        }
        .expandedMapPresentation(isPresented: $isShowingExpandedMap) {
            ExpandedVehicleMapView(
                location: store.state.location,
                modelName: store.state.specs.modelName,
                trustedZones: store.automationSettings.trustedZones,
                isSentryArmed: store.state.isSentryArmed
            )
            .nordicTheme(palette.mode)
        }
        .sheet(item: $zoneEditorMode) { mode in
            TrustedZoneEditorSheet(
                mode: mode,
                carLatitude: store.state.location.latitude,
                carLongitude: store.state.location.longitude,
                localityHint: store.state.location.locality
            ) { name, lat, lon, radius, address in
                switch mode {
                case .add:
                    store.addTrustedZone(
                        name: name,
                        latitude: lat,
                        longitude: lon,
                        radiusMeters: radius,
                        address: address
                    )
                case .edit(let existing):
                    store.updateTrustedZone(
                        id: existing.id,
                        name: name,
                        latitude: lat,
                        longitude: lon,
                        radiusMeters: radius,
                        address: address
                    )
                }
            }
            .nordicTheme(palette.mode)
        }
    }

    private func updateHaloPulse() {
        if isVisible && scenePhase == .active && !reduceMotion {
            withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) {
                haloPulse = true
            }
        } else {
            withAnimation(reduceMotion ? nil : NordicAnimation.snappyEase) {
                haloPulse = false
            }
        }
    }

    private func updateSentryPulse(isArmed: Bool) {
        if isArmed && isVisible && scenePhase == .active && !reduceMotion {
            withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
                sentryEyePulse = true
            }
        } else {
            withAnimation(reduceMotion ? nil : NordicAnimation.snappyEase) {
                sentryEyePulse = isArmed
            }
        }
    }

    // MARK: - Live Vehicle Map Card

    private var vehicleCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(
            latitude: store.state.location.latitude,
            longitude: store.state.location.longitude
        )
    }

    private func syncInlineMapCamera() {
        let loc = store.state.location
        guard VehicleAutomationPolicy.isValidCoordinate(latitude: loc.latitude, longitude: loc.longitude) else {
            return
        }
        inlineMapPosition = .region(
            MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: loc.latitude, longitude: loc.longitude),
                latitudinalMeters: 550,
                longitudinalMeters: 550
            )
        )
    }

    private var vehicleLocationMapCard: some View {
        let validZones = store.automationSettings.trustedZones.filter {
            VehicleAutomationPolicy.isValidCoordinate(latitude: $0.latitude, longitude: $0.longitude)
        }
        let matchingZone = VehicleAutomationPolicy.isValidCoordinate(
            latitude: vehicleCoordinate.latitude,
            longitude: vehicleCoordinate.longitude
        )
            ? VehicleAutomationPolicy.enclosingZone(
                latitude: vehicleCoordinate.latitude,
                longitude: vehicleCoordinate.longitude,
                zones: validZones
            )
            : nil
        return Button {
            isShowingExpandedMap = true
        } label: {
            ZStack(alignment: .bottom) {
                Map(position: $inlineMapPosition, interactionModes: []) {
                    if VehicleAutomationPolicy.isValidCoordinate(
                        latitude: vehicleCoordinate.latitude,
                        longitude: vehicleCoordinate.longitude
                    ) {
                        Annotation(store.state.specs.modelName, coordinate: vehicleCoordinate) {
                            VehicleMapPinView(haloPulse: haloPulse, isSentryArmed: store.state.isSentryArmed)
                        }
                    }

                    ForEach(validZones) { zone in
                        MapCircle(
                            center: CLLocationCoordinate2D(latitude: zone.latitude, longitude: zone.longitude),
                            radius: zone.radiusMeters
                        )
                        .foregroundStyle(palette.accentPine.opacity(0.14))
                        .stroke(palette.accentPine.opacity(0.55), lineWidth: 1.5)
                    }
                }
                .mapStyle(.standard(elevation: .flat, emphasis: .muted))
                .allowsHitTesting(false)
                .accessibilityHidden(true)

                // Top-right Expand Pill
                VStack {
                    HStack {
                        Spacer()
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 11, weight: .semibold))
                            Text("Expand")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(palette.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background {
                            ZStack {
                                Capsule().fill(.ultraThinMaterial)
                                Capsule().fill(palette.toolbarBg.opacity(0.75))
                            }
                        }
                        .overlay(Capsule().strokeBorder(palette.borderHairline, lineWidth: 1))
                    }
                    Spacer()
                }
                .padding(12)

                // Bottom Frosted Floating Location Pill
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(matchingZone.map { "\($0.name) · \(store.state.location.locality)" } ?? store.state.location.locality)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                            .privacySensitive()

                        Text(store.state.location.formattedCoordinates)
                            .font(.system(size: 11, weight: .regular))
                            .nordicTabular()
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                            .privacySensitive()
                    }

                    Spacer(minLength: 8)

                    let pillStatus = locationStatusPill(for: store.state)
                    Text(pillStatus.label)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(pillStatus.tint)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(pillStatus.fill)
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
        }
        .buttonStyle(NordicPressScaleStyle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Vehicle Location: \(store.state.location.locality), \(locationStatusPill(for: store.state).label)")
        .accessibilityHint("Double tap to expand interactive map")
    }

    private func locationStatusPill(for state: VehicleState) -> (label: String, tint: Color, fill: Color) {
        let badge = VehicleStateMachine.locationBadge(for: state)
        let colors = palette.toneColors(for: badge.tone)
        return (badge.title, colors.fg, colors.bg)
    }

    // MARK: - Sentry Mode Card

    private var sentryModeCard: some View {
        let isArmed = store.state.isSentryArmed
        let isLocked = store.state.isLocked
        let canToggle = VehicleStateMachine.canArmSentry(in: store.state)
        return Button {
            if isArmed {
                showDisarmSentryConfirmation = true
            } else {
                store.toggleSentry()
            }
        } label: {
            HStack(spacing: 12) {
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

                    Text(
                        isArmed
                            ? "Armed · Monitoring 360° Perimeter"
                            : (isLocked ? "Standby · Tap to arm 360° cameras" : "Standby · Lock vehicle to arm")
                    )
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(isArmed ? palette.accentPine : palette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.88)
                }

                Spacer(minLength: 8)

                HStack(spacing: 6) {
                    Image(systemName: isArmed ? "shield.fill" : "shield")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isArmed ? palette.accentPine : palette.textPrimary)

                    Text(isArmed ? "Disarm" : "Arm")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .foregroundStyle(isArmed ? palette.accentPine : palette.textPrimary)
                }
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 12)
                .frame(minWidth: 78, minHeight: 32)
                .background(
                    Capsule()
                        .fill(isArmed ? palette.accentPineSoft : palette.bgSurface)
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            isArmed ? palette.accentPineBorder : palette.borderSubtle,
                            lineWidth: 1
                        )
                )
                .opacity(canToggle ? 1.0 : 0.5)
            }
            .padding(NordicSpacing.md)
            .nordicCard(borderColor: isArmed ? palette.accentPineBorder : palette.borderHairline)
        }
        .buttonStyle(NordicPressScaleStyle())
        .disabled(!canToggle)
        .accessibilityLabel("Sentry Mode")
        .accessibilityValue(isArmed ? "Armed" : "Standby")
        .accessibilityHint(canToggle ? "Double tap to toggle Sentry Mode" : "Lock vehicle to arm Sentry Mode")
    }

    // MARK: - Auto-Sentry & Trusted Areas

    private var autoSentrySection: some View {
        let settings = store.automationSettings
        let autoBinding = Binding<Bool>(
            get: { store.automationSettings.autoSentryEnabled },
            set: { store.setAutoSentryEnabled($0) }
        )
        let notifyBinding = Binding<Bool>(
            get: { store.automationSettings.notificationsEnabled },
            set: { store.setAutomationNotificationsEnabled($0) }
        )

        return VStack(alignment: .leading, spacing: 10) {
            NordicSectionHeader(title: "AUTO-SENTRY & TRUSTED AREAS")

            VStack(spacing: 0) {
                Toggle(isOn: autoBinding) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto-Arm Sentry When Locked")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                        Text("Arms outside trusted zones whenever parked & locked")
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.textSecondary)
                    }
                }
                .tint(palette.accentPine)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                NordicHairline()

                Toggle(isOn: notifyBinding) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Automation Notifications")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                        Text("Shows what Sentry, Climate, or Preconditioning enabled")
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.textSecondary)
                    }
                }
                .tint(palette.accentPine)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                NordicHairline()

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Trusted Areas (Skip Auto-Arm)")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(palette.textPrimary)
                            Text("e.g. Home, Office — Sentry won't auto-arm here")
                                .font(.system(size: 11.5))
                                .foregroundStyle(palette.textSecondary)
                        }

                        Spacer(minLength: 8)

                        Button {
                            zoneEditorMode = .add
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "plus")
                                    .font(.system(size: 11, weight: .bold))
                                Text("Add Zone")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .lineLimit(1)
                            }
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundStyle(palette.accentPine)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 30)
                            .background(Capsule().fill(palette.accentPineSoft))
                            .overlay(Capsule().strokeBorder(palette.accentPineBorder, lineWidth: 1))
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(NordicPressScaleStyle())
                        .padding(.vertical, -7)
                    }

                    if settings.trustedZones.isEmpty {
                        Text("No trusted areas added yet. Tap \"Add Zone\" at Home or Office using your car's current GPS.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.textTertiary)
                            .padding(.vertical, 4)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(settings.trustedZones) { zone in
                                HStack(spacing: 4) {
                                    Button {
                                        zoneEditorMode = .edit(zone)
                                    } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: "mappin.circle.fill")
                                                .font(.system(size: 15))
                                                .foregroundStyle(palette.accentPine)

                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(zone.name)
                                                    .font(.system(size: 13, weight: .semibold))
                                                    .foregroundStyle(palette.textPrimary)
                                                Text(trustedZoneSubtitle(for: zone))
                                                    .font(.system(size: 11))
                                                    .nordicTabular()
                                                    .foregroundStyle(palette.textTertiary)
                                                    .lineLimit(2)
                                                    .multilineTextAlignment(.leading)
                                                    .privacySensitive()
                                            }

                                            Spacer(minLength: 6)

                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundStyle(palette.textTertiary)
                                        }
                                        .padding(.leading, 10)
                                        .padding(.vertical, 8)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Edit \(zone.name)")
                                    .accessibilityValue(trustedZoneSubtitle(for: zone))

                                    Button {
                                        zonePendingDeletion = zone
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundStyle(palette.sentryRed)
                                            .frame(width: 44, height: 44)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Remove \(zone.name)")
                                }
                                .background(
                                    RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                                        .fill(palette.bgSurface)
                                )
                            }
                        }
                    }

                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "bolt.badge.clock")
                            .font(.system(size: 12))
                            .foregroundStyle(palette.accentPine)
                            .padding(.top, 1)
                        Text("Walk-away tip: In Apple Shortcuts → Automation, run \"Auto-Arm Sentry Outside Trusted Zones\" immediately when CarPlay or Zeekr Bluetooth disconnects.")
                            .font(.system(size: 11))
                            .foregroundStyle(palette.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 2)
                }
                .padding(14)
            }
            .nordicCard()
        }
    }

    // MARK: - Tire Pressure Grid

    private var tirePressureSection: some View {
        let pressures = store.state.tirePressures
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                NordicSectionHeader(title: "TIRE PRESSURE")

                Spacer(minLength: 8)

                Button {
                    toggleTirePressureUnit()
                } label: {
                    HStack(spacing: 2) {
                        unitSegmentLabel("BAR", isSelected: tirePressureUnit == .bar)
                        unitSegmentLabel("PSI", isSelected: tirePressureUnit == .psi)
                    }
                    .padding(2)
                    .frame(height: 28)
                    .background(Capsule(style: .continuous).fill(palette.bgSurface))
                    .overlay(Capsule(style: .continuous).strokeBorder(palette.borderHairline, lineWidth: 1))
                    .fixedSize()
                    .frame(minHeight: 44)
                    .contentShape(Capsule())
                }
                .buttonStyle(NordicPressScaleStyle())
                .accessibilityLabel("Tire pressure unit")
                .accessibilityValue(tirePressureUnit.label)
                .accessibilityHint("Double tap to switch between bar and psi")
            }

            LazyVGrid(columns: twoColumnGrid, spacing: NordicSpacing.gridGap) {
                tireCard(corner: "Front Left", bar: pressures.frontLeftBar)
                tireCard(corner: "Front Right", bar: pressures.frontRightBar)
                tireCard(corner: "Rear Left", bar: pressures.rearLeftBar)
                tireCard(corner: "Rear Right", bar: pressures.rearRightBar)
            }
        }
    }

    private func unitSegmentLabel(_ title: String, isSelected: Bool) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(0.3)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(isSelected ? palette.accentPine : palette.textTertiary)
            .frame(width: 36, height: 24)
            .background(
                Capsule(style: .continuous)
                    .fill(isSelected ? palette.accentPineSoft : Color.clear)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(isSelected ? palette.accentPineBorder : Color.clear, lineWidth: 1)
            )
    }

    private func tireCard(corner: String, bar: Double) -> some View {
        let status = TirePressureStatus.from(bar: bar)
        let isUnavailable = (status == .unavailable)
        let formattedPressure = isUnavailable ? "—" : tirePressureUnit.formattedValue(fromBar: bar)
        let statusColor: Color = {
            switch status {
            case .unavailable: return palette.textTertiary
            case .low: return palette.sentryRed
            case .nominal: return palette.accentPine
            case .high: return palette.warningAmber
            }
        }()
        let statusDisplay = isUnavailable ? "—" : status.label
        let accessibilitySummary = isUnavailable
            ? "\(corner) tire pressure unavailable"
            : "\(corner) tire pressure \(formattedPressure), \(status.label)"
        return Button {
            toggleTirePressureUnit()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(corner)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    Spacer(minLength: 4)

                    Text(statusDisplay)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(statusColor)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }

                Text(formattedPressure)
                    .font(.system(size: 17, weight: .semibold))
                    .nordicTabular()
                    .foregroundStyle(isUnavailable ? palette.textTertiary : palette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, minHeight: 50, maxHeight: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .nordicCard(borderColor: status == .low ? palette.sentryRed.opacity(0.45) : palette.borderHairline)
        }
        .buttonStyle(NordicPressScaleStyle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary)
        .accessibilityHint("Tap to switch between bar and psi")
    }

    // MARK: - Vehicle Specs Summary Card

    private var privilegeSpecsSection: some View {
        let specs = store.state.specs
        let formattedTow = specs.brakedTowingKg.formatted(.number.grouping(.automatic))

        return VStack(alignment: .leading, spacing: 10) {
            NordicSectionHeader(title: "\(specs.modelName.uppercased()) TELEMETRY")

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

                NordicHairline()

                HStack(spacing: 0) {
                    specCell(
                        label: "WLTP Range",
                        value: String(format: "%d km · %.1f kWh/100", specs.wltpRangeKm, specs.wltpConsumptionKWhPer100Km)
                    )

                    Rectangle()
                        .fill(palette.borderHairline)
                        .frame(width: 1)

                    specCell(
                        label: "Cargo / Tow",
                        value: "\(specs.tailgateVolumeLiters) + \(specs.frunkVolumeLiters) L · \(formattedTow) kg"
                    )
                }
            }
            .nordicCard()
        }
    }

    private func trustedZoneSubtitle(for zone: TrustedZone) -> String {
        let radiusText = "\(Int(zone.radiusMeters)) m radius"
        if let address = zone.address?.trimmingCharacters(in: .whitespacesAndNewlines), !address.isEmpty {
            return "\(address) · \(radiusText)"
        }
        return String(format: "%.4f, %.4f · %@", zone.latitude, zone.longitude, radiusText)
    }

    private func specCell(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.textTertiary)
                .lineLimit(1)

            Text(value)
                .font(.system(size: 12.5, weight: .semibold))
                .nordicTabular()
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
    }
}

private enum TrustedZoneEditorMode: Identifiable {
    case add
    case edit(TrustedZone)

    var id: String {
        switch self {
        case .add:
            return "add"
        case .edit(let zone):
            return "edit-\(zone.id.uuidString)"
        }
    }
}

private struct TrustedZoneEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.nordicPalette) private var palette

    let mode: TrustedZoneEditorMode
    let carLatitude: Double
    let carLongitude: Double
    let localityHint: String
    let onSave: (String, Double, Double, Double, String?) -> Void

    @State private var name: String
    @State private var latitudeText: String
    @State private var longitudeText: String
    @State private var radiusMeters: Double
    @State private var searchCompleter = AddressSearchCompleter()
    @State private var selectedAddressNote: String?
    @State private var addressCoordinates: (Double, Double)?
    @State private var addressResolutionError: String?
    @State private var isResolvingAddress = false
    @State private var addressResolutionTask: Task<Void, Never>?
    @State private var addressResolutionToken: UInt64 = 0

    init(
        mode: TrustedZoneEditorMode,
        carLatitude: Double,
        carLongitude: Double,
        localityHint: String,
        onSave: @escaping (String, Double, Double, Double, String?) -> Void
    ) {
        self.mode = mode
        self.carLatitude = carLatitude
        self.carLongitude = carLongitude
        self.localityHint = localityHint
        self.onSave = onSave

        switch mode {
        case .add:
            let hasValidCar = VehicleAutomationPolicy.isValidCoordinate(latitude: carLatitude, longitude: carLongitude)
            _name = State(initialValue: "Home")
            _latitudeText = State(initialValue: hasValidCar ? String(format: "%.6f", carLatitude) : "")
            _longitudeText = State(initialValue: hasValidCar ? String(format: "%.6f", carLongitude) : "")
            _radiusMeters = State(initialValue: TrustedZone.defaultRadiusMeters)
            _selectedAddressNote = State(initialValue: hasValidCar ? Self.usableAddressHint(localityHint) : nil)
            _addressCoordinates = State(initialValue: hasValidCar ? (carLatitude, carLongitude) : nil)
        case .edit(let zone):
            _name = State(initialValue: zone.name)
            _latitudeText = State(initialValue: String(format: "%.6f", zone.latitude))
            _longitudeText = State(initialValue: String(format: "%.6f", zone.longitude))
            _radiusMeters = State(initialValue: zone.radiusMeters)
            _selectedAddressNote = State(initialValue: zone.address)
            _addressCoordinates = State(initialValue: (zone.latitude, zone.longitude))
        }
    }

    private var hasValidCarLocation: Bool {
        VehicleAutomationPolicy.isValidCoordinate(latitude: carLatitude, longitude: carLongitude)
    }

    private var isEditing: Bool {
        if case .edit = mode { return true }
        return false
    }

    private var parsedCoordinates: (Double, Double)? {
        guard let lat = Double(latitudeText.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")),
              let lon = Double(longitudeText.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")),
              VehicleAutomationPolicy.isValidCoordinate(latitude: lat, longitude: lon)
        else {
            return nil
        }
        return (lat, lon)
    }

    private static func usableAddressHint(_ candidate: String) -> String? {
        let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("°") else { return nil }
        return trimmed
    }

    private func effectiveAddress(for lat: Double, lon: Double) -> String? {
        guard let note = selectedAddressNote?.trimmingCharacters(in: .whitespacesAndNewlines),
              !note.isEmpty
        else {
            return nil
        }
        if let coords = addressCoordinates {
            guard abs(coords.0 - lat) < 1e-4 && abs(coords.1 - lon) < 1e-4 else {
                return nil
            }
        }
        return note
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Area Name") {
                    TextField("e.g. Home, Office", text: $name)
                    HStack(spacing: 8) {
                        ForEach(["Home", "Office", "Gym"], id: \.self) { preset in
                            Button(preset) {
                                name = preset
                            }
                            .buttonStyle(.bordered)
                            .tint(name == preset ? palette.accentPine : palette.textSecondary)
                        }
                    }
                }

                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(palette.textTertiary)
                        TextField("Search street, office, or place…", text: $searchCompleter.query)
                            .autocorrectionDisabled()
                        if isResolvingAddress || searchCompleter.isSearching {
                            ProgressView()
                                .controlSize(.small)
                        } else if !searchCompleter.query.isEmpty {
                            Button {
                                addressResolutionError = nil
                                searchCompleter.clear()
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(palette.textTertiary)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Clear search")
                        }
                    }

                    ForEach(searchCompleter.results, id: \.self) { completion in
                        Button {
                            selectAddressCompletion(completion)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(completion.title)
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(palette.textPrimary)
                                if !completion.subtitle.isEmpty {
                                    Text(completion.subtitle)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(palette.textSecondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                    }

                    if let searchError = searchCompleter.lastError ?? addressResolutionError {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(palette.sentryRed)
                            Text(searchError)
                                .font(.system(size: 12))
                                .foregroundStyle(palette.sentryRed)
                        }
                    } else if let selectedAddressNote, !selectedAddressNote.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(palette.accentPine)
                            Text(selectedAddressNote)
                                .font(.system(size: 12))
                                .foregroundStyle(palette.textSecondary)
                                .privacySensitive()
                        }
                    }
                } header: {
                    Text("Search Address")
                } footer: {
                    Text("Powered by Apple Maps search — type an address to fill coordinates automatically.")
                }

                Section {
                    HStack {
                        Text("Latitude")
                        Spacer()
                        TextField("59.3293", text: $latitudeText)
                            .multilineTextAlignment(.trailing)
                            .nordicTabular()
                            .frame(maxWidth: 160)
                            .privacySensitive()
                            #if os(iOS)
                            .keyboardType(.numbersAndPunctuation)
                            #endif
                    }
                    HStack {
                        Text("Longitude")
                        Spacer()
                        TextField("18.0686", text: $longitudeText)
                            .multilineTextAlignment(.trailing)
                            .nordicTabular()
                            .frame(maxWidth: 160)
                            .privacySensitive()
                            #if os(iOS)
                            .keyboardType(.numbersAndPunctuation)
                            #endif
                    }
                    Button(hasValidCarLocation ? "Use Current Car Location (\(localityHint))" : "Use Current Car Location (Unavailable)") {
                        cancelPendingAddressResolution()
                        addressResolutionError = nil
                        latitudeText = String(format: "%.6f", carLatitude)
                        longitudeText = String(format: "%.6f", carLongitude)
                        selectedAddressNote = Self.usableAddressHint(localityHint)
                        addressCoordinates = (carLatitude, carLongitude)
                    }
                    .foregroundStyle(hasValidCarLocation ? palette.accentPine : palette.textTertiary)
                    .disabled(!hasValidCarLocation)
                } header: {
                    Text("Coordinates")
                } footer: {
                    Text("Pre-filled from your Zeekr 7X's GPS, or updated from address search.")
                }

                Section {
                    Slider(
                        value: $radiusMeters,
                        in: TrustedZone.radiusRange,
                        step: 25
                    )
                    .tint(palette.accentPine)
                } header: {
                    Text("Geofence Radius: \(Int(radiusMeters)) m")
                        .nordicTabular()
                }
            }
            .navigationTitle(isEditing ? "Edit Trusted Area" : "Add Trusted Area")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmedName.isEmpty, let (lat, lon) = parsedCoordinates {
                            onSave(trimmedName, lat, lon, radiusMeters, effectiveAddress(for: lat, lon: lon))
                            dismiss()
                        }
                    }
                    .disabled(isResolvingAddress || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || parsedCoordinates == nil)
                }
            }
        }
        .onChange(of: latitudeText) { _, _ in
            if isResolvingAddress {
                cancelPendingAddressResolution()
            }
        }
        .onChange(of: longitudeText) { _, _ in
            if isResolvingAddress {
                cancelPendingAddressResolution()
            }
        }
        .onDisappear {
            cancelPendingAddressResolution()
        }
    }

    private func cancelPendingAddressResolution() {
        addressResolutionToken &+= 1
        addressResolutionTask?.cancel()
        addressResolutionTask = nil
        isResolvingAddress = false
    }

    private func selectAddressCompletion(_ completion: MKLocalSearchCompletion) {
        cancelPendingAddressResolution()
        addressResolutionError = nil
        let token = addressResolutionToken
        isResolvingAddress = true
        let suggestedTitle = completion.title.trimmingCharacters(in: .whitespacesAndNewlines)
        addressResolutionTask = Task {
            let resolved = await searchCompleter.resolve(completion)
            guard !Task.isCancelled, token == addressResolutionToken else { return }
            isResolvingAddress = false
            addressResolutionTask = nil
            guard let resolved else {
                addressResolutionError = "Could not resolve coordinates for \"\(completion.title)\". Try another result or enter coordinates manually."
                return
            }
            latitudeText = String(format: "%.6f", resolved.latitude)
            longitudeText = String(format: "%.6f", resolved.longitude)
            selectedAddressNote = resolved.address
            addressCoordinates = (resolved.latitude, resolved.longitude)
            if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !suggestedTitle.isEmpty {
                name = suggestedTitle
            }
            searchCompleter.clear()
        }
    }
}

private struct VehicleMapPinView: View {
    @Environment(\.nordicPalette) private var palette
    let haloPulse: Bool
    let isSentryArmed: Bool

    private var pinColor: Color {
        isSentryArmed ? palette.sentryRed : palette.mapPinDot
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(pinColor.opacity(haloPulse ? 0.10 : 0.22))
                .frame(width: 44, height: 44)
                .scaleEffect(haloPulse ? 1.24 : 0.92)

            Circle()
                .fill(pinColor.opacity(0.18))
                .frame(width: 30, height: 30)

            Circle()
                .fill(pinColor)
                .frame(width: 14, height: 14)
                .overlay(
                    Circle()
                        .strokeBorder(palette.mapPinStroke, lineWidth: 2.5)
                )
                .shadow(color: pinColor.opacity(0.45), radius: 6, x: 0, y: 0)
        }
    }
}

private struct ExpandedVehicleMapView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.nordicPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    let location: VehicleLocation
    let modelName: String
    let trustedZones: [TrustedZone]
    let isSentryArmed: Bool

    @State private var cameraPosition: MapCameraPosition
    @State private var currentRegion: MKCoordinateRegion?
    @State private var useSatellite = false
    @State private var haloPulse = false
    @State private var isVisible = false

    init(location: VehicleLocation, modelName: String, trustedZones: [TrustedZone], isSentryArmed: Bool) {
        self.location = location
        self.modelName = modelName
        self.trustedZones = trustedZones
        self.isSentryArmed = isSentryArmed

        if VehicleAutomationPolicy.isValidCoordinate(latitude: location.latitude, longitude: location.longitude) {
            let initialRegion = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude),
                latitudinalMeters: 600,
                longitudinalMeters: 600
            )
            _cameraPosition = State(initialValue: .region(initialRegion))
            _currentRegion = State(initialValue: initialRegion)
        } else if let firstZone = trustedZones.first,
                  VehicleAutomationPolicy.isValidCoordinate(latitude: firstZone.latitude, longitude: firstZone.longitude) {
            let zoneRegion = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: firstZone.latitude, longitude: firstZone.longitude),
                latitudinalMeters: 800,
                longitudinalMeters: 800
            )
            _cameraPosition = State(initialValue: .region(zoneRegion))
            _currentRegion = State(initialValue: zoneRegion)
        } else {
            _cameraPosition = State(initialValue: .automatic)
            _currentRegion = State(initialValue: nil)
        }
    }

    private var vehicleCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude)
    }

    private var hasValidVehicleCoordinate: Bool {
        VehicleAutomationPolicy.isValidCoordinate(
            latitude: vehicleCoordinate.latitude,
            longitude: vehicleCoordinate.longitude
        )
    }

    var body: some View {
        ZStack {
            Map(position: $cameraPosition, interactionModes: .all) {
                if hasValidVehicleCoordinate {
                    Annotation(modelName, coordinate: vehicleCoordinate) {
                        VehicleMapPinView(haloPulse: haloPulse, isSentryArmed: isSentryArmed)
                    }
                }

                ForEach(trustedZones.filter {
                    VehicleAutomationPolicy.isValidCoordinate(latitude: $0.latitude, longitude: $0.longitude)
                }) { zone in
                    MapCircle(
                        center: CLLocationCoordinate2D(latitude: zone.latitude, longitude: zone.longitude),
                        radius: zone.radiusMeters
                    )
                    .foregroundStyle(palette.accentPine.opacity(0.14))
                    .stroke(palette.accentPine.opacity(0.65), lineWidth: 1.5)

                    Annotation(zone.name, coordinate: CLLocationCoordinate2D(latitude: zone.latitude, longitude: zone.longitude)) {
                        Text(zone.name)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(palette.accentPineBorder, lineWidth: 1))
                    }
                }
            }
            .mapStyle(useSatellite ? .hybrid(elevation: .realistic) : .standard(elevation: .realistic))
            .mapControls {
                MapCompass()
            }
            .onMapCameraChange(frequency: .onEnd) { context in
                currentRegion = context.region
            }
            .safeAreaPadding(.top, 60)
            .ignoresSafeArea()

            VStack {
                // Top Header Bar
                HStack(spacing: 10) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .frame(width: 44, height: 44)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(Circle().strokeBorder(palette.borderHairline, lineWidth: 1))
                    }
                    .accessibilityLabel("Close expanded map")

                    VStack(alignment: .leading, spacing: 2) {
                        Text(location.locality)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                            .privacySensitive()
                        Text(location.formattedCoordinates)
                            .font(.system(size: 11))
                            .nordicTabular()
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                            .privacySensitive()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                            .strokeBorder(palette.borderHairline, lineWidth: 1)
                    )

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, NordicSpacing.horizontalMargin)
                .padding(.top, 8)

                Spacer()

                // Bottom-right Zoom & Recenter Controls
                HStack {
                    Spacer()

                    VStack(spacing: 10) {
                        VStack(spacing: 0) {
                            Button {
                                zoom(by: 0.5)
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(palette.textPrimary)
                                    .frame(width: 44, height: 44)
                            }
                            .accessibilityLabel("Zoom in")

                            Divider()
                                .frame(width: 30)

                            Button {
                                zoom(by: 2.0)
                            } label: {
                                Image(systemName: "minus")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(palette.textPrimary)
                                    .frame(width: 44, height: 44)
                            }
                            .accessibilityLabel("Zoom out")
                        }
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(palette.borderHairline, lineWidth: 1)
                        )

                        Button {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                useSatellite.toggle()
                            }
                        } label: {
                            Image(systemName: useSatellite ? "map.fill" : "globe.europe.africa.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(useSatellite ? palette.accentPine : palette.textPrimary)
                                .frame(width: 44, height: 44)
                                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(palette.borderHairline, lineWidth: 1)
                                )
                        }
                        .accessibilityLabel(useSatellite ? "Switch to standard map" : "Switch to satellite map")

                        Button {
                            recenter()
                        } label: {
                            Image(systemName: "location.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(hasValidVehicleCoordinate ? palette.accentPine : palette.textTertiary)
                                .frame(width: 44, height: 44)
                                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(palette.borderHairline, lineWidth: 1)
                                )
                        }
                        .disabled(!hasValidVehicleCoordinate)
                        .accessibilityLabel("Recenter on vehicle")
                    }
                    .padding(.trailing, 16)
                    .padding(.bottom, 24)
                }
            }
        }
        .onAppear {
            isVisible = true
            updateExpandedHaloPulse()
        }
        .onDisappear {
            isVisible = false
            haloPulse = false
        }
        .onChange(of: scenePhase) { _, _ in
            updateExpandedHaloPulse()
        }
        .onChange(of: reduceMotion) { _, _ in
            updateExpandedHaloPulse()
        }
    }

    private func updateExpandedHaloPulse() {
        if isVisible && scenePhase == .active && !reduceMotion {
            withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) {
                haloPulse = true
            }
        } else {
            withAnimation(reduceMotion ? nil : NordicAnimation.snappyEase) {
                haloPulse = false
            }
        }
    }

    private func zoom(by factor: Double) {
        let baseRegion: MKCoordinateRegion
        if let currentRegion {
            baseRegion = currentRegion
        } else if hasValidVehicleCoordinate {
            baseRegion = MKCoordinateRegion(
                center: vehicleCoordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
            )
        } else if let firstZone = trustedZones.first(where: {
            VehicleAutomationPolicy.isValidCoordinate(latitude: $0.latitude, longitude: $0.longitude)
        }) {
            baseRegion = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: firstZone.latitude, longitude: firstZone.longitude),
                span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
            )
        } else {
            baseRegion = MKCoordinateRegion(
                center: CLLocationCoordinate2D(
                    latitude: VehicleLocation.stockholmDefault.latitude,
                    longitude: VehicleLocation.stockholmDefault.longitude
                ),
                span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
            )
        }

        let minDelta = 0.0008
        let maxDelta = 60.0
        let nextLat = min(maxDelta, max(minDelta, baseRegion.span.latitudeDelta * factor))
        let nextLon = min(maxDelta, max(minDelta, baseRegion.span.longitudeDelta * factor))
        let nextRegion = MKCoordinateRegion(
            center: baseRegion.center,
            span: MKCoordinateSpan(latitudeDelta: nextLat, longitudeDelta: nextLon)
        )
        currentRegion = nextRegion
        withAnimation(.easeInOut(duration: 0.25)) {
            cameraPosition = .region(nextRegion)
        }
    }

    private func recenter() {
        guard hasValidVehicleCoordinate else { return }
        let region = MKCoordinateRegion(
            center: vehicleCoordinate,
            latitudinalMeters: 550,
            longitudinalMeters: 550
        )
        currentRegion = region
        withAnimation(.easeInOut(duration: 0.3)) {
            cameraPosition = .region(region)
        }
    }
}

private extension View {
    @ViewBuilder
    func expandedMapPresentation<Content: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        #if os(macOS)
        self.sheet(isPresented: isPresented) {
            content()
                .frame(minWidth: 393, minHeight: 680)
        }
        #else
        self.fullScreenCover(isPresented: isPresented, content: content)
        #endif
    }
}
