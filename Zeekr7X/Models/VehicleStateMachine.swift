import Foundation

// MARK: - Finite Vehicle Visual States

/// Canonical finite exterior visual states rendered in the 2D studio stage.
public enum VehicleVisualState: String, CaseIterable, Equatable, Hashable, Sendable {
    case idle
    case frunkOpen
    case tailgateOpen
    case charging
    case connected
    case portOpen
    case sentryArmed
    case windowsVented
    case sunshadeClosed

    public var assetSuffix: String? {
        switch self {
        case .idle: nil
        case .frunkOpen: "frunk-open"
        case .tailgateOpen: "tailgate-open"
        case .charging: "charging"
        case .connected: "connected"
        case .portOpen: "port-open"
        case .sentryArmed: "sentry"
        case .windowsVented: "windows-vented"
        case .sunshadeClosed: "sunshade-closed"
        }
    }

    /// Returns whether this visual state is active for the given telemetry snapshot.
    public func isActive(in state: VehicleState) -> Bool {
        switch self {
        case .idle:
            return true
        case .frunkOpen:
            return state.isFrunkOpen
        case .tailgateOpen:
            return state.isTailgateOpen
        case .charging:
            return state.isCharging
        case .connected:
            return !state.isCharging && state.isPluggedIn
        case .portOpen:
            return !state.isCharging && !state.isPluggedIn && state.isChargePortOpen
        case .sentryArmed:
            return state.isSentryArmed
        case .windowsVented:
            return state.isWindowsVented
        case .sunshadeClosed:
            return state.isPanoramicSunshadeClosed
        }
    }

    /// Deterministic display priority order per camera angle.
    public static func priorityOrder(for angle: VehicleCameraAngle) -> [VehicleVisualState] {
        switch angle {
        case .front34, .side:
            return [
                .frunkOpen,
                .tailgateOpen,
                .charging,
                .connected,
                .portOpen,
                .sentryArmed,
                .windowsVented,
                .idle
            ]
        case .rear34:
            return [
                .tailgateOpen,
                .frunkOpen,
                .charging,
                .connected,
                .portOpen,
                .sentryArmed,
                .windowsVented,
                .sunshadeClosed,
                .idle
            ]
        }
    }

    /// Base asset catalog name (without `-dark` / `-light` suffix) for an angle and visual state.
    public static func assetBaseName(for angle: VehicleCameraAngle, visualState: VehicleVisualState) -> String {
        guard let suffix = visualState.assetSuffix else {
            return angle.assetName
        }
        return "\(angle.assetName)-\(suffix)"
    }
}

// MARK: - Typed Overlay State

public enum VehiclePortAuraMode: Equatable, Sendable {
    case none
    case charging
    case connectedIdle
    case portOpen
}

public struct VehicleOverlaySet: Equatable, Sendable {
    public let showsCableFlow: Bool
    public let portAuraMode: VehiclePortAuraMode
    public let showsSentryAccents: Bool
    public let showsSentryFloorRingFallback: Bool
    public let showsClimateMist: Bool
    public let isClimateHeatingMist: Bool

    public init(
        showsCableFlow: Bool,
        portAuraMode: VehiclePortAuraMode,
        showsSentryAccents: Bool,
        showsSentryFloorRingFallback: Bool,
        showsClimateMist: Bool,
        isClimateHeatingMist: Bool
    ) {
        self.showsCableFlow = showsCableFlow
        self.portAuraMode = portAuraMode
        self.showsSentryAccents = showsSentryAccents
        self.showsSentryFloorRingFallback = showsSentryFloorRingFallback
        self.showsClimateMist = showsClimateMist
        self.isClimateHeatingMist = isClimateHeatingMist
    }
}

public struct VehicleStageSnapshot: Equatable, Sendable {
    public let angle: VehicleCameraAngle
    public let requestedState: VehicleVisualState
    public let displayedState: VehicleVisualState
    public let assetName: String
    public let isFullDarkStudio: Bool
    public let overlays: VehicleOverlaySet

    public init(
        angle: VehicleCameraAngle,
        requestedState: VehicleVisualState,
        displayedState: VehicleVisualState,
        assetName: String,
        isFullDarkStudio: Bool,
        overlays: VehicleOverlaySet
    ) {
        self.angle = angle
        self.requestedState = requestedState
        self.displayedState = displayedState
        self.assetName = assetName
        self.isFullDarkStudio = isFullDarkStudio
        self.overlays = overlays
    }
}

