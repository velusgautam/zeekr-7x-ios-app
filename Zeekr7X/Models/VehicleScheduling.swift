import Foundation

// MARK: - Charging Schedule Plan

public struct ChargingSchedulePlan: Equatable, Codable, Sendable {
    public var isEnabled: Bool
    public var startTime: String
    public var endTime: String
    public var bcCycleActive: Bool
    public var bcTempActive: Bool
    public var target: String
    public var timerId: String
    public var scheduledTime: String

    public init(
        isEnabled: Bool = false,
        startTime: String = "01:15",
        endTime: String = "06:45",
        bcCycleActive: Bool = false,
        bcTempActive: Bool = false,
        target: String = "2",
        timerId: String = "2",
        scheduledTime: String = ""
    ) {
        self.isEnabled = isEnabled
        self.startTime = startTime
        self.endTime = endTime
        self.bcCycleActive = bcCycleActive
        self.bcTempActive = bcTempActive
        self.target = target
        self.timerId = timerId
        self.scheduledTime = scheduledTime
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled, startTime, endTime, bcCycleActive, bcTempActive, target, timerId, scheduledTime
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        self.startTime = try container.decodeIfPresent(String.self, forKey: .startTime) ?? "01:15"
        self.endTime = try container.decodeIfPresent(String.self, forKey: .endTime) ?? "06:45"
        self.bcCycleActive = try container.decodeIfPresent(Bool.self, forKey: .bcCycleActive) ?? false
        self.bcTempActive = try container.decodeIfPresent(Bool.self, forKey: .bcTempActive) ?? false
        self.target = try container.decodeIfPresent(String.self, forKey: .target) ?? "2"
        self.timerId = try container.decodeIfPresent(String.self, forKey: .timerId) ?? "2"
        self.scheduledTime = try container.decodeIfPresent(String.self, forKey: .scheduledTime) ?? ""
    }

    public var windowSummary: String {
        "\(startTime) – \(endTime)"
    }
}

// MARK: - Travel Schedule Plan

public struct TravelScheduleSlot: Equatable, Codable, Sendable {
    public var day: String
    public var startTime: String
    public var timerActivation: String

    public init(
        day: String,
        startTime: String,
        timerActivation: String = "1"
    ) {
        self.day = day
        self.startTime = startTime
        self.timerActivation = timerActivation
    }

    /// Maps `calendar.component(.weekday, from:)` (`1` = Sun ... `7` = Sat)
    /// to EU TSP ISO weekday strings (`"1"` = Mon ... `"6"` = Sat, `"7"` = Sun).
    public static func isoWeekdayString(for date: Date, calendar: Calendar = .current) -> String {
        let weekday = calendar.component(.weekday, from: date)
        switch weekday {
        case 1: return "7"
        case 2...7: return String(weekday - 1)
        default: return "1"
        }
    }

    public static func weekdayShortLabel(for isoDay: String) -> String {
        switch isoDay.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "1": return "Mon"
        case "2": return "Tue"
        case "3": return "Wed"
        case "4": return "Thu"
        case "5": return "Fri"
        case "6": return "Sat"
        case "7": return "Sun"
        default: return "Trip"
        }
    }
}

public struct TravelSchedulePlan: Equatable, Codable, Sendable {
    public var isEnabled: Bool
    public var dayLabel: String
    public var departureTime: String
    public var scheduledTimeMs: String
    public var batteryPreconditioning: Bool
    public var acPreconditioning: Bool
    public var steeringWheelHeating: Bool
    public var scheduleList: [TravelScheduleSlot]
    public var timerId: String

    public init(
        isEnabled: Bool = false,
        dayLabel: String = "Daily",
        departureTime: String = "08:00",
        scheduledTimeMs: String = "",
        batteryPreconditioning: Bool = true,
        acPreconditioning: Bool = true,
        steeringWheelHeating: Bool = false,
        scheduleList: [TravelScheduleSlot] = [],
        timerId: String = "4"
    ) {
        self.isEnabled = isEnabled
        self.dayLabel = dayLabel
        self.departureTime = departureTime
        self.scheduledTimeMs = scheduledTimeMs
        self.batteryPreconditioning = batteryPreconditioning
        self.acPreconditioning = acPreconditioning
        self.steeringWheelHeating = steeringWheelHeating
        self.scheduleList = scheduleList
        self.timerId = timerId
    }

