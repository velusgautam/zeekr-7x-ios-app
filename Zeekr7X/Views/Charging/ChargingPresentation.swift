import Foundation

/// Pure, unit-testable presentation helpers for the 800V Charging view.
public enum ChargingPresentation {
    public static func estimatedRealRangeKm(for limitPercent: Int, wltpRangeKm: Int) -> Int {
        let clampedLimit = min(100, max(0, limitPercent))
        let ratio = Double(clampedLimit) / 100.0
        return Int((Double(max(0, wltpRangeKm)) * ratio).rounded())
    }

    public static func chargeZoneLabel(for limitPercent: Int) -> String {
        switch limitPercent {
        case ...80: "Daily"
        case 81...90: "Commute"
        default: "Road Trip"
        }
    }

    public static func parseHHMM(_ value: String, fallbackHour: Int, fallbackMinute: Int, calendar: Calendar = .current) -> Date {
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
        return String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0)
    }

    public static func isValidWindow(start: Date, end: Date, calendar: Calendar = .current) -> Bool {
        let s = calendar.dateComponents([.hour, .minute], from: start)
        let e = calendar.dateComponents([.hour, .minute], from: end)
        return (s.hour, s.minute) != (e.hour, e.minute)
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
