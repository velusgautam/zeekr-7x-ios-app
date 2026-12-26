import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

// MARK: - Power Controls / Charging Screen

/// Flagship Nordic Charging experience combining Editorial Studio presentation (Variation A)
/// with compact top status pills, dynamic real-range Charge Target preview (Variation B),
/// and full-width schedule cards ordered by daily frequency (Scheduled Trip → Charge Target → Scheduled Charging).
public struct ChargingView: View {
    @Environment(VehicleStore.self) private var store
    @Environment(\.nordicPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @ScaledMetric(relativeTo: .largeTitle) private var socFontSize: CGFloat = 44
    @ScaledMetric(relativeTo: .title3) private var socUnitFontSize: CGFloat = 20

    @State private var chargingPulse = false
    @State private var isVisible = false
    @State private var showStopChargingConfirmation = false
    @State private var tripPendingDeletion: FutureTripSchedule?
    @State private var showChargingWindowError = false
    @State private var draftLimitPercent: Int = 80
    @State private var isDraggingLimit = false

    @State private var isEditingChargingPlan = false
    @State private var isEditingTravelPlan = false
    @State private var draftChargeStart = ChargingView.dateFromHHMM("01:15")
    @State private var draftChargeEnd = ChargingView.dateFromHHMM("06:45")
    @State private var draftTripDate = ChargingView.defaultNextTripDate()
    @State private var draftTripMinDate = Date()
    @State private var draftTripRepeatWeekly = false
    @State private var draftTripBatteryPrecond = true
    @State private var draftTripAC = true
    @State private var draftTripWheelHeat = false

    public init() {}

    private var displayedLimit: Int {
        isDraggingLimit ? draftLimitPercent : store.state.chargeLimitPercent
    }

    /// Real-world estimated range at a given target SoC, derived strictly from the vehicle's
    /// live reported range and current charge level rather than hypothetical WLTP figures.
    private func estimatedRealRangeKm(for targetPercent: Int) -> Int? {
        let currentSoc = store.state.stateOfChargePercent
        let currentRange = store.state.estimatedRangeKm
        guard currentSoc > 0, currentRange > 0 else { return nil }
        let kmPerPercent = Double(currentRange) / Double(currentSoc)
        return Int((kmPerPercent * Double(targetPercent)).rounded())
    }

    public var body: some View {
        VStack(spacing: 0) {
            NordicNavHeader(title: "Charging") {
                headerStatusBadge
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: NordicSpacing.md) {
                    // 1. Editorial Studio Hero (SoC + Real Estimated Range + Unobstructed Studio Car)
                    heroSection

                    // 2. Immediate Context-Aware Status & Primary Action Bar
                    //    - Actively Charging: live 3-col telemetry card + Stop Charging
                    //    - Plugged In / Stopped: compact "Target Limit Reached · At 84% (80% cap)" + Restart pill
                    //    - Unplugged: compact "No Cable Connected" + Open/Close Port pill
                    topStatusActionCard

                    // 3. Scheduled Trip (Most Frequently Used — Full Width, Above Charge Target)
                    scheduledTripCard

                    // 4. Charge Target Card (Real Dynamic km Estimate + Presets + Linear 0–100% Rail)
                    chargeTargetCard

                    // 5. Scheduled Charging (Rarely Changed — Full Width, Below Charge Target)
                    scheduledChargingCard

                    // 6. Battery Architecture Spec Caption
                    batterySpecCaption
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
        .confirmationDialog(
            "Stop Charging?",
            isPresented: $showStopChargingConfirmation,
            titleVisibility: .visible
        ) {
            Button("Stop Charging", role: .destructive) {
                withAnimation(NordicAnimation.nordicEase(duration: 0.26)) {
                    store.setCharging(active: false)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will stop the active charging session on your vehicle.")
        }
        .confirmationDialog(
            "Delete Scheduled Trip?",
            isPresented: Binding(
                get: { tripPendingDeletion != nil },
                set: { if !$0 { tripPendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let trip = tripPendingDeletion {
                Button("Delete Trip", role: .destructive) {
                    withAnimation(NordicAnimation.nordicEase(duration: 0.2)) {
                        store.deleteFutureTrip(id: trip.id)
                    }
                    tripPendingDeletion = nil
                }
            }
            Button("Cancel", role: .cancel) {
                tripPendingDeletion = nil
            }
        } message: {
            if let trip = tripPendingDeletion {
                Text("Remove departure schedule for \(trip.formattedDateLabel) at \(trip.timeHHMM)?")
            }
        }
        .onAppear {
            isVisible = true
            draftLimitPercent = store.state.chargeLimitPercent
            updatePulseAnimation(isCharging: store.state.isCharging)
            syncScheduleDraftsFromStore()
            if draftTripDate <= Date() {
                draftTripDate = Self.defaultNextTripDate()
            }
        }
        .onDisappear {
            isVisible = false
            chargingPulse = false
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active, isVisible {
                updatePulseAnimation(isCharging: store.state.isCharging)
            } else {
                chargingPulse = false
            }
        }
        .onChange(of: reduceMotion) { _, reduced in
            if reduced {
                chargingPulse = false
            } else if isVisible, scenePhase == .active {
                updatePulseAnimation(isCharging: store.state.isCharging)
            }
        }
        .onChange(of: store.state.chargeLimitPercent) { _, newLimit in
            if !isDraggingLimit {
                draftLimitPercent = newLimit
            }
        }
        .onChange(of: store.state.isCharging) { _, isCharging in
            updatePulseAnimation(isCharging: isCharging)
        }
        .onChange(of: store.state.chargingPlan) { _, _ in
            if !isEditingChargingPlan {
                syncChargingPlanDraftFromStore()
            }
        }
        .onChange(of: store.state.travelPlan) { _, _ in
            if !isEditingTravelPlan {
                syncTravelPlanDraftFromStore()
            }
        }
    }

    private func updatePulseAnimation(isCharging: Bool) {
        if isCharging && isVisible && scenePhase == .active && !reduceMotion {
            withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
                chargingPulse = true
            }
        } else {
            withAnimation(reduceMotion ? nil : NordicAnimation.snappyEase) {
                chargingPulse = false
            }
        }
    }

    private func syncScheduleDraftsFromStore() {
        syncChargingPlanDraftFromStore()
        syncTravelPlanDraftFromStore()
    }

    private func syncChargingPlanDraftFromStore() {
        draftChargeStart = Self.dateFromHHMM(store.state.chargingPlan.startTime)
        draftChargeEnd = Self.dateFromHHMM(store.state.chargingPlan.endTime)
    }

    private func syncTravelPlanDraftFromStore() {
        if store.futureTrips.isEmpty {
            draftTripBatteryPrecond = store.state.travelPlan.batteryPreconditioning
            draftTripAC = store.state.travelPlan.acPreconditioning
            draftTripWheelHeat = store.state.travelPlan.steeringWheelHeating
        }
    }

    // MARK: - Header Status Badge

    private var headerStatusBadge: some View {
        let badge = VehicleStateMachine.chargingHeaderBadge(for: store.state)
        let tint: Color = {
            switch badge.tone {
            case .chargingBlue: return palette.chargingBlue
            case .pine: return palette.accentPine
            case .heatAmber: return palette.heatAccent
            case .neutral: return badge.isHighlighted ? palette.textPrimary : palette.textTertiary
            }
        }()

        return NordicStatusPill(
            text: badge.title,
            tint: tint,
            isHighlighted: badge.isHighlighted,
            softBackground: tint.opacity(palette.mode == .night ? 0.16 : 0.11),
            borderTint: tint.opacity(0.32)
        )
    }

    // MARK: - 1. Editorial Studio Hero (Variation A)

    private var heroSection: some View {
        let soc = store.state.stateOfChargePercent
        let specs = store.state.specs
        let isNight = palette.mode == .night
        let snapshot = VehicleStateMachine.chargingStageSnapshot(
            for: store.state,
            isDarkMode: isNight,
            assetExists: NordicAssetImage.exists(named:)
        )
        let resolvedAsset = snapshot.assetName

        return VStack(spacing: 2) {
            // Crisp Typographic Metric Row
            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text("\(soc)")
                            .font(.system(size: socFontSize, weight: .semibold))
                            .tracking(-1.5)
                            .nordicTabular()
                            .foregroundStyle(palette.textPrimary)

                        Text("%")
                            .font(.system(size: socUnitFontSize, weight: .medium))
                            .foregroundStyle(palette.textSecondary)
                    }
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                    Text(String(format: "%.0f kWh %@ · %.0f kWh usable", specs.grossBatteryKWh, specs.batteryChemistry, specs.usableBatteryKWh))
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(palette.textTertiary)
                        .nordicTabular()
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 2) {
                    HStack(spacing: 5) {
                        Image(systemName: store.state.isCharging ? "bolt.fill" : "road.lanes")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(store.state.isCharging ? palette.chargingBlue : palette.accentPine)

                        Text("\(store.state.estimatedRangeKm) km")
                            .font(.system(size: 17, weight: .semibold))
                            .nordicTabular()
                            .foregroundStyle(palette.textPrimary)
                    }
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                    Text("Estimated Range")
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(palette.textTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .padding(.horizontal, 2)

            // Unobstructed Full-Bleed Studio Vehicle (unified .fit 16:9 height across Light & Dark)
            ZStack {
                if !isNight {
                    EllipticalGradient(
                        stops: [
                            .init(color: Color.black.opacity(0.08), location: 0.0),
                            .init(color: Color.clear, location: 0.72)
                        ],
                        center: UnitPoint(x: 0.5, y: 0.84),
                        startRadiusFraction: 0.0,
                        endRadiusFraction: 0.50
                    )
                    .frame(height: 184)
                }

                ZStack {
                    NordicAssetImage(resolvedAsset, contentMode: .fit)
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
                                    .init(color: .black, location: 0.05),
                                    .init(color: .black, location: 0.95),
                                    .init(color: .clear, location: 1.0)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .overlay {
                            if isNight {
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
                            }
                        }
                        .id(resolvedAsset)
                        .transition(.opacity)

                    ZStack {
                        ElectricCableFlowOverlay(
                            angle: snapshot.angle,
                            isActive: snapshot.overlays.showsCableFlow,
                            isAnimating: isVisible && scenePhase == .active && !reduceMotion,
                            chargePowerKW: store.state.liveChargePowerKW,
                            isDarkMode: isNight,
                            electricBlue: palette.chargingBlue,
                            deepBlue: palette.chargingBlueDeep,
                            coreWhiteBlue: palette.chargingBlueCore
                        )
                        ChargePortStateAuraOverlay(
                            angle: snapshot.angle,
                            auraMode: snapshot.overlays.portAuraMode,
                            isAnimating: isVisible && scenePhase == .active && !reduceMotion,
                            chargePowerKW: store.state.liveChargePowerKW,
                            isDarkMode: isNight,
                            electricBlue: palette.chargingBlue,
                            warningAmber: palette.warningAmber
                        )
                    }
                    .allowsHitTesting(false)
                }
                .animation(reduceMotion ? nil : NordicAnimation.nordicEase(duration: 0.35), value: resolvedAsset)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .frame(height: 184)
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, -NordicSpacing.horizontalMargin)
        }
    }

    // MARK: - 2. Immediate Context-Aware Status & Action Card

    private var topStatusActionCard: some View {
        let cState = store.state.chargingState
        let soc = store.state.stateOfChargePercent
        let limit = store.state.chargeLimitPercent

        return Group {
            switch cState {
            case .charging:
                // Actively Charging Card (Variation A — Live 3-col Telemetry + Stop Charging)
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(palette.chargingBlueSoft)
                                .frame(width: 40, height: 40)

                            Image(systemName: "bolt.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(palette.chargingBlue)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Actively Charging")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(1)

                            Text("Charging toward \(limit)% target")
                                .font(.system(size: 12.5, weight: .regular))
                                .nordicTabular()
                                .foregroundStyle(palette.textSecondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }

                        Spacer(minLength: 4)
                    }

                    // Single Unified Telemetry Strip with Vertical Hairlines
                    HStack(spacing: 0) {
                        liveStatColumn(label: "POWER", value: store.state.liveChargePowerLabel, accent: true, accentColor: palette.chargingBlue)
                        verticalHairline
                        liveStatColumn(label: "VOLTAGE", value: store.state.liveChargeVoltageLabel, accent: false)
                        verticalHairline
                        liveStatColumn(label: "REMAINING", value: store.state.estimatedTimeToLimitLabel, accent: false)
                    }
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                            .fill(palette.bgSurface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                            .strokeBorder(palette.borderHairline, lineWidth: 1)
                    )

                    Button {
                        showStopChargingConfirmation = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 10.5, weight: .bold))
                            Text("Stop Charging")
                                .font(.system(size: 14, weight: .semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(palette.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                                .fill(palette.bgSurface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                                .strokeBorder(palette.borderSubtle, lineWidth: 1)
                        )
                    }
                    .buttonStyle(NordicPressScaleStyle())
                    .disabled(store.isCommandInFlight(.charging))
                    .opacity(store.isCommandInFlight(.charging) ? 0.45 : 1.0)
                }
                .padding(16)
                .nordicCard()

            case .connectedPaused, .completed:
                // Compact Top Pill Bar (Variation B): "Target Limit Reached · At 84% (80% cap)" + Restart Pill
                let reached = soc >= limit
                let isBusy = store.isCommandInFlight(.charging)
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(reached ? "Target Limit Reached" : "Charging Stopped")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)

                        Text(reached ? "At \(soc)% (\(limit)% cap)" : "Cable ready · Press to resume")
                            .font(.system(size: 12, weight: .regular))
                            .nordicTabular()
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                    }

                    Spacer(minLength: 6)

                    Button {
                        withAnimation(NordicAnimation.nordicEase(duration: 0.26)) {
                            store.setCharging(active: true)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if isBusy {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(palette.textOnAccent)
                            } else {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            Text(isBusy ? "Restarting…" : "Restart Charging")
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(palette.textOnAccent)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(
                            Capsule(style: .continuous)
                                .fill(palette.accentPine)
                        )
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(NordicPressScaleStyle())
                    .disabled(!VehicleStateMachine.canRestartCharging(in: store.state) || isBusy)
                    .opacity((!VehicleStateMachine.canRestartCharging(in: store.state) || isBusy) ? 0.45 : 1.0)
                }
                .padding(.leading, 16)
                .padding(.trailing, 12)
                .padding(.vertical, 12)
                .nordicCard()

            case .unplugged:
                // Compact Unplugged Pill Bar: "No Cable Connected" + Interactive Port Toggle Button
                let isPortOpen = store.state.isChargePortOpen
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("No Cable Connected")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)

                        Text(isPortOpen ? "Charge port open · Type 2 / CCS2" : "Charge port closed · Type 2 / CCS2")
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                    }

                    Spacer(minLength: 6)

                    Button {
                        withAnimation(NordicAnimation.nordicEase(duration: 0.26)) {
                            store.toggleChargePort()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isPortOpen ? "bolt.circle.fill" : "bolt.circle")
                                .font(.system(size: 13.5, weight: .semibold))
                            Text(isPortOpen ? "Close Port" : "Open Port")
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(isPortOpen ? palette.accentPine : palette.textPrimary)
                        .padding(.horizontal, 12)
                        .frame(minWidth: 112, minHeight: 38)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isPortOpen ? palette.accentPineSoft : palette.bgSurface)
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(isPortOpen ? palette.accentPineBorder : palette.borderSubtle, lineWidth: 1)
                        )
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(NordicPressScaleStyle())
                    .accessibilityLabel(isPortOpen ? "Close Charge Port" : "Open Charge Port")
                    .accessibilityHint("Double tap to toggle the charge port lid")
                }
                .padding(.leading, 16)
                .padding(.trailing, 12)
                .padding(.vertical, 12)
                .nordicCard()
            }
        }
        .animation(NordicAnimation.snappyEase, value: store.state.chargingState)
    }

    private func liveStatColumn(label: String, value: String, accent: Bool, accentColor: Color? = nil) -> some View {
        VStack(spacing: 3) {
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(palette.textTertiary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 15, weight: .semibold))
                .nordicTabular()
                .foregroundStyle(accent ? (accentColor ?? palette.accentPine) : palette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
    }

    private var verticalHairline: some View {
        Rectangle()
            .fill(palette.borderHairline)
            .frame(width: 1, height: 24)
    }

    // MARK: - 3. Scheduled Trip Card (Full-Width — Primary Daily Schedule, Above Charge Target)

    private var scheduledTripCard: some View {
        let plan = store.state.travelPlan
        let queue = store.futureTrips
        let nextTrip = store.nextUpcomingTrip
        let selectedCount = [draftTripBatteryPrecond, draftTripAC, draftTripWheelHeat].filter { $0 }.count
        let allSelected = selectedCount == 3
        let someSelected = selectedCount > 0 && selectedCount < 3
        let composerWeekdayLabel = TravelScheduleSlot.weekdayShortLabel(
            for: TravelScheduleSlot.isoWeekdayString(for: draftTripDate)
        )

        let masterIsOn: Bool = queue.isEmpty ? plan.isEnabled : (store.futureTripsMasterEnabled && nextTrip != nil)
        let headerTitle = queue.count > 1 ? "Scheduled Trips" : "Scheduled Trip"

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    withAnimation(NordicAnimation.nordicEase(duration: 0.25)) {
                        isEditingTravelPlan.toggle()
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "calendar")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(masterIsOn ? palette.accentPine : palette.textSecondary)
                            .frame(width: 24)

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(headerTitle)
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(palette.textPrimary)

                                if !queue.isEmpty {
                                    Text("\(queue.count)")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .nordicTabular()
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                        .foregroundStyle(masterIsOn ? palette.accentPine : palette.textSecondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(
                                            Capsule(style: .continuous)
                                                .fill(masterIsOn ? palette.accentPineSoft : palette.bgSurface)
                                        )
                                }

                                Image(systemName: isEditingTravelPlan ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(palette.textTertiary)
                            }

                            if let nextTrip {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 5) {
                                        Text("\(nextTrip.formattedDateLabel) · \(nextTrip.timeHHMM)")
                                            .font(.system(size: 12.5, weight: .regular))
                                            .nordicTabular()
                                            .foregroundStyle(masterIsOn ? palette.accentPine : palette.textTertiary)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.85)

                                        if queue.count > 1 {
                                            Text("+\(queue.count - 1)")
                                                .font(.system(size: 10.5, weight: .semibold))
                                                .nordicTabular()
                                                .lineLimit(1)
                                                .fixedSize(horizontal: true, vertical: false)
                                                .foregroundStyle(palette.textSecondary)
                                        }
                                    }

                                    if nextTrip.batteryPreconditioning || nextTrip.acPreconditioning || nextTrip.steeringWheelHeating {
                                        HStack(spacing: 4) {
                                            if nextTrip.batteryPreconditioning {
                                                scheduleMicroBadge(
                                                    text: "Battery",
                                                    foreground: palette.accentPine,
                                                    background: palette.accentPineSoft
                                                )
                                            }
                                            if nextTrip.acPreconditioning {
                                                scheduleMicroBadge(text: "AC", foreground: palette.chargingBlue, background: palette.chargingBlueSoft)
                                            }
                                            if nextTrip.steeringWheelHeating {
                                                scheduleMicroBadge(text: "Wheel", foreground: palette.heatAccent, background: palette.heatAccentSoft)
                                            }
                                        }
                                    }
                                }
                            } else if !queue.isEmpty {
                                Text("\(queue.count) scheduled · Paused")
                                    .font(.system(size: 12.5, weight: .regular))
                                    .nordicTabular()
                                    .foregroundStyle(palette.textTertiary)
                                    .lineLimit(1)
                            } else if plan.isEnabled {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(plan.dayLabel) · \(plan.departureTime)")
                                        .font(.system(size: 12.5, weight: .regular))
                                        .nordicTabular()
                                        .foregroundStyle(palette.accentPine)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.85)

                                    if plan.batteryPreconditioning || plan.acPreconditioning || plan.steeringWheelHeating {
                                        HStack(spacing: 4) {
                                            if plan.batteryPreconditioning {
                                                scheduleMicroBadge(
                                                    text: "Battery",
                                                    foreground: palette.accentPine,
                                                    background: palette.accentPineSoft
                                                )
                                            }
                                            if plan.acPreconditioning {
                                                scheduleMicroBadge(text: "AC", foreground: palette.chargingBlue, background: palette.chargingBlueSoft)
                                            }
                                            if plan.steeringWheelHeating {
                                                scheduleMicroBadge(text: "Wheel", foreground: palette.heatAccent, background: palette.heatAccentSoft)
                                            }
                                        }
                                    }
                                }
                            } else {
                                Text("Tap to schedule specific dates")
                                    .font(.system(size: 12.5, weight: .regular))
                                    .foregroundStyle(palette.textTertiary)
                                    .lineLimit(1)
                            }
                            if let confirmedAt = store.lastConfirmedCarTripSyncAt, !queue.isEmpty, store.futureTripsMasterEnabled {
                                Text("Confirmed on car · \(confirmedAt, style: .relative) ago")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .nordicTabular()
                                    .foregroundStyle(palette.textTertiary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(isEditingTravelPlan ? "Expanded" : "Collapsed")
                .accessibilityHint("Tap to show or hide scheduled trips")

                // Master Parent Switch — enables or disables queued departure conditioning in one tap
                Toggle("Scheduled trip conditioning", isOn: Binding(
                    get: {
                        queue.isEmpty ? store.state.travelPlan.isEnabled : store.futureTripsMasterEnabled
                    },
                    set: { enabled in
                        if !queue.isEmpty {
                            store.setFutureTripsMasterEnabled(enabled)
                        } else if enabled {
                            withAnimation(NordicAnimation.nordicEase(duration: 0.25)) {
                                draftTripMinDate = Date()
                                if draftTripDate <= draftTripMinDate {
                                    draftTripDate = Self.defaultNextTripDate()
                                }
                                isEditingTravelPlan = true
                            }
                        } else {
                            var updated = store.state.travelPlan
                            updated.isEnabled = false
                            updated.scheduleList = []
                            store.setTravelPlan(updated)
                        }
                    }
                ))
                .labelsHidden()
                .tint(palette.accentPine)
            }

            if isEditingTravelPlan {
                NordicHairline()

                // Section A: Queued Future Trips List
                if !queue.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(queue.enumerated()), id: \.element.id) { idx, trip in
                            queuedTripRow(trip: trip)

                            if idx < queue.count - 1 {
                                NordicHairline(inset: 10)
                            }
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                            .fill(palette.bgSurface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                            .strokeBorder(palette.borderHairline, lineWidth: 1)
                    )
                }

                // Section B: Add Specific Future Date Composer
                VStack(alignment: .leading, spacing: 10) {
                    NordicSectionHeader(title: "ADD FUTURE TRIP")

                    HStack(spacing: 8) {
                        Text("Departure")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(palette.textSecondary)
                        Spacer()
                        DatePicker(
                            "Departure date and time",
                            selection: $draftTripDate,
                            in: draftTripMinDate...,
                            displayedComponents: [.date, .hourAndMinute]
                        )
                        .labelsHidden()
                    }

                    Toggle(isOn: $draftTripRepeatWeekly) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Repeat every \(composerWeekdayLabel)")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(palette.textPrimary)
                            Text(draftTripRepeatWeekly ? "Keeps active every week" : "One-off date · Auto-removes after departure")
                                .font(.system(size: 11, weight: .regular))
                                .foregroundStyle(palette.textTertiary)
                        }
                    }
                    .tint(palette.accentPine)