// MARK: - Unified Status Badges

public struct VehicleStatusBadge: Equatable, Sendable {
    public enum SemanticTone: Equatable, Sendable {
        case chargingBlue
        case pine
        case heatAmber
        case neutral
    }

    public let title: String
    public let tone: SemanticTone
    public let isHighlighted: Bool

    public init(title: String, tone: SemanticTone, isHighlighted: Bool) {
        self.title = title
        self.tone = tone
        self.isHighlighted = isHighlighted
    }
}

// MARK: - Actions, Events & Transition Results

public enum VehicleAction: Equatable, Sendable {
    case setLocked(Bool)
    case setSentry(armed: Bool)
    case setFrunk(open: Bool)
    case setTailgate(open: Bool)
    case setWindowsVented(Bool)
    case setPanoramicSunshade(closed: Bool)
    case setChargePort(open: Bool)
    case setCharging(active: Bool)
    case setClimate(active: Bool, targetTempC: Double)
    case setDefrost(Bool)
}

public enum VehicleTransitionEvent: Equatable, Sendable {
    case userAction(VehicleAction)
    case telemetryReceived(VehicleState)
    case userSelectedCamera(VehicleCameraAngle)
}

public struct VehicleTransitionResult: Equatable, Sendable {
    public let nextState: VehicleState
    public let nextCameraAngle: VehicleCameraAngle
    public let accepted: Bool
    public let rejectionMessage: String?
    public let optimisticToast: String?
    public let triggersDRLFlash: Bool

    public init(
        nextState: VehicleState,
        nextCameraAngle: VehicleCameraAngle,
        accepted: Bool,
        rejectionMessage: String? = nil,
        optimisticToast: String? = nil,
        triggersDRLFlash: Bool = false
    ) {
        self.nextState = nextState
        self.nextCameraAngle = nextCameraAngle
        self.accepted = accepted
        self.rejectionMessage = rejectionMessage
        self.optimisticToast = optimisticToast
        self.triggersDRLFlash = triggersDRLFlash
    }
}

// MARK: - Pure Vehicle State Machine

/// Single authoritative source of truth for vehicle visual state resolution,
/// typed overlay activation, business-rule guards, status badges, seasonal
/// atmosphere, and deterministic state/camera transitions.
public enum VehicleStateMachine {

    // MARK: Business-Rule Guards

    public static func canArmSentry(in state: VehicleState) -> Bool {
        state.isSentryArmed || state.isLocked
    }

    public static func canToggleChargePort(in state: VehicleState) -> Bool {
        !state.chargingState.isCableConnected
    }

    public static func canRestartCharging(in state: VehicleState) -> Bool {
        state.chargingState.isCableConnected
            && !state.isCharging
            && state.stateOfChargePercent < state.chargeLimitPercent
    }

    // MARK: Visual Stage Resolution

    /// Resolves the highest-priority studio render and strictly typed overlay set
    /// for a camera angle and theme, gracefully falling back if an asset is not bundled.
    public static func stageSnapshot(
        for state: VehicleState,
        angle: VehicleCameraAngle,
        isDarkMode: Bool,
        assetExists: (String) -> Bool
    ) -> VehicleStageSnapshot {
        resolveSnapshot(
            for: state,
            angle: angle,
            priorityOrder: VehicleVisualState.priorityOrder(for: angle),
            isDarkMode: isDarkMode,
            assetExists: assetExists
        )
    }

    /// Dedicated Charging-screen projection locked to `.rear34` and charging-domain states
    /// so opening the frunk or venting windows never jumps the Charging hero image.
    public static func chargingStageSnapshot(
        for state: VehicleState,
        isDarkMode: Bool,
        assetExists: (String) -> Bool
    ) -> VehicleStageSnapshot {
        resolveSnapshot(
            for: state,
            angle: .rear34,
            priorityOrder: [.charging, .connected, .portOpen, .idle],
            isDarkMode: isDarkMode,
            assetExists: assetExists
        )
    }