    public var selectedOptionCount: Int {
        [batteryPreconditioning, acPreconditioning, steeringWheelHeating].filter { $0 }.count
    }

    public var hasAnyOptionSelected: Bool {
        selectedOptionCount > 0
    }

    public var allOptionsSelected: Bool {
        selectedOptionCount == 3
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case dayLabel
        case departureTime
        case scheduledTimeMs
        case batteryPreconditioning
        case acPreconditioning
        case steeringWheelHeating
        case scheduleList
        case timerId
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        self.dayLabel = try container.decodeIfPresent(String.self, forKey: .dayLabel) ?? "Daily"
        self.departureTime = try container.decodeIfPresent(String.self, forKey: .departureTime) ?? "08:00"
        self.scheduledTimeMs = try container.decodeIfPresent(String.self, forKey: .scheduledTimeMs) ?? ""
        self.batteryPreconditioning = try container.decodeIfPresent(Bool.self, forKey: .batteryPreconditioning) ?? true
        self.acPreconditioning = try container.decodeIfPresent(Bool.self, forKey: .acPreconditioning) ?? true
        self.steeringWheelHeating = try container.decodeIfPresent(Bool.self, forKey: .steeringWheelHeating) ?? false
        self.scheduleList = try container.decodeIfPresent([TravelScheduleSlot].self, forKey: .scheduleList) ?? []
        self.timerId = try container.decodeIfPresent(String.self, forKey: .timerId) ?? "4"
    }
}

// MARK: - Future Trip Schedule

public struct FutureTripSchedule: Equatable, Codable, Sendable, Identifiable {
    public static let graceWindowSeconds: TimeInterval = 15 * 60

    public var id: UUID
    public var departureDate: Date
    public var isEnabled: Bool
    public var batteryPreconditioning: Bool
    public var acPreconditioning: Bool
    public var steeringWheelHeating: Bool
    public var repeatWeekly: Bool

    public init(
        id: UUID = UUID(),
        departureDate: Date,
        isEnabled: Bool = true,
        batteryPreconditioning: Bool = true,
        acPreconditioning: Bool = true,
        steeringWheelHeating: Bool = false,
        repeatWeekly: Bool = false
    ) {
        self.id = id
        self.departureDate = departureDate
        self.isEnabled = isEnabled
        self.batteryPreconditioning = batteryPreconditioning
        self.acPreconditioning = acPreconditioning
        self.steeringWheelHeating = steeringWheelHeating
        self.repeatWeekly = repeatWeekly
    }

    private enum CodingKeys: String, CodingKey {
        case id, departureDate, isEnabled, batteryPreconditioning, acPreconditioning, steeringWheelHeating, repeatWeekly
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.departureDate = try container.decodeIfPresent(Date.self, forKey: .departureDate) ?? Date()
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        self.batteryPreconditioning = try container.decodeIfPresent(Bool.self, forKey: .batteryPreconditioning) ?? true
        self.acPreconditioning = try container.decodeIfPresent(Bool.self, forKey: .acPreconditioning) ?? true
        self.steeringWheelHeating = try container.decodeIfPresent(Bool.self, forKey: .steeringWheelHeating) ?? false
        self.repeatWeekly = try container.decodeIfPresent(Bool.self, forKey: .repeatWeekly) ?? false
    }

    public var hasAnyOption: Bool {
        batteryPreconditioning || acPreconditioning || steeringWheelHeating
    }

    public func isoWeekdayString(calendar: Calendar = .current) -> String {
        TravelScheduleSlot.isoWeekdayString(for: departureDate, calendar: calendar)
    }

    public var isoWeekdayString: String {
        isoWeekdayString(calendar: .current)
    }

    public func weekdayShortLabel(calendar: Calendar = .current) -> String {
        TravelScheduleSlot.weekdayShortLabel(for: isoWeekdayString(calendar: calendar))
    }