                    // Parent + Indented Child Pre-Trip Options Checklist
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            let target = !allSelected
                            withAnimation(NordicAnimation.nordicEase(duration: 0.2)) {
                                draftTripBatteryPrecond = target
                                draftTripAC = target
                                draftTripWheelHeat = target
                            }
                        } label: {
                            HStack(spacing: 10) {
                                nordicCheckbox(isChecked: allSelected, isIndeterminate: someSelected)

                                VStack(alignment: .leading, spacing: 1) {
                                    Text("Pre-Trip Conditioning")
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(palette.textPrimary)
                                    Text("Enable or disable all preselected options together")
                                        .font(.system(size: 11, weight: .regular))
                                        .foregroundStyle(palette.textTertiary)
                                }

                                Spacer(minLength: 6)

                                Text("\(selectedCount)/3")
                                    .font(.system(size: 11, weight: .semibold))
                                    .nordicTabular()
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .foregroundStyle(selectedCount > 0 ? palette.accentPine : palette.textTertiary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(selectedCount > 0 ? palette.accentPineSoft : palette.bgElevated)
                                    )
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        HStack(alignment: .top, spacing: 12) {
                            Rectangle()
                                .fill(palette.borderSubtle)
                                .frame(width: 1.5)
                                .padding(.leading, 9)
                                .padding(.vertical, 6)

                            VStack(alignment: .leading, spacing: 8) {
                                tripOptionCheckboxRow(
                                    isSelected: $draftTripBatteryPrecond,
                                    badgeText: "Battery",
                                    badgeForeground: palette.accentPine,
                                    badgeBackground: palette.accentPineSoft,
                                    title: "Battery Preconditioning",
                                    subtitle: "Default · Optimal pack temp before departure"
                                )

                                tripOptionCheckboxRow(
                                    isSelected: $draftTripAC,
                                    badgeText: "AC",
                                    badgeForeground: palette.chargingBlue,
                                    badgeBackground: palette.chargingBlueSoft,
                                    title: "Cabin Preconditioning",
                                    subtitle: "Heat or cool cabin to target temperature"
                                )

                                tripOptionCheckboxRow(
                                    isSelected: $draftTripWheelHeat,
                                    badgeText: "Wheel",
                                    badgeForeground: palette.heatAccent,
                                    badgeBackground: palette.heatAccentSoft,
                                    title: "Steering Wheel Heating",
                                    subtitle: "Warm steering rim alongside departure plan"
                                )
                            }
                        }
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                            .fill(palette.bgSurface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                            .strokeBorder(palette.borderHairline, lineWidth: 1)
                    )

                    Button {
                        withAnimation(NordicAnimation.nordicEase(duration: 0.25)) {
                            store.addFutureTrip(
                                departureDate: draftTripDate,
                                batteryPreconditioning: draftTripBatteryPrecond,
                                acPreconditioning: draftTripAC,
                                steeringWheelHeating: draftTripWheelHeat,
                                repeatWeekly: draftTripRepeatWeekly
                            )
                            draftTripDate = Self.defaultNextTripDate()
                            draftTripRepeatWeekly = false
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 13.5, weight: .semibold))
                            Text("Add Scheduled Trip")
                                .font(.system(size: 14, weight: .semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(palette.accentPine)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                                .fill(palette.accentPineSoft)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                                .strokeBorder(palette.accentPineBorder, lineWidth: 1)
                        )
                    }
                    .buttonStyle(NordicPressScaleStyle())
                    .disabled(selectedCount == 0 || draftTripDate <= Date())
                    .opacity((selectedCount == 0 || draftTripDate <= Date()) ? 0.45 : 1.0)
                }

                // Section C: Concise Auto-Promotion Note
                Text("Trips within 7 days arm natively on your Zeekr 7X via weekday schedule slots. Later dates stay queued, auto-sync in the background, and past dates are removed automatically.")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .nordicCard()
    }

    private func queuedTripRow(trip: FutureTripSchedule) -> some View {
        let isArmed = store.isTripArmedOnCar(trip)
        let statusLabel: String
        let statusFg: Color
        let statusBg: Color
        if !trip.isEnabled || !store.futureTripsMasterEnabled {
            statusLabel = "Paused"
            statusFg = palette.textTertiary
            statusBg = palette.bgElevated
        } else if isArmed {
            statusLabel = "Armed on Car"
            statusFg = palette.accentPine
            statusBg = palette.accentPineSoft
        } else {
            statusLabel = "Queued"
            statusFg = palette.heatAccent
            statusBg = palette.heatAccentSoft
        }

        return HStack(spacing: 4) {
            Button {
                withAnimation(NordicAnimation.nordicEase(duration: 0.18)) {
                    store.toggleFutureTrip(id: trip.id)
                }
            } label: {
                nordicCheckbox(isChecked: trip.isEnabled, isIndeterminate: false)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Include trip \(trip.formattedDateLabel) \(trip.timeHHMM)")
            .accessibilityValue(trip.isEnabled ? "Included" : "Paused")

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("\(trip.formattedDateLabel) · \(trip.timeHHMM)")
                        .font(.system(size: 13, weight: .semibold))
                        .nordicTabular()
                        .foregroundStyle(trip.isEnabled ? palette.textPrimary : palette.textTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    scheduleMicroBadge(text: statusLabel, foreground: statusFg, background: statusBg)
                }

                HStack(spacing: 4) {
                    if trip.batteryPreconditioning {
                        scheduleMicroBadge(text: "Battery", foreground: palette.accentPine, background: palette.accentPineSoft)
                    }
                    if trip.acPreconditioning {
                        scheduleMicroBadge(text: "AC", foreground: palette.chargingBlue, background: palette.chargingBlueSoft)
                    }
                    if trip.steeringWheelHeating {
                        scheduleMicroBadge(text: "Wheel", foreground: palette.heatAccent, background: palette.heatAccentSoft)
                    }
                }
            }

            Spacer(minLength: 4)

            Button {
                tripPendingDeletion = trip
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(palette.textTertiary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete trip \(trip.formattedDateLabel) \(trip.timeHHMM)")
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
    }

    private func tripOptionCheckboxRow(
        isSelected: Binding<Bool>,
        badgeText: String,
        badgeForeground: Color,
        badgeBackground: Color,
        title: String,
        subtitle: String
    ) -> some View {
        Button {
            withAnimation(NordicAnimation.nordicEase(duration: 0.18)) {
                isSelected.wrappedValue.toggle()
            }
        } label: {
            HStack(spacing: 10) {
                nordicCheckbox(isChecked: isSelected.wrappedValue, isIndeterminate: false)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(palette.textPrimary)
                        scheduleMicroBadge(text: badgeText, foreground: badgeForeground, background: badgeBackground)
                    }
                    Text(subtitle)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(palette.textTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func nordicCheckbox(isChecked: Bool, isIndeterminate: Bool) -> some View {
        let isActive = isChecked || isIndeterminate
        return ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isActive ? palette.accentPine : palette.bgElevated)
                .frame(width: 20, height: 20)
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(isActive ? palette.accentPine : palette.borderSubtle, lineWidth: 1.5)
                )

            if isChecked {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(palette.textOnAccent)
            } else if isIndeterminate {
                Image(systemName: "minus")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(palette.textOnAccent)
            }
        }
    }

    private func scheduleMicroBadge(text: String, foreground: Color, background: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(foreground)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(background)
            )
    }

    // MARK: - 4. Charge Target Card (Real Dynamic km + Presets + Unified Linear 0–100% Rail)

    private var chargeTargetCard: some View {
        let soc = store.state.stateOfChargePercent
        let limit = displayedLimit
        let dynamicRangeKm = estimatedRealRangeKm(for: limit)
        let isDailyOptimal = limit <= 80

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("CHARGE TARGET")
                        .font(.system(size: 11, weight: .medium))
                        .tracking(0.88)
                        .foregroundStyle(palette.textTertiary)
                        .lineLimit(1)

                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text("\(limit)%")
                            .font(.system(size: 25, weight: .bold))
                            .nordicTabular()
                            .foregroundStyle(palette.textPrimary)
                            .contentTransition(.numericText(value: Double(limit)))

                        if let km = dynamicRangeKm {
                            Text("→")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(palette.textTertiary)

                            Text("\(km) km")
                                .font(.system(size: 16, weight: .semibold))
                                .nordicTabular()
                                .foregroundStyle(palette.accentPine)
                                .contentTransition(.numericText(value: Double(km)))
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .allowsTightening(true)
                }

                Spacer(minLength: 4)

                VStack(alignment: .trailing, spacing: 6) {
                    Text(
                        limit <= 80
                            ? "Daily Optimal Zone"
                            : (limit <= 90 ? "Extended Zone" : "Full Trip Zone")
                    )
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(limit <= 80 ? palette.accentPine : palette.heatAccent)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                    // 1-Tap Quick Limit Presets
                    HStack(spacing: 5) {
                        ForEach([80, 90, 100], id: \.self) { preset in
                            let isSelected = (limit == preset)
                            Button {
                                draftLimitPercent = preset
                                isDraggingLimit = false
                                store.setChargeLimit(preset)
                            } label: {
                                Text("\(preset)%")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .nordicTabular()
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .foregroundStyle(isSelected ? palette.accentPine : palette.textSecondary)
                                    .frame(minWidth: 46, minHeight: 44)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(isSelected ? palette.accentPineSoft : palette.bgSurface)
                                    )
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .strokeBorder(
                                                isSelected ? palette.accentPineBorder : palette.borderHairline,
                                                lineWidth: 1
                                            )
                                    )
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(NordicPressScaleStyle())
                            .accessibilityLabel("\(preset) percent charge limit")
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                    .layoutPriority(1)
                }
            }

            // Unified Linear 0–100% Battery Bar + Daily/Extended Zone Indicator + Draggable Limit Handle
            UnifiedBatteryLimitBar(
                socPercent: soc,
                limitPercent: $draftLimitPercent,
                isDragging: $isDraggingLimit,
                isCharging: store.state.isCharging,
                chargingPulse: chargingPulse,
                selectableRange: 50...100,
                step: 5,
                amberZoneColor: palette.heatAccent
            ) { committedLimit in
                if committedLimit != store.state.chargeLimitPercent {
                    store.setChargeLimit(committedLimit)
                }
            }

            // Proportionally Aligned 0–100% Scale Labels
            GeometryReader { geo in
                let w = geo.size.width
                let thumbInset: CGFloat = 13
                let usableWidth = max(1, w - thumbInset * 2)
                ZStack(alignment: .leading) {
                    Text("0%")
                        .lineLimit(1)
                        .fixedSize()
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Text("50%")
                        .lineLimit(1)
                        .fixedSize()
                        .position(x: thumbInset + usableWidth * 0.50, y: 7)

                    Text("80%")
                        .fontWeight(.semibold)
                        .foregroundStyle(palette.accentPine)
                        .lineLimit(1)
                        .fixedSize()
                        .position(x: thumbInset + usableWidth * 0.80, y: 7)

                    Text("100%")
                        .lineLimit(1)
                        .fixedSize()
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .frame(height: 14)
            }
            .frame(height: 14)
            .font(.system(size: 10.5, weight: .medium))
            .nordicTabular()
            .foregroundStyle(palette.textTertiary)

            // Dynamic NMC Longevity / Highway Tip
            HStack(spacing: 6) {
                Image(systemName: isDailyOptimal ? "leaf.fill" : "road.lanes")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(isDailyOptimal ? palette.accentPine : palette.heatAccent)

                Text(
                    isDailyOptimal
                        ? "Keep daily limit at or below 80% for optimal NMC longevity."
                        : "Extended range active — ideal for long highway trips."
                )
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .nordicCard()
    }

    // MARK: - 5. Scheduled Charging Card (Full-Width — Below Charge Target)

    private var scheduledChargingCard: some View {
        let plan = store.state.chargingPlan

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    withAnimation(NordicAnimation.nordicEase(duration: 0.25)) {
                        isEditingChargingPlan.toggle()
                        if !isEditingChargingPlan {
                            draftChargeStart = Self.dateFromHHMM(store.state.chargingPlan.startTime)
                            draftChargeEnd = Self.dateFromHHMM(store.state.chargingPlan.endTime)
                            showChargingWindowError = false
                        }
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "clock")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(plan.isEnabled ? palette.accentPine : palette.textSecondary)
                            .frame(width: 24)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text("Scheduled Charging")
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(palette.textPrimary)
                                Image(systemName: isEditingChargingPlan ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(palette.textTertiary)
                            }
                            Text(plan.isEnabled ? plan.windowSummary : "Paused · \(plan.windowSummary)")
                                .font(.system(size: 12.5, weight: .regular))
                                .nordicTabular()
                                .foregroundStyle(plan.isEnabled ? palette.accentPine : palette.textTertiary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Toggle("Scheduled charging", isOn: Binding(
                    get: { store.state.chargingPlan.isEnabled },
                    set: { enabled in
                        var updated = store.state.chargingPlan
                        updated.isEnabled = enabled
                        store.setChargingPlan(updated)
                    }
                ))
                .labelsHidden()
                .tint(palette.accentPine)
            }

            if isEditingChargingPlan {
                NordicHairline()

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("START")
                            .font(.system(size: 11, weight: .medium))
                            .tracking(0.88)
                            .foregroundStyle(palette.textTertiary)
                        DatePicker("Charging window start time", selection: $draftChargeStart, displayedComponents: .hourAndMinute)
                            .labelsHidden()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("END")
                            .font(.system(size: 11, weight: .medium))
                            .tracking(0.88)
                            .foregroundStyle(palette.textTertiary)
                        DatePicker("Charging window end time", selection: $draftChargeEnd, displayedComponents: .hourAndMinute)
                            .labelsHidden()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 2)

                if showChargingWindowError {
                    Text("Start and end times must be different.")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(palette.sentryRed)
                }

                Button {
                    let startHHMM = Self.hhmmString(from: draftChargeStart)
                    let endHHMM = Self.hhmmString(from: draftChargeEnd)
                    guard startHHMM != endHHMM else {
                        showChargingWindowError = true
                        return
                    }
                    showChargingWindowError = false
                    var updated = store.state.chargingPlan
                    updated.isEnabled = true
                    updated.startTime = startHHMM
                    updated.endTime = endHHMM
                    store.setChargingPlan(updated)
                    withAnimation(NordicAnimation.nordicEase(duration: 0.25)) {
                        isEditingChargingPlan = false
                    }
                } label: {
                    Text("Save Charging Window")
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                        .foregroundStyle(palette.accentPine)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                                .fill(palette.accentPineSoft)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                                .strokeBorder(palette.accentPineBorder, lineWidth: 1)
                        )
                }
                .buttonStyle(NordicPressScaleStyle())
            }
        }
        .padding(16)
        .nordicCard()
    }

    // MARK: - 6. Battery Architecture Spec Caption

    private var batterySpecCaption: some View {
        let specs = store.state.specs
        return Text(String(format: "%.0f kWh %@ (%.0f kWh usable) · 800V DC · %.0f kW 3-Phase AC", specs.grossBatteryKWh, specs.batteryChemistry, specs.usableBatteryKWh, specs.maxACPowerKW))
            .font(.system(size: 11, weight: .regular))
            .nordicTabular()
            .foregroundStyle(palette.textTertiary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.top, 2)
    }

    // MARK: - Time Parsing Helpers

    private static func defaultNextTripDate() -> Date {
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: Date()) ?? Date()
        var comps = calendar.dateComponents([.year, .month, .day], from: tomorrow)
        comps.hour = 8
        comps.minute = 0
        comps.second = 0
        return calendar.date(from: comps) ?? tomorrow
    }

    private static func dateFromHHMM(_ hhmm: String) -> Date {
        let parts = hhmm.split(separator: ":").compactMap { Int($0) }
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        comps.hour = parts.count == 2 ? parts[0] : 8
        comps.minute = parts.count == 2 ? parts[1] : 0
        return Calendar.current.date(from: comps) ?? Date()
    }

    private static func hhmmString(from date: Date) -> String {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", comps.hour ?? 8, comps.minute ?? 0)
    }
}

