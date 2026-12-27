import SwiftUI

// MARK: - Home Screen

public struct HomeView: View {
    @Environment(VehicleStore.self) private var store
    @Environment(\.nordicPalette) private var palette
    @AppStorage("zeekr7x.showWLTPRange") private var showWLTPRange = false
    @AppStorage("zeekr7x.weatherAtmosphereEnabled") private var weatherAtmosphereEnabled = true

    @State private var showUnlockConfirmation = false
    @State private var showTailgateConfirmation = false
    @State private var showDisarmSentryConfirmation = false
    @State private var pendingAuthTask: Task<Void, Never>?

    public let onNavigate: (AppRoute) -> Void

    public init(onNavigate: @escaping (AppRoute) -> Void) {
        self.onNavigate = onNavigate
    }

    public var body: some View {
        ZStack(alignment: .top) {
            if weatherAtmosphereEnabled {
                WeatherAtmosphereView(kind: store.activeAtmosphereKind)
                    .frame(height: 340)
                    .ignoresSafeArea(edges: .top)
                    .transition(.opacity)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    headerSection
                    HeroStageView()
                        .padding(.top, NordicSpacing.xs)
                        .padding(.bottom, NordicSpacing.xs)
                    weatherReadoutRow
                        .padding(.bottom, NordicSpacing.md)
                    quickActionBar
                        .padding(.bottom, NordicSpacing.lg)
                    navigationList
                }
                .nordicReadableWidth()
                .padding(.bottom, NordicSpacing.bottomSafeScroll)
            }
            .refreshable {
                await store.refreshStatusAsync(forceFresh: true)
            }
        }
        .background(palette.bgPrimary.ignoresSafeArea())
        .sensoryFeedback(.selection, trigger: showWLTPRange)
        .sensoryFeedback(.selection, trigger: weatherAtmosphereEnabled)
        .task {
            store.refreshWeatherIfNeeded()
        }
        .onDisappear {
            pendingAuthTask?.cancel()
            pendingAuthTask = nil
        }
        .confirmationDialog(
            "Unlock Zeekr 7X?",
            isPresented: $showUnlockConfirmation,
            titleVisibility: .visible
        ) {
            Button("Unlock Vehicle", role: .destructive) {
                pendingAuthTask?.cancel()
                pendingAuthTask = store.performDeviceAuthenticatedAction(reason: "Authenticate to unlock your Zeekr 7X.") {
                    store.setLocked(false)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will remotely unlock all doors on your Zeekr 7X.")
        }
        .confirmationDialog(
            "Open Power Tailgate?",
            isPresented: $showTailgateConfirmation,
            titleVisibility: .visible
        ) {
            Button("Open Tailgate", role: .destructive) {
                pendingAuthTask?.cancel()
                pendingAuthTask = store.performDeviceAuthenticatedAction(reason: "Authenticate to open the power tailgate.") {
                    store.setTailgate(open: true)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Ensure adequate overhead and rear clearance before opening.")
        }
        .confirmationDialog(
            "Disarm Sentry Mode?",
            isPresented: $showDisarmSentryConfirmation,
            titleVisibility: .visible
        ) {
            Button("Disarm Sentry", role: .destructive) {
                pendingAuthTask?.cancel()
                pendingAuthTask = store.performDeviceAuthenticatedAction(reason: "Authenticate to disarm Sentry Mode.") {
                    store.setSentry(armed: false)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This disables 360° perimeter monitoring until you re-arm it.")
        }
    }

    // MARK: - Top Header

    private var homeHeaderStatus: (text: String, color: Color) {
        switch store.state.chargingState {
        case .charging:
            if let power = store.state.reportedChargePowerKW, power > 0.1 {
                return ("Charging, \(store.state.liveChargePowerLabel)", palette.chargingBlue)
            }
            return ("Charging", palette.chargingBlue)
        case .connectedPaused:
            return ("Plugged in", palette.textSecondary)
        case .completed:
            return ("Charge complete", palette.accentPine)
        case .unplugged:
            if store.state.isChargePortOpen {
                return ("Charge port open", palette.textSecondary)
            }
            if !store.state.isLocked {
                return ("Unlocked", palette.warningAmber)
            }
            return ("Parked", palette.textSecondary)
        }
    }

    private var headerSection: some View {
        let status = homeHeaderStatus

        return HStack(alignment: .top, spacing: NordicSpacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(store.state.specs.modelName)
                    .font(NordicFont.scaled(.title2, weight: .semibold))
                    .tracking(-0.78)
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Text(status.text)
                    .font(NordicFont.scaled(.footnote, weight: .regular))
                    .nordicTabular()
                    .foregroundStyle(status.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }

            Spacer(minLength: 4)

            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: NordicSpacing.sm) {
                    NordicBatteryGlyph(socPercent: store.state.stateOfChargePercent)

                    Text("\(store.state.stateOfChargePercent)%")
                        .font(NordicFont.scaled(.callout, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                        .nordicTabular()
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }

                Button {
                    withAnimation(NordicAnimation.nordicEase(duration: 0.2)) {
                        showWLTPRange.toggle()
                    }
                } label: {
                    let displayedKm = showWLTPRange
                        ? store.state.wltpEstimatedRangeKm
                        : store.state.estimatedRangeKm
                    Text(showWLTPRange ? "\(displayedKm) km WLTP" : "\(displayedKm) km")
                        .font(NordicFont.scaled(.caption, weight: .regular))
                        .foregroundStyle(palette.textSecondary)
                        .nordicTabular()
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .contentTransition(.numericText(value: Double(displayedKm)))
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, -12)
                .accessibilityLabel(
                    showWLTPRange
                        ? "\(store.state.wltpEstimatedRangeKm) kilometers WLTP range. Tap for dynamic range."
                        : "\(store.state.estimatedRangeKm) kilometers dynamic range. Tap for WLTP range."
                )
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, NordicSpacing.horizontalMargin)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    // MARK: - Quiet Live Weather Readout

    private var weatherReadoutRow: some View {
        Button {
            withAnimation(NordicAnimation.nordicEase(duration: 0.3)) {
                weatherAtmosphereEnabled.toggle()
            }
            store.showToast(
                weatherAtmosphereEnabled
                    ? "Weather atmosphere on"
                    : "Weather atmosphere off"
            )
        } label: {
            HStack(spacing: 5) {
                Image(systemName: store.activeWeatherSymbolName)
                    .font(.system(size: 11, weight: .medium))

                Text(store.activeWeatherSummaryLabel)
                    .font(NordicFont.scaled(.caption, weight: .regular))
                    .nordicTabular()
                    .lineLimit(1)
            }
            .foregroundStyle(weatherAtmosphereEnabled ? palette.textSecondary : palette.textTertiary)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(NordicPressScaleStyle())
        .padding(.vertical, -8)
        .accessibilityLabel(
            "\(store.activeWeatherSummaryLabel), weather atmosphere \(weatherAtmosphereEnabled ? "on" : "off"). Tap to toggle."
        )
    }

    // MARK: - 5 Circular Quick-Action Buttons

    private var quickActionBar: some View {
        HStack(alignment: .top, spacing: 0) {
            quickActionButton(
                systemImage: store.state.isLocked ? "lock.fill" : "lock.open.fill",
                label: store.state.isLocked ? "Locked" : "Unlocked",
                accessibilityLabel: "Door Locks",
                accessibilityValue: store.state.isLocked ? "Locked" : "Unlocked",
                isActive: store.state.isLocked
            ) {
                if store.state.isLocked {
                    showUnlockConfirmation = true
                } else {
                    store.toggleLock()
                }
            }

            Spacer(minLength: 0)

            quickActionButton(
                systemImage: "fanblades.fill",
                label: "Climate",
                accessibilityLabel: "Climate",
                accessibilityValue: store.state.isClimateActive ? "Active" : "Inactive",
                isActive: store.state.isClimateActive
            ) {
                store.toggleClimate()
            }

            Spacer(minLength: 0)

            quickActionButton(
                systemImage: "windshield.front.and.heat.waves",
                label: "Defrost",
                accessibilityLabel: "Defrost",
                accessibilityValue: store.state.isDefrostActive ? "Active" : "Inactive",
                isActive: store.state.isDefrostActive
            ) {
                store.toggleDefrost()
            }

            Spacer(minLength: 0)

            quickActionButton(
                systemImage: "suv.side.rear.open",
                label: "Tailgate",
                accessibilityLabel: "Power Tailgate",
                accessibilityValue: store.state.isTailgateOpen ? "Open" : "Closed",
                isActive: store.state.isTailgateOpen
            ) {
                if store.state.isTailgateOpen {
                    store.toggleTailgate()
                } else {
                    showTailgateConfirmation = true
                }
            }

            Spacer(minLength: 0)

            quickActionButton(
                systemImage: store.state.isSentryArmed ? "shield.fill" : "shield",
                label: "Sentry",
                accessibilityLabel: "Sentry Mode",
                accessibilityValue: store.state.isSentryArmed ? "Armed" : "Disarmed",
                isActive: store.state.isSentryArmed
            ) {
                if store.state.isSentryArmed {
                    showDisarmSentryConfirmation = true
                } else {
                    store.toggleSentry()
                }
            }
        }
        .padding(.horizontal, NordicSpacing.horizontalMargin)
    }

    private func quickActionButton(
        systemImage: String,
        label: String,
        accessibilityLabel: String,
        accessibilityValue: String,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: NordicSpacing.sm) {
                Image(systemName: systemImage)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(isActive ? palette.accentPine : palette.textPrimary)
                    .frame(width: 48, height: 48)
                    .background(
                        Circle()
                            .fill(isActive ? palette.accentPineSoft : palette.bgSurface)
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(isActive ? palette.accentPineBorder : palette.borderHairline, lineWidth: 1)
                    )

                Text(label)
                    .font(NordicFont.scaled(.caption2, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(minWidth: 56, maxWidth: 68)
            .contentShape(Rectangle())
        }
        .buttonStyle(NordicPressScaleStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(accessibilityValue)
        .accessibilityAddTraits(.isButton)
    }

    // MARK: - Full-Width Navigation List

    private var controlsSummarySubtitle: String {
        if store.state.isTailgateOpen { return "Tailgate open" }
        if store.state.isFrunkOpen { return "Frunk open" }
        if store.state.isWindowsVented { return "Windows vented" }
        if store.state.isPanoramicSunshadeClosed { return "Sunshade closed" }
        if store.state.isChargePortOpen { return "Charge port open" }
        return "All closed"
    }

    private var climateSummarySubtitle: String {
        if store.state.isClimateActive {
            return "Target \(store.state.formattedDriverTemp)°C"
        }
        return "\(Int(store.state.interiorTempC.rounded()))°C inside"
    }

    private var chargingSummarySubtitle: String {
        let limit = store.state.chargeLimitPercent
        switch store.state.chargingState {
        case .charging:
            if let power = store.state.reportedChargePowerKW, power > 0.1 {
                return store.state.liveChargePowerLabel
            }
            return "Charging"
        case .completed:
            return "\(limit)% limit reached"
        case .connectedPaused:
            return "Plugged in"
        case .unplugged:
            return store.state.isChargePortOpen ? "Charge port open" : "\(limit)% limit"
        }
    }

    private var navigationList: some View {
        VStack(spacing: 0) {
            NordicHairline()

            navigationRow(
                systemImage: "slider.horizontal.3",
                title: "Controls",
                subtitle: controlsSummarySubtitle
            ) {
                onNavigate(.controls)
            }

            NordicHairline()

            navigationRow(
                systemImage: "thermometer.medium",
                title: "Climate",
                subtitle: climateSummarySubtitle
            ) {
                onNavigate(.climate)
            }

            NordicHairline()

            navigationRow(
                systemImage: "bolt.fill",
                title: "Charging",
                subtitle: chargingSummarySubtitle
            ) {
                onNavigate(.charging)
            }

            NordicHairline()

            navigationRow(
                systemImage: "mappin.and.ellipse",
                title: "Location & Sentry",
                subtitle: store.state.location.locality,
                privacySensitiveSubtitle: true
            ) {
                onNavigate(.location)
            }

            NordicHairline()

            navigationRow(
                systemImage: "gearshape.fill",
                title: "Settings",
                subtitle: store.connectionStatusLabel
            ) {
                onNavigate(.settings)
            }

            NordicHairline()
        }
    }

    private func navigationRow(
        systemImage: String,
        title: String,
        subtitle: String,
        privacySensitiveSubtitle: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: NordicSpacing.md) {
                Image(systemName: systemImage)
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(palette.textSecondary)
                    .frame(width: 22, height: 22)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(NordicFont.scaled(.subheadline, weight: .medium))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)

                    if privacySensitiveSubtitle {
                        Text(subtitle)
                            .font(NordicFont.scaled(.caption, weight: .regular))
                            .foregroundStyle(palette.textSecondary)
                            .nordicTabular()
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                            .privacySensitive()
                    } else {
                        Text(subtitle)
                            .font(NordicFont.scaled(.caption, weight: .regular))
                            .foregroundStyle(palette.textSecondary)
                            .nordicTabular()
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                    }
                }

                Spacer(minLength: NordicSpacing.sm)

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.textTertiary)
            }
            .padding(.horizontal, NordicSpacing.horizontalMargin)
            .padding(.vertical, NordicSpacing.md)
            .contentShape(Rectangle())
        }
        .buttonStyle(NordicRowButtonStyle(highlightColor: palette.bgSurface))
    }
}