    private static func resolveSnapshot(
        for state: VehicleState,
        angle: VehicleCameraAngle,
        priorityOrder: [VehicleVisualState],
        isDarkMode: Bool,
        assetExists: (String) -> Bool
    ) -> VehicleStageSnapshot {
        let activeCandidates = priorityOrder.filter { $0.isActive(in: state) }
        let requestedState = activeCandidates.first ?? .idle

        var displayedState: VehicleVisualState = .idle
        var resolvedName = angle.assetName
        var isFullDarkStudio = false
        var matched = false

        for candidate in activeCandidates {
            let base = VehicleVisualState.assetBaseName(for: angle, visualState: candidate)
            if isDarkMode {
                let darkName = "\(base)-dark"
                if assetExists(darkName) {
                    displayedState = candidate
                    resolvedName = darkName
                    isFullDarkStudio = true
                    matched = true
                    break
                }
            } else {
                let lightName = "\(base)-light"
                if assetExists(lightName) {
                    displayedState = candidate
                    resolvedName = lightName
                    isFullDarkStudio = false
                    matched = true
                    break
                }
            }
            if assetExists(base) {
                displayedState = candidate
                resolvedName = base
                isFullDarkStudio = false
                matched = true
                break
            }
        }

        if !matched {
            displayedState = .idle
            resolvedName = angle.assetName
            isFullDarkStudio = false
        }

        let showsCableFlow = state.isCharging && displayedState == .charging
        let portAuraMode: VehiclePortAuraMode = {
            if displayedState == .charging && state.chargingState == .charging {
                return .charging
            }
            if displayedState == .connected && state.chargingState.isCableConnected {
                return .connectedIdle
            }
            if displayedState == .portOpen && state.isChargePortOpen {
                return .portOpen
            }
            return .none
        }()

        let overlays = VehicleOverlaySet(
            showsCableFlow: showsCableFlow,
            portAuraMode: portAuraMode,
            showsSentryAccents: angle != .rear34 && state.isSentryArmed && (displayedState == .sentryArmed || isFullDarkStudio),
            showsSentryFloorRingFallback: !isFullDarkStudio && state.isSentryArmed && displayedState != .sentryArmed,
            showsClimateMist: state.isClimateActive,
            isClimateHeatingMist: state.isClimateHeatingMist
        )

        return VehicleStageSnapshot(
            angle: angle,
            requestedState: requestedState,
            displayedState: displayedState,
            assetName: resolvedName,
            isFullDarkStudio: isFullDarkStudio,
            overlays: overlays
        )
    }

    // MARK: Unified Status Badges & Atmosphere

    public static func chargingHeaderBadge(for state: VehicleState) -> VehicleStatusBadge {
        switch state.chargingState {
        case .charging:
            return VehicleStatusBadge(title: "Charging", tone: .chargingBlue, isHighlighted: true)
        case .completed:
            return VehicleStatusBadge(title: "Target Reached", tone: .pine, isHighlighted: true)
        case .connectedPaused:
            return VehicleStatusBadge(title: "Plugged In", tone: .heatAmber, isHighlighted: true)
        case .unplugged:
            if state.isChargePortOpen {
                return VehicleStatusBadge(title: "Port Open", tone: .neutral, isHighlighted: true)
            }
            return VehicleStatusBadge(title: "Unplugged", tone: .neutral, isHighlighted: false)
        }
    }

    public static func locationBadge(for state: VehicleState) -> VehicleStatusBadge {
        switch state.chargingState {
        case .charging:
            return VehicleStatusBadge(title: "Charging", tone: .chargingBlue, isHighlighted: true)
        case .completed:
            return VehicleStatusBadge(title: "Target Reached", tone: .pine, isHighlighted: true)
        case .connectedPaused:
            return VehicleStatusBadge(title: "Plugged In", tone: .heatAmber, isHighlighted: true)
        case .unplugged:
            return VehicleStatusBadge(title: "Parked", tone: .pine, isHighlighted: false)
        }
    }

    public static func atmosphereSeason(
        for state: VehicleState,
        date: Date = Date(),
        calendar: Calendar = .current
    ) -> NordicSeason {
        NordicSeason.resolve(
            exteriorTempC: state.hasConfirmedExteriorTemp ? state.exteriorTempC : 10.0,
            date: date,
            latitude: state.hasConfirmedLocation ? state.location.latitude : nil,
            calendar: calendar
        )
    }