// MARK: - Unified Linear 0–100% Battery & Interactive Limit Bar

/// Displays the live battery State of Charge fill, Daily (50–80%) vs Extended (80–100%)
/// zone indicators, and the draggable Charge Limit handle on one true linear 0–100% scale.
/// Snaps cleanly to 5% steps with haptic ticks while dragging, and commits the cloud command
/// once when the user lifts their finger.
private struct UnifiedBatteryLimitBar: View {
    @Environment(\.nordicPalette) private var palette

    let socPercent: Int
    @Binding var limitPercent: Int
    @Binding var isDragging: Bool
    let isCharging: Bool
    let chargingPulse: Bool
    let selectableRange: ClosedRange<Int>
    let step: Int
    let amberZoneColor: Color
    let onCommit: (Int) -> Void

    private let barHeight: CGFloat = 28
    private let thumbWidth: CGFloat = 26

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let thumbInset = thumbWidth / 2
            let usableWidth = max(1, width - thumbWidth)
            let socRatio = CGFloat(min(max(Double(socPercent) / 100.0, 0), 1))
            let limitRatio = CGFloat(min(max(Double(limitPercent) / 100.0, 0), 1))
            let socWidth = thumbInset + usableWidth * socRatio
            let targetWidth = thumbInset + usableWidth * limitRatio
            let limitX = thumbInset + usableWidth * limitRatio
            let activeThumbAccent = limitPercent <= 80 ? palette.accentPine : amberZoneColor

