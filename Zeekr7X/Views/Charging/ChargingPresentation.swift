import Foundation

/// Pure, unit-testable presentation helpers for the 800V Charging view.
public enum ChargingPresentation {
    /// Derives projected real-world range from live `currentRangeKm` and `currentSoc`,
    /// returning `nil` when either telemetry input is unavailable.
    public static func estimatedRealRangeKm(
        for targetPercent: Int,
        currentSoc: Int,
        currentRangeKm: Int?
    ) -> Int? {
        guard currentSoc > 0, let currentRangeKm, currentRangeKm > 0 else { return nil }
        let kmPerPercent = Double(currentRangeKm) / Double(currentSoc)
        return Int((kmPerPercent * Double(targetPercent)).rounded())
    }

    public static func chargeZoneLabel(for limitPercent: Int) -> String {
        switch limitPercent {
        case ...80: "Daily Optimal Zone"
        case 81...90: "Extended Zone"
        default: "Full Trip Zone"
        }
    }

    public static func parseHHMM(
        _ value: String,
        fallbackHour: Int = 8,
        fallbackMinute: Int = 0,
        calendar: Calendar = .current
    ) -> Date {
        let parts = value.split(separator: ":").compactMap { Int($0) }
        let hour = (parts.count == 2 && (0..<24).contains(parts[0])) ? parts[0] : fallbackHour
        let minute = (parts.count == 2 && (0..<60).contains(parts[1])) ? parts[1] : fallbackMinute
        var comps = calendar.dateComponents([.year, .month, .day], from: Date())
        comps.hour = hour
        comps.minute = minute
        comps.second = 0
        return calendar.date(from: comps) ?? Date()
    }

    public static func formatHHMM(_ date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", comps.hour ?? 8, comps.minute ?? 0)
    }

    public static func isValidWindow(start: Date, end: Date, calendar: Calendar = .current) -> Bool {
        formatHHMM(start, calendar: calendar) != formatHHMM(end, calendar: calendar)
    }

    public static func defaultNextTripDate(from reference: Date = Date(), calendar: Calendar = .current) -> Date {
        let nextDay = calendar.date(byAdding: .day, value: 1, to: reference) ?? reference.addingTimeInterval(86400)
        var comps = calendar.dateComponents([.year, .month, .day], from: nextDay)
        comps.hour = 8
        comps.minute = 0
        comps.second = 0
        return calendar.date(from: comps) ?? nextDay
    }
}
