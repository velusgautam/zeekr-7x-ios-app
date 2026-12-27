import Foundation

/// Pure, unit-testable presentation helpers for cabin climate controls.
public enum ClimatePresentation {
    public static func snapHalfDegree(_ value: Double, range: ClosedRange<Double> = 16.0...28.0, step: Double = 0.5) -> Double {
        let snapped = (value / step).rounded() * step
        return min(range.upperBound, max(range.lowerBound, snapped))
    }

    public static func cycleHeatLevel(_ current: Int) -> Int {
        guard (0...3).contains(current) else { return 0 }
        return (current + 1) % 4
    }

    public static func activeComfortZoneCount(for state: VehicleState) -> Int {
        var count = 0
        if state.steeringWheelHeatLevel > 0 { count += 1 }
        if state.driverSeatComfort != .off { count += 1 }
        if state.passengerSeatComfort != .off { count += 1 }
        if state.rearLeftSeatHeatLevel > 0 { count += 1 }
        if state.rearRightSeatHeatLevel > 0 { count += 1 }
        return count
    }

    public static func intentLabel(targetTempC: Double, interiorTempC: Double, isActive: Bool) -> String {
        guard isActive else { return "Climate standby" }
        let delta = targetTempC - interiorTempC
        if delta > 0.5 { return "Heating cabin" }
        if delta < -0.5 { return "Cooling cabin" }
        return "Maintaining target"
    }
}