            ZStack(alignment: .leading) {
                // 1. Track Background (0–100% battery pack body) with Daily/Extended bottom zone accents
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(palette.bgSurface)
                    .frame(height: barHeight)
                    .overlay(alignment: .bottomLeading) {
                        HStack(spacing: 0) {
                            Color.clear
                                .frame(width: thumbInset + usableWidth * 0.50, height: 2.5)
                            palette.accentPine.opacity(0.45)
                                .frame(width: usableWidth * 0.30, height: 2.5)
                            amberZoneColor.opacity(0.50)
                                .frame(width: usableWidth * 0.20 + thumbInset, height: 2.5)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(palette.borderHairline, lineWidth: 1)
                    )

                // 2. Subtle Target Region Tint (from current SoC up to Limit when Limit > SoC)
                if limitPercent > socPercent {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(palette.accentPine.opacity(palette.mode == .night ? 0.16 : 0.12))
                        .frame(width: targetWidth, height: barHeight)
                }

                // 3. Live Battery Fill (0 -> current SoC)
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [palette.chargeGradientStart, palette.chargeGradientEnd],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: socWidth, height: barHeight)
                    .overlay(
                        LinearGradient(
                            colors: [
                                .clear,
                                Color.white.opacity(isCharging && chargingPulse ? 0.25 : 0.0),
                                .clear
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .animation(NordicAnimation.nordicEase(duration: 0.35), value: socPercent)

                // 4. Vertical Limit Line & Tactile Concentric Grab Handle
                Rectangle()
                    .fill(palette.mode == .night ? Color.white : palette.textPrimary)
                    .frame(width: 2.5, height: barHeight + 6)
                    .clipShape(Capsule())
                    .position(
                        x: limitX,
                        y: geo.size.height / 2
                    )

                Circle()
                    .fill(palette.bgElevated)
                    .frame(width: thumbWidth, height: thumbWidth)
                    .overlay(
                        Circle()
                            .strokeBorder(activeThumbAccent, lineWidth: isDragging ? 3 : 2.4)
                    )
                    .overlay(
                        Circle()
                            .fill(activeThumbAccent)
                            .frame(width: 7, height: 7)
                    )
                    .shadow(color: Color.black.opacity(palette.mode == .night ? 0.45 : 0.18), radius: 5, y: 2)
                    .scaleEffect(isDragging ? 1.12 : 1.0)
                    .position(x: limitX, y: geo.size.height / 2)
                    .animation(NordicAnimation.interactiveSpring, value: isDragging)
            }
            .contentShape(Rectangle())
            .nordicScrubGesture(
                onChanged: { locationX, currentWidth in
                    isDragging = true
                    let activeUsable = max(1, currentWidth - thumbWidth)
                    let progress = min(max(Double((locationX - thumbInset) / activeUsable), 0.0), 1.0)
                    let rawPercent = progress * 100.0
                    let snapped = Int((rawPercent / Double(step)).rounded()) * step
                    let clamped = min(selectableRange.upperBound, max(selectableRange.lowerBound, snapped))
                    if clamped != limitPercent {
                        limitPercent = clamped
                    }
                },
                onCommit: {
                    isDragging = false
                    onCommit(limitPercent)
                }
            )
        }
        .frame(height: 44)
        .sensoryFeedback(.selection, trigger: limitPercent)
        .accessibilityElement()
        .accessibilityLabel("Charge target limit")
        .accessibilityValue("\(limitPercent) percent, battery at \(socPercent) percent")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                let next = min(selectableRange.upperBound, limitPercent + step)
                limitPercent = next
                onCommit(next)
            case .decrement:
                let next = max(selectableRange.lowerBound, limitPercent - step)
                limitPercent = next
                onCommit(next)
            @unknown default:
                break
            }
        }
    }
}
