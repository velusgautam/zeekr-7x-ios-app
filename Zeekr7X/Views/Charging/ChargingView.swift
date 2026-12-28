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

    @State private var isVisible = false
    @State private var showStopChargingConfirmation = false
    @State private var tripPendingDeletion: FutureTripSchedule?
    @State private var showChargingWindowError = false
    @State private var draftLimitPercent: Int = 80
    @State private var isDraggingLimit = false

    @State private var isEditingChargingPlan = false
    @State private var isEditingTravelPlan = false
    @State private var showAllTrips = false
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

    private func estimatedRealRangeKm(for targetPercent: Int) -> Int? {
        ChargingPresentation.estimatedRealRangeKm(
            for: targetPercent,
            currentSoc: store.state.stateOfChargePercent,
            currentRangeKm: store.state.estimatedRangeKm
        )
    }

    public var body: some View {
        VStack(spacing: 0) {
            NordicNavHeader(title: "Charging") {
                headerStatusBadge
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: NordicSpacing.md) {
                    heroSection

                    topStatusActionCard

                    scheduledTripCard

                    chargeTargetCard

                    scheduledChargingCard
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
            syncScheduleDraftsFromStore()
            draftTripMinDate = Date()
            if draftTripDate <= draftTripMinDate {
                draftTripDate = Self.defaultNextTripDate()
            }
        }
        .onDisappear {
            isVisible = false
        }
        .onChange(of: store.state.chargeLimitPercent) { _, newLimit in
            if !isDraggingLimit {
                draftLimitPercent = newLimit
            }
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

    @ViewBuilder
    private var headerStatusBadge: some View {
        let badge = VehicleStateMachine.chargingHeaderBadge(for: store.state)
        if badge.isHighlighted {
            let toneColors = palette.toneColors(for: badge.tone)
            let tint: Color = badge.tone == .neutral ? palette.textPrimary : toneColors.fg

            NordicStatusPill(
                text: badge.title,
                tint: tint,
                isHighlighted: true,
                softBackground: tint.opacity(palette.mode == .night ? 0.16 : 0.11),
                borderTint: tint.opacity(0.32)
            )
        }
    }

    // MARK: - 1. Studio Hero

    private var heroSection: some View {
        let soc = store.state.stateOfChargePercent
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

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(store.state.estimatedRangeKm) km")
                        .font(.system(size: 17, weight: .semibold))
                        .nordicTabular()
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                    Text("Range")
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(palette.textTertiary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 2)

            // Unobstructed Full-Bleed Studio Vehicle (unified .fit 16:9 height across Light & Dark)
            ZStack {
                if !snapshot.isFullDarkStudio {
                    VehicleGroundShadowView(angle: snapshot.angle, isDarkMode: isNight)
                }

                Group {
                    if snapshot.isFullDarkStudio {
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
                        NordicAssetImage(resolvedAsset, contentMode: .fit)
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
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Charging")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)

                        Text("Target \(limit)%")
                            .font(.system(size: 12.5, weight: .regular))
                            .nordicTabular()
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                    }

                    NordicHairline()

                    HStack(spacing: 0) {
                        liveStatColumn(label: "Power", value: store.state.liveChargePowerLabel, accent: true, accentColor: palette.chargingBlue)
                        verticalHairline
                        liveStatColumn(label: "Voltage", value: store.state.liveChargeVoltageLabel, accent: false)
                        verticalHairline
                        liveStatColumn(label: "Remaining", value: store.state.estimatedTimeToLimitLabel, accent: false)
                    }

                    Button {
                        showStopChargingConfirmation = true
                    } label: {
                        Text("Stop Charging")
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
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
                let reached = soc >= limit
                let isBusy = store.isCommandInFlight(.charging)
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(reached ? "Target reached" : "Charging paused")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)

                        Text(reached ? "\(soc)% of \(limit)% limit" : "Cable connected")
                            .font(.system(size: 12, weight: .regular))
                            .nordicTabular()
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                    }

                    Spacer(minLength: 6)

                    if !reached {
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
                                }
                                Text(isBusy ? "Starting…" : "Start Charging")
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
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .nordicCard()

            case .unplugged:
                let isPortOpen = store.state.isChargePortOpen
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Unplugged")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)

                        Text(isPortOpen ? "Charge port open" : "Charge port closed")
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    Button {
                        withAnimation(NordicAnimation.nordicEase(duration: 0.26)) {
                            store.toggleChargePort()
                        }
                    } label: {
                        Text(isPortOpen ? "Close Port" : "Open Port")
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .foregroundStyle(isPortOpen ? palette.accentPine : palette.textPrimary)
                            .padding(.horizontal, 14)
                            .frame(minWidth: 104, minHeight: 38)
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
                .font(.system(size: 11, weight: .medium))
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

    // MARK: - 3. Scheduled Trip Card

    private var scheduledTripCard: some View {
        let plan = store.state.travelPlan
        let queue = store.futureTrips
        let nextTrip = store.nextUpcomingTrip
        let selectedCount = [draftTripBatteryPrecond, draftTripAC, draftTripWheelHeat].filter { $0 }.count
        let composerWeekdayLabel = TravelScheduleSlot.weekdayShortLabel(
            for: TravelScheduleSlot.isoWeekdayString(for: draftTripDate)
        )

        let masterIsOn: Bool = queue.isEmpty ? plan.isEnabled : (store.futureTripsMasterEnabled && nextTrip != nil)
        let headerTitle = queue.count > 1 ? "Scheduled Trips" : "Scheduled Trip"

        return VStack(alignment: .leading, spacing: 12) {
            scheduledTripHeader(
                plan: plan,
                queue: queue,
                nextTrip: nextTrip,
                masterIsOn: masterIsOn,
                headerTitle: headerTitle
            )

            if isEditingTravelPlan {
                NordicHairline()

                if !queue.isEmpty {
                    scheduledTripQueueSection(queue: queue)
                }

                scheduledTripComposerSection(
                    selectedCount: selectedCount,
                    composerWeekdayLabel: composerWeekdayLabel
                )
            }
        }
        .padding(16)
        .nordicCard()
    }

    private func scheduledTripHeader(
        plan: TravelSchedulePlan,
        queue: [FutureTripSchedule],
        nextTrip: FutureTripSchedule?,
        masterIsOn: Bool,
        headerTitle: String
    ) -> some View {
        let summaryText: String = {
            if let nextTrip {
                let base = "\(nextTrip.formattedDateLabel), \(nextTrip.timeHHMM)"
                if queue.count > 1 {
                    return "\(base) and \(queue.count - 1) more"
                }
                return base
            }
            if !queue.isEmpty {
                return "Paused"
            }
            if plan.isEnabled {
                return "\(plan.dayLabel), \(plan.departureTime)"
            }
            return "Off"
        }()

        return HStack(spacing: 12) {
            Button {
                withAnimation(NordicAnimation.nordicEase(duration: 0.25)) {
                    isEditingTravelPlan.toggle()
                    if isEditingTravelPlan {
                        draftTripMinDate = Date()
                        if draftTripDate <= draftTripMinDate {
                            draftTripDate = Self.defaultNextTripDate()
                        }
                    }
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(headerTitle)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)

                        Image(systemName: isEditingTravelPlan ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.textTertiary)
                    }

                    Text(summaryText)
                        .font(.system(size: 12.5, weight: .regular))
                        .nordicTabular()
                        .foregroundStyle(masterIsOn ? palette.accentPine : palette.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isEditingTravelPlan ? "Expanded" : "Collapsed")
            .accessibilityHint("Tap to show or hide scheduled trips")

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
                        store.setTravelPlan(updated, syncedSignature: "OFF")
                    }
                }
            ))
            .labelsHidden()
            .tint(palette.accentPine)
        }
    }

    private func scheduledTripQueueSection(queue: [FutureTripSchedule]) -> some View {
        let visibleTrips = showAllTrips ? queue : Array(queue.prefix(3))

        return VStack(spacing: 0) {
            ForEach(Array(visibleTrips.enumerated()), id: \.element.id) { idx, trip in
                queuedTripRow(trip: trip)

                if idx < visibleTrips.count - 1 {
                    NordicHairline()
                }
            }

            if queue.count > 3 {
                NordicHairline()

                Button {
                    withAnimation(NordicAnimation.nordicEase(duration: 0.2)) {
                        showAllTrips.toggle()
                    }
                } label: {
                    Text(showAllTrips ? "Show less" : "Show more (\(queue.count - 3))")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.accentPine)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func scheduledTripComposerSection(
        selectedCount: Int,
        composerWeekdayLabel: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            NordicHairline()

            NordicSectionHeader(title: "Add Trip")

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

            Toggle("Repeat every \(composerWeekdayLabel)", isOn: $draftTripRepeatWeekly)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.textPrimary)
                .tint(palette.accentPine)

            VStack(alignment: .leading, spacing: 6) {
                tripOptionCheckboxRow(
                    isSelected: $draftTripBatteryPrecond,
                    title: "Battery preconditioning"
                )
                tripOptionCheckboxRow(
                    isSelected: $draftTripAC,
                    title: "Cabin climate"
                )
                tripOptionCheckboxRow(
                    isSelected: $draftTripWheelHeat,
                    title: "Steering wheel heat"
                )
            }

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
                Text("Add Trip")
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
            .disabled(selectedCount == 0 || draftTripDate <= Date())
            .opacity((selectedCount == 0 || draftTripDate <= Date()) ? 0.45 : 1.0)
        }
    }

    private func queuedTripRow(trip: FutureTripSchedule) -> some View {
        let isArmed = store.isTripArmedOnCar(trip)
        let statusLabel: String
        let statusColor: Color
        if !trip.isEnabled || !store.futureTripsMasterEnabled {
            statusLabel = "Paused"
            statusColor = palette.textTertiary
        } else if isArmed {
            statusLabel = "On car"
            statusColor = palette.accentPine
        } else {
            statusLabel = "Queued"
            statusColor = palette.heatAccent
        }

        let optionsText: String = {
            var parts: [String] = []
            if trip.batteryPreconditioning { parts.append("Battery") }
            if trip.acPreconditioning { parts.append("Cabin") }
            if trip.steeringWheelHeating { parts.append("Wheel") }
            return parts.joined(separator: ", ")
        }()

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

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("\(trip.formattedDateLabel), \(trip.timeHHMM)")
                        .font(.system(size: 13.5, weight: .medium))
                        .nordicTabular()
                        .foregroundStyle(trip.isEnabled ? palette.textPrimary : palette.textTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    Text(statusLabel)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(statusColor)
                        .lineLimit(1)
                }

                if !optionsText.isEmpty {
                    Text(optionsText)
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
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
        .padding(.vertical, 4)
    }

    private func tripOptionCheckboxRow(
        isSelected: Binding<Bool>,
        title: String
    ) -> some View {
        Button {
            withAnimation(NordicAnimation.nordicEase(duration: 0.18)) {
                isSelected.wrappedValue.toggle()
            }
        } label: {
            HStack(spacing: 10) {
                nordicCheckbox(isChecked: isSelected.wrappedValue, isIndeterminate: false)

                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.textPrimary)

                Spacer(minLength: 0)
            }
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isSelected.wrappedValue ? "Selected" : "Not selected")
        .accessibilityAddTraits(isSelected.wrappedValue ? .isSelected : [])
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

    // MARK: - 4. Charge Limit Card

    private var chargeTargetCard: some View {
        let soc = store.state.stateOfChargePercent
        let limit = displayedLimit
        let dynamicRangeKm = estimatedRealRangeKm(for: limit)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Charge Limit")
                        .font(NordicFont.scaled(.footnote, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)

                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(limit)%")
                            .font(.system(size: 25, weight: .semibold))
                            .nordicTabular()
                            .foregroundStyle(palette.textPrimary)
                            .contentTransition(.numericText(value: Double(limit)))

                        if let km = dynamicRangeKm {
                            Text("\(km) km")
                                .font(.system(size: 15, weight: .medium))
                                .nordicTabular()
                                .foregroundStyle(palette.textSecondary)
                                .contentTransition(.numericText(value: Double(km)))
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                }

                Spacer(minLength: 4)

                HStack(spacing: 6) {
                    ForEach([80, 90, 100], id: \.self) { preset in
                        let isSelected = (limit == preset)
                        Button {
                            draftLimitPercent = preset
                            isDraggingLimit = false
                            store.setChargeLimit(preset)
                        } label: {
                            Text("\(preset)%")
                                .font(.system(size: 12, weight: .medium))
                                .nordicTabular()
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundStyle(isSelected ? palette.accentPine : palette.textSecondary)
                                .frame(minWidth: 46, minHeight: 36)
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

            UnifiedBatteryLimitBar(
                socPercent: soc,
                limitPercent: $draftLimitPercent,
                isDragging: $isDraggingLimit,
                isCharging: store.state.isCharging,
                selectableRange: 50...100,
                step: 5
            ) { committedLimit in
                if committedLimit != store.state.chargeLimitPercent {
                    store.setChargeLimit(committedLimit)
                }
            }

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
                        .foregroundStyle(palette.textSecondary)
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
        }
        .padding(16)
        .nordicCard()
    }

    // MARK: - 5. Scheduled Charging Card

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
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text("Scheduled Charging")
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(palette.textPrimary)
                            Image(systemName: isEditingChargingPlan ? "chevron.up" : "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(palette.textTertiary)
                        }
                        Text(plan.isEnabled ? plan.windowSummary : "Off")
                            .font(.system(size: 12.5, weight: .regular))
                            .nordicTabular()
                            .foregroundStyle(plan.isEnabled ? palette.accentPine : palette.textSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(isEditingChargingPlan ? "Expanded" : "Collapsed")
                .accessibilityHint("Tap to show or hide scheduled charging window")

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
                        Text("Start")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(palette.textSecondary)
                        DatePicker("Charging window start time", selection: $draftChargeStart, displayedComponents: .hourAndMinute)
                            .labelsHidden()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("End")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(palette.textSecondary)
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
                    guard ChargingPresentation.isValidWindow(start: draftChargeStart, end: draftChargeEnd) else {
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
                    Text("Save Schedule")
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

    // MARK: - Time Parsing Helpers

    private static func defaultNextTripDate() -> Date {
        ChargingPresentation.defaultNextTripDate()
    }

    private static func dateFromHHMM(_ hhmm: String) -> Date {
        ChargingPresentation.parseHHMM(hhmm)
    }

    private static func hhmmString(from date: Date) -> String {
        ChargingPresentation.formatHHMM(date)
    }
}

// MARK: - Unified Linear 0–100% Battery & Interactive Limit Bar

private struct UnifiedBatteryLimitBar: View {
    @Environment(\.nordicPalette) private var palette

    let socPercent: Int
    @Binding var limitPercent: Int
    @Binding var isDragging: Bool
    let isCharging: Bool
    let selectableRange: ClosedRange<Int>
    let step: Int
    let onCommit: (Int) -> Void

    private let barHeight: CGFloat = 24
    private let thumbWidth: CGFloat = 24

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
            let fillTint = isCharging ? palette.chargingBlue : palette.accentPine

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(palette.bgSurface)
                    .frame(height: barHeight)

                if limitPercent > socPercent {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(fillTint.opacity(0.18))
                        .frame(width: targetWidth, height: barHeight)
                }

                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(fillTint)
                    .frame(width: socWidth, height: barHeight)
                    .animation(NordicAnimation.nordicEase(duration: 0.35), value: socPercent)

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
                            .strokeBorder(fillTint, lineWidth: isDragging ? 3 : 2.4)
                    )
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