    // MARK: Camera Focus & Transition Reducer

    /// Chooses the single best studio camera angle to showcase the given live vehicle state.
    public static func bestCameraAngle(for state: VehicleState) -> VehicleCameraAngle {
        if state.isCharging || state.isPluggedIn || state.isChargePortOpen {
            return .rear34
        }
        if state.isTailgateOpen {
            return .rear34
        }
        if state.isFrunkOpen {
            return .front34
        }
        if state.isWindowsVented {
            return .side
        }
        if state.isPanoramicSunshadeClosed {
            return .rear34
        }
        return .front34
    }

    /// Pure transition reducer for user actions, incoming telemetry, and camera selections.
    public static func transition(
        from current: VehicleState,
        currentAngle: VehicleCameraAngle,
        event: VehicleTransitionEvent,
        hasSyncedBefore: Bool = true,
        allowSimulatedPlugIn: Bool = false
    ) -> VehicleTransitionResult {
        switch event {
        case .userSelectedCamera(let angle):
            return VehicleTransitionResult(
                nextState: current,
                nextCameraAngle: angle,
                accepted: true
            )

        case .telemetryReceived(let latest):
            let nextAngle = resolvedCameraAngle(
                from: current,
                to: latest,
                currentAngle: currentAngle,
                hasSyncedBefore: hasSyncedBefore
            )
            return VehicleTransitionResult(
                nextState: latest,
                nextCameraAngle: nextAngle,
                accepted: true
            )

        case .userAction(let action):
            return applyUserAction(
                action,
                to: current,
                currentAngle: currentAngle,
                allowSimulatedPlugIn: allowSimulatedPlugIn
            )
        }
    }

    private static func resolvedCameraAngle(
        from previous: VehicleState,
        to latest: VehicleState,
        currentAngle: VehicleCameraAngle,
        hasSyncedBefore: Bool
    ) -> VehicleCameraAngle {
        if !hasSyncedBefore {
            return bestCameraAngle(for: latest)
        }

        let wasShowingPort = previous.isCharging || previous.isPluggedIn || previous.isChargePortOpen
        let nowShowingPort = latest.isCharging || latest.isPluggedIn || latest.isChargePortOpen
        if nowShowingPort && !wasShowingPort {
            return .rear34
        } else if latest.isTailgateOpen != previous.isTailgateOpen {
            return latest.isTailgateOpen ? .rear34 : bestCameraAngle(for: latest)
        } else if latest.isFrunkOpen != previous.isFrunkOpen {
            return latest.isFrunkOpen ? .front34 : bestCameraAngle(for: latest)
        } else if latest.isWindowsVented != previous.isWindowsVented {
            return latest.isWindowsVented ? .side : bestCameraAngle(for: latest)
        } else if latest.isPanoramicSunshadeClosed != previous.isPanoramicSunshadeClosed {
            return latest.isPanoramicSunshadeClosed ? .rear34 : bestCameraAngle(for: latest)
        } else if !nowShowingPort && wasShowingPort {
            return bestCameraAngle(for: latest)
        }
        return currentAngle
    }