    public var weekdayShortLabel: String {
        weekdayShortLabel(calendar: .current)
    }

    public func timeHHMM(calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.hour, .minute], from: departureDate)
        return String(format: "%02d:%02d", comps.hour ?? 8, comps.minute ?? 0)
    }

    public var timeHHMM: String {
        timeHHMM(calendar: .current)
    }

    public var epochMsString: String {
        String(Int64(departureDate.timeIntervalSince1970 * 1000.0))
    }

    public func isExpired(relativeTo now: Date = Date()) -> Bool {
        if repeatWeekly { return false }
        return departureDate < now.addingTimeInterval(-Self.graceWindowSeconds)
    }

    /// 6.5-day window guarantees a same-weekday schedule 7+ days out never collides early,
    /// including future-dated `repeatWeekly` series whose first occurrence is more than 6.5 days away.
    public func isWithinCarWindow(relativeTo now: Date = Date()) -> Bool {
        if repeatWeekly {
            return departureDate <= now.addingTimeInterval(156 * 3600)
        }
        return departureDate >= now.addingTimeInterval(-Self.graceWindowSeconds)
            && departureDate <= now.addingTimeInterval(156 * 3600)
    }

    /// Next wall-clock occurrence used for chronological sorting and car promotion.
    /// Applies a consistent 15-minute grace window on both week 1 and subsequent weekly occurrences.
    public func nextOccurrence(relativeTo now: Date = Date(), calendar: Calendar = .current) -> Date {
        let graceCutoff = now.addingTimeInterval(-Self.graceWindowSeconds)
        if !repeatWeekly || departureDate >= graceCutoff {
            return departureDate
        }
        let targetWeekday = calendar.component(.weekday, from: departureDate)
        let timeComps = calendar.dateComponents([.hour, .minute], from: departureDate)
        var searchComps = DateComponents()
        searchComps.weekday = targetWeekday
        searchComps.hour = timeComps.hour
        searchComps.minute = timeComps.minute
        searchComps.second = 0
        return calendar.nextDate(
            after: graceCutoff,
            matching: searchComps,
            matchingPolicy: .nextTimePreservingSmallerComponents
        ) ?? departureDate
    }

    public func formattedDateLabel(relativeTo now: Date = Date(), calendar: Calendar = .current) -> String {
        if repeatWeekly {
            return "Every \(weekdayShortLabel(calendar: calendar))"
        }
        if calendar.isDate(departureDate, inSameDayAs: now) {
            return "Today"
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(departureDate, inSameDayAs: tomorrow) {
            return "Tomorrow"
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = calendar.locale ?? .current
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("EEEMMMd")
        return formatter.string(from: departureDate)
    }

    public var formattedDateLabel: String {
        formattedDateLabel(relativeTo: Date(), calendar: .current)
    }
}

// MARK: - Pure Trip Orchestrator

public enum TripOrchestrator {
    public static func isTripArmedOnCar(
        _ trip: FutureTripSchedule,
        in trips: [FutureTripSchedule],
        masterEnabled: Bool,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Bool {
        guard masterEnabled,
              trip.isEnabled,
              trip.hasAnyOption,
              !trip.isExpired(relativeTo: now),
              trip.isWithinCarWindow(relativeTo: now)
        else {
            return false
        }

        let inWindowSorted = trips
            .filter {
                $0.isEnabled
                    && $0.hasAnyOption
                    && !$0.isExpired(relativeTo: now)
                    && $0.isWithinCarWindow(relativeTo: now)
            }
            .sorted { $0.nextOccurrence(relativeTo: now, calendar: calendar) < $1.nextOccurrence(relativeTo: now, calendar: calendar) }

        let targetDay = trip.isoWeekdayString(calendar: calendar)
        guard let winnerForWeekday = inWindowSorted.first(where: { $0.isoWeekdayString(calendar: calendar) == targetDay }) else {
            return false
        }
        return winnerForWeekday.id == trip.id
    }

    public static func buildCarTravelPlan(
        from trips: [FutureTripSchedule],
        masterEnabled: Bool,
        hadArmedPlan: Bool,
        currentTravelPlan: TravelSchedulePlan,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> (plan: TravelSchedulePlan?, signature: String) {
        let inWindowSorted = trips
            .filter {
                $0.isEnabled
                    && $0.hasAnyOption
                    && !$0.isExpired(relativeTo: now)
                    && $0.isWithinCarWindow(relativeTo: now)
            }
            .sorted { $0.nextOccurrence(relativeTo: now, calendar: calendar) < $1.nextOccurrence(relativeTo: now, calendar: calendar) }

        guard masterEnabled, let soonest = inWindowSorted.first else {
            if hadArmedPlan || (!masterEnabled && currentTravelPlan.isEnabled) {
                var offPlan = currentTravelPlan
                offPlan.isEnabled = false
                offPlan.scheduleList = []
                offPlan.scheduledTimeMs = ""
                return (offPlan, "OFF")
            }
            return (nil, "OFF")
        }

        var seenDays = Set<String>()
        var slots: [TravelScheduleSlot] = []
        for trip in inWindowSorted {
            let day = trip.isoWeekdayString(calendar: calendar)
            guard !seenDays.contains(day) else { continue }
            seenDays.insert(day)
            slots.append(
                TravelScheduleSlot(
                    day: day,
                    startTime: trip.timeHHMM(calendar: calendar),
                    timerActivation: "1"
                )
            )
        }
        slots.sort { (Int($0.day) ?? 99) < (Int($1.day) ?? 99) }

        let soonestOccurrence = soonest.nextOccurrence(relativeTo: now, calendar: calendar)
        let soonestMs = String(Int64(soonestOccurrence.timeIntervalSince1970 * 1000.0))

        let plan = TravelSchedulePlan(
            isEnabled: soonest.hasAnyOption,
            dayLabel: soonest.formattedDateLabel(relativeTo: now, calendar: calendar),
            departureTime: soonest.timeHHMM(calendar: calendar),
            scheduledTimeMs: soonestMs,
            batteryPreconditioning: soonest.batteryPreconditioning,
            acPreconditioning: soonest.acPreconditioning,
            steeringWheelHeating: soonest.steeringWheelHeating,
            scheduleList: slots,
            timerId: currentTravelPlan.timerId.isEmpty ? "4" : currentTravelPlan.timerId
        )

        let slotSig = slots.map { "\($0.day)@\($0.startTime)" }.joined(separator: ",")
        let oneShotSig = soonest.repeatWeekly ? "weekly" : soonestMs
        let sig = "\(plan.isEnabled)|\(slotSig)|\(oneShotSig)|b\(plan.batteryPreconditioning)|a\(plan.acPreconditioning)|w\(plan.steeringWheelHeating)"
        return (plan, sig)
    }

    /// Compares the vehicle's actual reported travel plan against our desired plan so edits
    /// made in the official Zeekr app or in-car screen are detected even when our local
    /// signature matches.
    public static func carPlanMatchesDesired(
        carPlan: TravelSchedulePlan,
        desiredPlan: TravelSchedulePlan
    ) -> Bool {
        guard carPlan.isEnabled == desiredPlan.isEnabled else { return false }
        if !desiredPlan.isEnabled {
            return true
        }
        guard carPlan.departureTime == desiredPlan.departureTime,
              carPlan.batteryPreconditioning == desiredPlan.batteryPreconditioning,
              carPlan.acPreconditioning == desiredPlan.acPreconditioning,
              carPlan.steeringWheelHeating == desiredPlan.steeringWheelHeating
        else {
            return false
        }
        let normalizedCarSlots = carPlan.scheduleList
            .filter { $0.timerActivation == "1" }
            .map { "\($0.day.trimmingCharacters(in: .whitespacesAndNewlines))@\($0.startTime.trimmingCharacters(in: .whitespacesAndNewlines))" }
            .sorted()
        let normalizedDesiredSlots = desiredPlan.scheduleList
            .filter { $0.timerActivation == "1" }
            .map { "\($0.day.trimmingCharacters(in: .whitespacesAndNewlines))@\($0.startTime.trimmingCharacters(in: .whitespacesAndNewlines))" }
            .sorted()
        return normalizedCarSlots == normalizedDesiredSlots
    }
}
