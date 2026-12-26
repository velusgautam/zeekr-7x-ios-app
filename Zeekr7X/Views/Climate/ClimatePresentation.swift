import Foundation

/// Value snapshot consolidating cabin thermal parameters across Climate subviews.
public struct CabinThermalSnapshot: Equatable, Sendable {
    public let isClimateActive: Bool
    public let isDefrostActive: Bool
    public let wheelHeatLevel: Int
    public let driverComfort: SeatComfortState
    public let passengerComfort: SeatComfortState
    public let rearLeftComfort: SeatComfortState
    public let rearRightComfort: SeatComfortState
    public let targetTempC: Double
    public let interiorTempC: Double

    public init(from state: VehicleState, targetTempOverride: Double? = nil) {
        self.isClimateActive = state.isClimateActive
        self.isDefrostActive = state.isDefrostActive
        self.wheelHeatLevel = state.steeringWheelHeatLevel
        self.driverComfort = state.driverSeatComfort
        self.passengerComfort = state.passengerSeatComfort
        self.rearLeftComfort = SeatComfortState.heating(level: state.rearLeftSeatHeatLevel)
        self.rearRightComfort = SeatComfortState.heating(level: state.rearRightSeatHeatLevel)
        self.targetTempC = targetTempOverride ?? state.driverTempC
        self.interiorTempC = state.interiorTempC
    }

    public var activeComfortZoneCount: Int {
        var count = 0
        if wheelHeatLevel > 0 { count += 1 }
        if driverComfort != .off { count += 1 }
        if passengerComfort != .off { count += 1 }
        if rearLeftComfort != .off { count += 1 }
        if rearRightComfort != .off { count += 1 }
        return count
    }
}

/// Pure, unit-testable presentation helpers for cabin climate controls.
public enum ClimatePresentation {
    public static func snapHalfDegree(_ value: Double) -> Double {
        let clamped = min(28.0, max(16.0, value))
        return (clamped * 2.0).rounded() / 2.0
    }

    public static func cycleHeatLevel(_ current: Int) -> Int {
        guard (0...3).contains(current) else { return 0 }
        return (current + 1) % 4
    }

    public static func intentLabel(targetTempC: Double, interiorTempC: Double, isActive: Bool) -> String {
        guard isActive else { return "Standby" }
        let delta = targetTempC - interiorTempC
        if delta >= 0.5 { return "Heating" }
        if delta <= -0.5 { return "Cooling" }
        return "Holding"
    }
}
