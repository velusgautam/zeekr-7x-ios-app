import Foundation

// MARK: - Command Domain

public enum CommandDomain: Hashable, Sendable {
    case lock
    case climate
    case seatComfort(SeatZone)
    case steeringWheelHeat
    case defrost
    case batteryPreconditioning
    case panoramicSunshade
    case frunk
    case tailgate
    case chargePort
    case charging
    case chargeLimit
    case chargingPlan
    case travelPlan
    case windows
    case lighting
    case sentry
}

extension VehicleCommand {
    public var domain: CommandDomain {
        switch self {
        case .setLocked: return .lock
        case .setClimate, .setTargetTemperature: return .climate
        case .setSeatComfort(let zone, _): return .seatComfort(zone)
        case .setSteeringWheelHeat: return .steeringWheelHeat
        case .setDefrost: return .defrost
        case .setBatteryPreconditioning: return .batteryPreconditioning
        case .setPanoramicSunshade: return .panoramicSunshade
        case .setFrunk: return .frunk
        case .setTailgate: return .tailgate
        case .setChargePort: return .chargePort
        case .setCharging: return .charging
        case .setChargeLimit: return .chargeLimit
        case .setChargingPlan: return .chargingPlan
        case .setTravelPlan: return .travelPlan
        case .setWindowsVented: return .windows
        case .flashMatrixLEDs: return .lighting
        case .setSentry: return .sentry
        }
    }
}

// MARK: - Pure Command Reconciliation Rules

public enum VehicleCommandReconciliation {
    /// Domains whose commands must execute strictly FIFO on the wire so rapid toggles
    /// cannot reorder on the vehicle TCU (e.g. unlock after lock, auto-arm after manual disarm).
    public static func shouldSerializeDomain(_ domain: CommandDomain) -> Bool {
        switch domain {
        case .lock, .sentry, .batteryPreconditioning, .travelPlan:
            return true
        case .climate, .seatComfort, .steeringWheelHeat, .defrost,
             .panoramicSunshade, .frunk, .tailgate, .chargePort,
             .charging, .chargeLimit, .chargingPlan, .windows, .lighting:
            return false
        }
    }

    public static func isOneShotCommand(_ command: VehicleCommand) -> Bool {
        switch command {
        case .flashMatrixLEDs:
            return true
        default:
            return false
        }
    }

    public static func stateMatchesCommand(_ state: VehicleState, command: VehicleCommand) -> Bool {
        switch command {
        case .setLocked(let locked):
            return state.isLocked == locked
        case .setClimate(let active):
            return state.isClimateActive == active
        case .setTargetTemperature(let celsius):
            return abs(state.driverTempC - celsius) < 0.6 && state.isClimateActive
        case .setSeatComfort(let zone, let target):
            return state.seatComfort(for: zone) == target
        case .setSteeringWheelHeat(let level):
            return level > 0 ? state.steeringWheelHeatLevel > 0 : state.steeringWheelHeatLevel == 0
        case .setDefrost(let active):
            return state.isDefrostActive == active
        case .setPanoramicSunshade(let closed):
            return state.isPanoramicSunshadeClosed == closed
        case .setFrunk(let open):
            return state.isFrunkOpen == open
        case .setTailgate(let open):
            return state.isTailgateOpen == open
        case .setChargePort(let open):
            return state.isChargePortOpen == open
        case .setCharging(let active):
            return state.isCharging == active
        case .setChargeLimit(let percent):
            return abs(state.chargeLimitPercent - percent) <= 1
        case .setChargingPlan(let plan):
            if plan.isEnabled {
                return state.chargingPlan.isEnabled
                    && state.chargingPlan.startTime == plan.startTime
                    && state.chargingPlan.endTime == plan.endTime
            }
            return !state.chargingPlan.isEnabled
        case .setTravelPlan(let plan):
            return TripOrchestrator.carPlanMatchesDesired(carPlan: state.travelPlan, desiredPlan: plan)
        case .setWindowsVented(let vented):
            return state.isWindowsVented == vented
        case .setSentry(let armed):
            return state.isSentryArmed == armed
        case .setBatteryPreconditioning(let active):
            return state.isBatteryPreconditioningActive == active
        case .flashMatrixLEDs:
            return true
        }
    }

    /// Copies only the fields belonging to `domain` from `source` into `target`.
    /// Prevents concurrent in-flight commands from clobbering each other's optimistic state.
    public static func applyDomainState(
        _ domain: CommandDomain,
        to target: inout VehicleState,
        from source: VehicleState
    ) {
        switch domain {
        case .lock:
            target.isLocked = source.isLocked
            target.hasConfirmedLockStatus = source.hasConfirmedLockStatus
        case .climate:
            target.isClimateActive = source.isClimateActive
            target.driverTempC = source.driverTempC
            target.passengerTempC = source.passengerTempC
            target.rearTempC = source.rearTempC
        case .seatComfort(let zone):
            target.setSeatComfort(source.seatComfort(for: zone), for: zone)
        case .steeringWheelHeat:
            target.steeringWheelHeatLevel = source.steeringWheelHeatLevel
        case .defrost:
            target.isDefrostActive = source.isDefrostActive
        case .batteryPreconditioning:
            target.isBatteryPreconditioningActive = source.isBatteryPreconditioningActive
        case .panoramicSunshade:
            target.isPanoramicSunshadeClosed = source.isPanoramicSunshadeClosed
        case .frunk:
            target.isFrunkOpen = source.isFrunkOpen
        case .tailgate:
            target.isTailgateOpen = source.isTailgateOpen
        case .chargePort:
            target.isChargePortOpen = source.isChargePortOpen
        case .charging:
            target.isCharging = source.isCharging
            target.isPluggedIn = source.isPluggedIn
            target.isChargePortOpen = source.isChargePortOpen
            target.reportedChargePowerKW = source.reportedChargePowerKW
            target.reportedChargeVoltageV = source.reportedChargeVoltageV
            target.reportedMinutesToFull = source.reportedMinutesToFull
        case .chargeLimit:
            target.chargeLimitPercent = source.chargeLimitPercent
        case .chargingPlan:
            target.chargingPlan = source.chargingPlan
        case .travelPlan:
            target.travelPlan = source.travelPlan
        case .windows:
            target.isWindowsVented = source.isWindowsVented
        case .lighting:
            break
        case .sentry:
            target.isSentryArmed = source.isSentryArmed
        }
    }
}