    private static func applyUserAction(
        _ action: VehicleAction,
        to current: VehicleState,
        currentAngle: VehicleCameraAngle,
        allowSimulatedPlugIn: Bool
    ) -> VehicleTransitionResult {
        var next = current

        switch action {
        case .setLocked(let nextLocked):
            next.isLocked = nextLocked
            next.hasConfirmedLockStatus = true
            if !nextLocked {
                // Maintain invariant: Sentry Mode requires a locked vehicle.
                next.isSentryArmed = false
            }
            return VehicleTransitionResult(
                nextState: next,
                nextCameraAngle: .front34,
                accepted: true,
                optimisticToast: nextLocked ? "Zeekr 7X Locked" : "Zeekr 7X Unlocked",
                triggersDRLFlash: true
            )

        case .setSentry(let nextArmed):
            if nextArmed && !canArmSentry(in: current) {
                return VehicleTransitionResult(
                    nextState: current,
                    nextCameraAngle: currentAngle,
                    accepted: false,
                    rejectionMessage: "Lock Zeekr 7X first to arm Sentry Mode"
                )
            }
            next.isSentryArmed = nextArmed
            return VehicleTransitionResult(
                nextState: next,
                nextCameraAngle: .front34,
                accepted: true,
                optimisticToast: nextArmed ? "Sentry Mode Armed · 360° Active" : "Sentry Mode Disarmed"
            )

        case .setFrunk(let nextOpen):
            next.isFrunkOpen = nextOpen
            return VehicleTransitionResult(
                nextState: next,
                nextCameraAngle: .front34,
                accepted: true,
                optimisticToast: nextOpen ? "42 L Frunk Unlatched" : "Frunk Closed"
            )

        case .setTailgate(let nextOpen):
            next.isTailgateOpen = nextOpen
            return VehicleTransitionResult(
                nextState: next,
                nextCameraAngle: .rear34,
                accepted: true,
                optimisticToast: nextOpen ? "539 L Power Tailgate Opening" : "Tailgate Closing"
            )

        case .setWindowsVented(let nextVented):
            next.isWindowsVented = nextVented
            return VehicleTransitionResult(
                nextState: next,
                nextCameraAngle: nextVented ? .side : .front34,
                accepted: true,
                optimisticToast: nextVented ? "Windows Vented 15%" : "All Windows Closed"
            )

        case .setPanoramicSunshade(let nextClosed):
            next.isPanoramicSunshadeClosed = nextClosed
            return VehicleTransitionResult(
                nextState: next,
                nextCameraAngle: .rear34,
                accepted: true,
                optimisticToast: nextClosed ? "Panoramic Sunshade Closing" : "Panoramic Sunshade Opening"
            )

        case .setChargePort(let nextOpen):
            if !canToggleChargePort(in: current) {
                return VehicleTransitionResult(
                    nextState: current,
                    nextCameraAngle: currentAngle,
                    accepted: false,
                    rejectionMessage: "Unplug charging cable first"
                )
            }
            next.isChargePortOpen = nextOpen
            return VehicleTransitionResult(
                nextState: next,
                nextCameraAngle: nextOpen ? .rear34 : currentAngle,
                accepted: true,
                optimisticToast: nextOpen ? "Charge Port Opened" : "Charge Port Closed"
            )

        case .setCharging(let nextActive):
            if nextActive && !allowSimulatedPlugIn && !canRestartCharging(in: current) {
                let reason: String
                if !current.chargingState.isCableConnected {
                    reason = "Plug in a charging cable first"
                } else if current.stateOfChargePercent >= current.chargeLimitPercent {
                    reason = "Battery is already at your \(current.chargeLimitPercent)% charge limit"
                } else {
                    reason = "Charging is already active"
                }
                return VehicleTransitionResult(
                    nextState: current,
                    nextCameraAngle: currentAngle,
                    accepted: false,
                    rejectionMessage: reason
                )
            }
            next.isCharging = nextActive
            next.reportedChargePowerKW = nil
            next.reportedChargeVoltageV = nil
            next.reportedMinutesToFull = nil
            if nextActive {
                next.isPluggedIn = true
                next.isChargePortOpen = true
            }
            let toast: String
            if nextActive {
                toast = current.isPluggedIn ? "Restarting Charge Session" : "Starting Charge Session"
            } else {
                toast = "Stopping Charge Session"
            }
            return VehicleTransitionResult(
                nextState: next,
                nextCameraAngle: nextActive ? .rear34 : currentAngle,
                accepted: true,
                optimisticToast: toast
            )

        case .setClimate(let nextActive, let targetTempC):
            next.isClimateActive = nextActive
            if nextActive {
                next.driverTempC = targetTempC
                next.passengerTempC = targetTempC
                next.rearTempC = targetTempC
            }
            return VehicleTransitionResult(
                nextState: next,
                nextCameraAngle: .front34,
                accepted: true,
                optimisticToast: nextActive ? "Climate Preconditioning Active" : "Climate Off"
            )

        case .setDefrost(let nextActive):
            next.isDefrostActive = nextActive
            return VehicleTransitionResult(
                nextState: next,
                nextCameraAngle: currentAngle,
                accepted: true,
                optimisticToast: nextActive ? "Front & Mirror Defrost Active" : "Front & Mirror Defrost Off"
            )
        }
    }
}
