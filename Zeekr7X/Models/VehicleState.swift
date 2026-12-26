import Foundation

// MARK: - Studio Camera Angles

public enum VehicleCameraAngle: String, CaseIterable, Codable, Sendable, Identifiable {
    case front34
    case side
    case rear34

    public var id: String { rawValue }

    public var assetName: String {
        switch self {
        case .front34: "zeekr7x-hero"
        case .side: "zeekr7x-side"
        case .rear34: "zeekr7x-rear34"
        }
    }

    /// Resolves the highest-priority full-scene studio photograph for the current vehicle state
    /// and theme (Light / Dark), automatically using dedicated full-scene renders as they are bundled.
    public func resolvedStudioAssetName(
        for state: VehicleState,
        isDarkMode: Bool,
        assetExists: (String) -> Bool
    ) -> (name: String, isFullDarkStudio: Bool) {
        var baseCandidates: [String] = []

        switch self {
        case .front34:
            if state.isFrunkOpen {
                baseCandidates.append("zeekr7x-hero-frunk-open")
            }
            if state.isCharging {
                baseCandidates.append("zeekr7x-hero-charging")
            } else if state.isPluggedIn {
                baseCandidates.append("zeekr7x-hero-connected")
            } else if state.isChargePortOpen {
                baseCandidates.append("zeekr7x-hero-port-open")
            }
            if state.isSentryArmed {
                baseCandidates.append("zeekr7x-hero-sentry")
            }
            if state.isWindowsVented {
                baseCandidates.append("zeekr7x-hero-windows-vented")
            }
            baseCandidates.append("zeekr7x-hero")

        case .side:
            if state.isSentryArmed {
                baseCandidates.append("zeekr7x-side-sentry")
            }
            if state.isWindowsVented {
                baseCandidates.append("zeekr7x-side-windows-vented")
            }
            baseCandidates.append("zeekr7x-side")

        case .rear34:
            if state.isTailgateOpen {
                baseCandidates.append("zeekr7x-rear34-tailgate-open")
            }
            if state.isCharging {
                baseCandidates.append("zeekr7x-rear34-charging")
            } else if state.isPluggedIn {
                baseCandidates.append("zeekr7x-rear34-connected")
            } else if state.isChargePortOpen {
                baseCandidates.append("zeekr7x-rear34-port-open")
            }
            if state.isSentryArmed {
                baseCandidates.append("zeekr7x-rear34-sentry")
            }
            if state.isPanoramicSunshadeClosed {
                baseCandidates.append("zeekr7x-rear34-sunshade-closed")
            }
            baseCandidates.append("zeekr7x-rear34")
        }

        for base in baseCandidates {
            if isDarkMode {
                let darkName = "\(base)-dark"
                if assetExists(darkName) {
                    return (darkName, true)
                }
            } else {
                let lightName = "\(base)-light"
                if assetExists(lightName) {
                    return (lightName, false)
                }
            }
            if assetExists(base) {
                return (base, false)
            }
        }

        return (assetName, false)
    }

    public var title: String {
        switch self {
        case .front34: "Front 3/4"
        case .side: "Profile"
        case .rear34: "Rear 3/4"
        }
    }
}

// MARK: - Air Suspension

public enum SuspensionHeight: String, CaseIterable, Codable, Sendable {
    case entry
    case standard
    case high
    case offroad

    public var displayName: String {
        switch self {
        case .entry: "Entry"
        case .standard: "Standard"
        case .high: "High"
        case .offroad: "Off-Road"
        }
    }

    public var mmOffsetLabel: String {
        switch self {
        case .entry: "-20 mm"
        case .standard: "0 mm"
        case .high: "+25 mm"
        case .offroad: "+45 mm"
        }
    }

    public var millimeterOffset: Int {
        switch self {
        case .entry: -20
        case .standard: 0
        case .high: 25
        case .offroad: 45
        }
    }

    /// Physically proportional vertical body travel relative to the ~74pt 21" wheel diameter
    /// (745 mm tire -> ~0.10–0.14 pt/mm so -20 / 0 / +25 / +45 mm looks true-to-life).
    public var heroVerticalOffsetPt: Double {
        switch self {
        case .entry: 2.5
        case .standard: 0
        case .high: -3.5
        case .offroad: -6.5
        }
    }

    public var floorShadowScale: Double {
        switch self {
        case .entry: 1.03
        case .standard: 1.0
        case .high: 0.96
        case .offroad: 0.92
        }
    }

    public var next: SuspensionHeight {
        switch self {
        case .entry: .standard
        case .standard: .high
        case .high: .offroad
        case .offroad: .entry
        }
    }
}

// MARK: - Power Doors

public enum DoorPosition: String, CaseIterable, Codable, Sendable, Identifiable {
    case frontLeft = "FL"
    case frontRight = "FR"
    case rearLeft = "RL"
    case rearRight = "RR"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .frontLeft: "Front Left"
        case .frontRight: "Front Right"
        case .rearLeft: "Rear Left"
        case .rearRight: "Rear Right"
        }
    }

    public var isLeftSide: Bool {
        switch self {
        case .frontLeft, .rearLeft: true
        case .frontRight, .rearRight: false
        }
    }

    /// Outward swing angle in degrees for top-down orthographic kinematics (vehicle facing up / -Y).
    /// Left doors rotate +42° outward to the left; right doors rotate -42° outward to the right.
    public var openRotationDegrees: Double {
        isLeftSide ? 42.0 : -42.0
    }
}

public struct DoorSet: Equatable, Codable, Sendable {
    public var frontLeft: Bool
    public var frontRight: Bool
    public var rearLeft: Bool
    public var rearRight: Bool

    public init(
        frontLeft: Bool = false,
        frontRight: Bool = false,
        rearLeft: Bool = false,
        rearRight: Bool = false
    ) {
        self.frontLeft = frontLeft
        self.frontRight = frontRight
        self.rearLeft = rearLeft
        self.rearRight = rearRight
    }

    public var anyOpen: Bool {
        frontLeft || frontRight || rearLeft || rearRight
    }

    public var openCount: Int {
        [frontLeft, frontRight, rearLeft, rearRight].filter { $0 }.count
    }

    public subscript(position: DoorPosition) -> Bool {
        get {
            switch position {
            case .frontLeft: frontLeft
            case .frontRight: frontRight
            case .rearLeft: rearLeft
            case .rearRight: rearRight
            }
        }
        set {
            switch position {
            case .frontLeft: frontLeft = newValue
            case .frontRight: frontRight = newValue
            case .rearLeft: rearLeft = newValue
            case .rearRight: rearRight = newValue
            }
        }
    }

    public mutating func closeAll() {
        frontLeft = false
        frontRight = false
        rearLeft = false
        rearRight = false
    }
}

// MARK: - Climate & Seating

public enum SeatZone: String, CaseIterable, Codable, Sendable, Identifiable {
    case driver
    case passenger
    case rearLeft
    case rearRight

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .driver: "Driver Seat"
        case .passenger: "Passenger Seat"
        case .rearLeft: "Rear Left Seat"
        case .rearRight: "Rear Right Seat"
        }
    }

    public var shortName: String {
        switch self {
        case .driver: "Driver"
        case .passenger: "Pass"
        case .rearLeft: "Rear L"
        case .rearRight: "Rear R"
        }
    }

    public var supportsVentilation: Bool {
        switch self {
        case .driver, .passenger: true
        case .rearLeft, .rearRight: false
        }
    }
}

public enum SeatComfortState: Int, CaseIterable, Codable, Sendable {
    case off = 0
    case heating1 = 1
    case heating2 = 2
    case heating3 = 3
    case ventilation1 = 4
    case ventilation2 = 5
    case ventilation3 = 6

    public static func heating(level: Int) -> SeatComfortState {
        switch level {
        case 1: .heating1
        case 2: .heating2
        case 3: .heating3
        default: .off
        }
    }

    public static func ventilation(level: Int) -> SeatComfortState {
        switch level {
        case 1: .ventilation1
        case 2: .ventilation2
        case 3: .ventilation3
        default: .off
        }
    }

    /// Alias used by `ClimateView` for readability alongside `.heating(level:)`.
    public static func ventilating(level: Int) -> SeatComfortState {
        ventilation(level: level)
    }

    public var next: SeatComfortState {
        SeatComfortState(rawValue: (rawValue + 1) % Self.allCases.count) ?? .off
    }

    public var isActive: Bool {
        self != .off
    }

    public var isHeating: Bool {
        (1...3).contains(rawValue)
    }

    public var isVentilating: Bool {
        (4...6).contains(rawValue)
    }

    public var level: Int {
        switch self {
        case .off: 0
        case .heating1, .ventilation1: 1
        case .heating2, .ventilation2: 2
        case .heating3, .ventilation3: 3
        }
    }

    public var heatLevel: Int {
        isHeating ? level : 0
    }

    public var ventLevel: Int {
        isVentilating ? level : 0
    }

    public var displayLabel: String {
        switch self {
        case .off: "Off"
        case .heating1: "Heating · Level 1"
        case .heating2: "Heating · Level 2"
        case .heating3: "Heating · Level 3"
        case .ventilation1: "Ventilation · Level 1"
        case .ventilation2: "Ventilation · Level 2"
        case .ventilation3: "Ventilation · Level 3"
        }
    }

    public var compactBadge: String {
        switch self {
        case .off: "Off"
        case .heating1: "H1"
        case .heating2: "H2"
        case .heating3: "H3"
        case .ventilation1: "V1"
        case .ventilation2: "V2"
        case .ventilation3: "V3"
        }
    }
}

// MARK: - Charging

public enum ChargeMode: String, CaseIterable, Codable, Sendable {
    case ac22kW
    case dc420kW

    public var shortTitle: String {
        switch self {
        case .ac22kW: "22 kW 3-Phase AC"
        case .dc420kW: "420 kW 800V DC"
        }
    }

    public var navSummarySuffix: String {
        switch self {
        case .ac22kW: "22 kW AC"
        case .dc420kW: "420 kW DC"
        }
    }
}

public enum ChargingConnectionState: String, Codable, Equatable, Sendable {
    case unplugged
    case connectedPaused
    case charging
    case completed

    public var statusTitle: String {
        switch self {
        case .unplugged: "Unplugged"
        case .connectedPaused: "Cable Connected · Charging Stopped"
        case .charging: "Charging"
        case .completed: "Cable Connected · Target Reached"
        }
    }

    public var isCableConnected: Bool {
        self != .unplugged
    }
}

public struct ChargingSchedulePlan: Equatable, Codable, Sendable {
    public var isEnabled: Bool
    public var startTime: String
    public var endTime: String
    public var bcCycleActive: Bool
    public var bcTempActive: Bool

    public init(
        isEnabled: Bool = false,
        startTime: String = "01:15",
        endTime: String = "06:45",
        bcCycleActive: Bool = false,
        bcTempActive: Bool = false
    ) {
        self.isEnabled = isEnabled
        self.startTime = startTime
        self.endTime = endTime
        self.bcCycleActive = bcCycleActive
        self.bcTempActive = bcTempActive
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled, startTime, endTime, bcCycleActive, bcTempActive
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        self.startTime = try container.decodeIfPresent(String.self, forKey: .startTime) ?? "01:15"
        self.endTime = try container.decodeIfPresent(String.self, forKey: .endTime) ?? "06:45"
        self.bcCycleActive = try container.decodeIfPresent(Bool.self, forKey: .bcCycleActive) ?? false
        self.bcTempActive = try container.decodeIfPresent(Bool.self, forKey: .bcTempActive) ?? false
    }

    public var windowSummary: String {
        "\(startTime) – \(endTime)"
    }
}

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

public struct FutureTripSchedule: Equatable, Codable, Sendable, Identifiable {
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
        return departureDate < now.addingTimeInterval(-15 * 60)
    }

    /// 6.5-day window guarantees a same-weekday schedule 7+ days out never collides early,
    /// including future-dated `repeatWeekly` series whose first occurrence is more than 6.5 days away.
    public func isWithinCarWindow(relativeTo now: Date = Date()) -> Bool {
        if repeatWeekly {
            return departureDate <= now.addingTimeInterval(156 * 3600)
        }
        return departureDate >= now.addingTimeInterval(-15 * 60)
            && departureDate <= now.addingTimeInterval(156 * 3600)
    }

    /// Next wall-clock occurrence used for chronological sorting and car promotion.
    public func nextOccurrence(relativeTo now: Date = Date(), calendar: Calendar = .current) -> Date {
        if !repeatWeekly || departureDate >= now.addingTimeInterval(-15 * 60) {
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
            after: now,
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
        return departureDate.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    public var formattedDateLabel: String {
        formattedDateLabel(relativeTo: Date(), calendar: .current)
    }
}

// MARK: - Location, Tires & Specs

public struct VehicleLocation: Equatable, Codable, Sendable {
    public var locality: String
    public var latitude: Double
    public var longitude: Double

    public init(
        locality: String = "Stockholm, Sweden",
        latitude: Double = 59.3293,
        longitude: Double = 18.0686
    ) {
        self.locality = locality
        self.latitude = latitude
        self.longitude = longitude
    }

    public var formattedCoordinates: String {
        let latHemisphere = latitude >= 0 ? "N" : "S"
        let lonHemisphere = longitude >= 0 ? "E" : "W"
        return String(
            format: "%.4f° %@ · %.4f° %@",
            abs(latitude),
            latHemisphere,
            abs(longitude),
            lonHemisphere
        )
    }

    public static let stockholmDefault = VehicleLocation()
}

public enum TirePressureStatus: Equatable, Sendable {
    case unavailable
    case low
    case nominal
    case high

    public static func from(bar: Double) -> TirePressureStatus {
        guard bar.isFinite, bar > 0.1 else { return .unavailable }
        if bar < 2.3 { return .low }
        if bar > 3.2 { return .high }
        return .nominal
    }

    public var label: String {
        switch self {
        case .unavailable: return "—"
        case .low: return "Low"
        case .nominal: return "Nominal"
        case .high: return "High"
        }
    }
}

public struct TirePressures: Equatable, Codable, Sendable {
    public var frontLeftBar: Double
    public var frontRightBar: Double
    public var rearLeftBar: Double
    public var rearRightBar: Double

    public init(
        frontLeftBar: Double = 2.7,
        frontRightBar: Double = 2.7,
        rearLeftBar: Double = 2.7,
        rearRightBar: Double = 2.7
    ) {
        self.frontLeftBar = frontLeftBar
        self.frontRightBar = frontRightBar
        self.rearLeftBar = rearLeftBar
        self.rearRightBar = rearRightBar
    }
}

public struct VehicleSpecs: Equatable, Codable, Sendable {
    public var modelYear: Int
    public var modelName: String
    public var trimName: String
    public var paintName: String
    public var interiorName: String
    public var batteryChemistry: String
    public var grossBatteryKWh: Double
    public var usableBatteryKWh: Double
    public var wltpRangeKm: Int
    public var wltpConsumptionKWhPer100Km: Double
    public var maxPowerKW: Int
    public var maxHorsepower: Int
    public var maxTorqueNm: Int
    public var zeroToHundredSeconds: Double
    public var topSpeedKmh: Int
    public var maxACPowerKW: Double
    public var maxDCPowerKW: Double
    public var dcFastCharge10to80Minutes: Int
    public var acCharge10to100Hours: Double
    public var maxV2LPowerKW: Double
    public var frunkVolumeLiters: Int
    public var tailgateVolumeLiters: Int
    public var lengthMm: Int
    public var wheelbaseMm: Int
    public var widthWithoutMirrorsMm: Int
    public var heightMm: Int
    public var minGroundClearanceMm: Int
    public var curbWeightKg: Int
    public var brakedTowingKg: Int
    public var tireSize: String
    public var tireModel: String

    public init(
        modelYear: Int = 2026,
        modelName: String = "Zeekr 7X",
        trimName: String = "Privilege AWD",
        paintName: String = "Forest Green Metallic · Contrasting Black Roof",
        interiorName: String = "Charcoal Black Perforated Nappa/PU",
        batteryChemistry: String = "NMC",
        grossBatteryKWh: Double = 100.0,
        usableBatteryKWh: Double = 94.0,
        wltpRangeKm: Int = 543,
        wltpConsumptionKWhPer100Km: Double = 19.9,
        maxPowerKW: Int = 475,
        maxHorsepower: Int = 639,
        maxTorqueNm: Int = 710,
        zeroToHundredSeconds: Double = 3.8,
        topSpeedKmh: Int = 210,
        maxACPowerKW: Double = 22.0,
        maxDCPowerKW: Double = 420.0,
        dcFastCharge10to80Minutes: Int = 16,
        acCharge10to100Hours: Double = 5.5,
        maxV2LPowerKW: Double = 3.3,
        frunkVolumeLiters: Int = 42,
        tailgateVolumeLiters: Int = 539,
        lengthMm: Int = 4787,
        wheelbaseMm: Int = 2900,
        widthWithoutMirrorsMm: Int = 1930,
        heightMm: Int = 1650,
        minGroundClearanceMm: Int = 173,
        curbWeightKg: Int = 2535,
        brakedTowingKg: Int = 2000,
        tireSize: String = "265/40R21",
        tireModel: String = #"21" 265/40R21 · 4-Piston Orange Calipers"#
    ) {
        self.modelYear = modelYear
        self.modelName = modelName
        self.trimName = trimName
        self.paintName = paintName
        self.interiorName = interiorName
        self.batteryChemistry = batteryChemistry
        self.grossBatteryKWh = grossBatteryKWh
        self.usableBatteryKWh = usableBatteryKWh
        self.wltpRangeKm = wltpRangeKm
        self.wltpConsumptionKWhPer100Km = wltpConsumptionKWhPer100Km
        self.maxPowerKW = maxPowerKW
        self.maxHorsepower = maxHorsepower
        self.maxTorqueNm = maxTorqueNm
        self.zeroToHundredSeconds = zeroToHundredSeconds
        self.topSpeedKmh = topSpeedKmh
        self.maxACPowerKW = maxACPowerKW
        self.maxDCPowerKW = maxDCPowerKW
        self.dcFastCharge10to80Minutes = dcFastCharge10to80Minutes
        self.acCharge10to100Hours = acCharge10to100Hours
        self.maxV2LPowerKW = maxV2LPowerKW
        self.frunkVolumeLiters = frunkVolumeLiters
        self.tailgateVolumeLiters = tailgateVolumeLiters
        self.lengthMm = lengthMm
        self.wheelbaseMm = wheelbaseMm
        self.widthWithoutMirrorsMm = widthWithoutMirrorsMm
        self.heightMm = heightMm
        self.minGroundClearanceMm = minGroundClearanceMm
        self.curbWeightKg = curbWeightKg
        self.brakedTowingKg = brakedTowingKg
        self.tireSize = tireSize
        self.tireModel = tireModel
    }

    public var specHeadline: String {
        "\(modelYear) \(trimName) · \(Int(grossBatteryKWh.rounded())) kWh \(batteryChemistry) 800V"
    }
}

// MARK: - Vehicle State

public struct VehicleState: Equatable, Codable, Sendable {
    public var specs: VehicleSpecs
    public var stateOfChargePercent: Int
    public var chargeLimitPercent: Int
    public var isLocked: Bool
    public var isClimateActive: Bool
    public var driverTempC: Double
    public var passengerTempC: Double
    public var rearTempC: Double
    public var interiorTempC: Double
    public var exteriorTempC: Double
    public var pm25Micrograms: Int
    public var driverSeatComfort: SeatComfortState
    public var passengerSeatComfort: SeatComfortState
    public var rearLeftSeatHeatLevel: Int
    public var rearRightSeatHeatLevel: Int
    public var steeringWheelHeatLevel: Int
    public var isMassageActive: Bool
    public var isDefrostActive: Bool
    public var isCampPetModeActive: Bool
    public var isPanoramicSunshadeClosed: Bool
    public var isFragranceActive: Bool
    public var isChargePortOpen: Bool
    public var isPluggedIn: Bool
    public var isCharging: Bool
    public var chargeMode: ChargeMode
    public var chargingPlan: ChargingSchedulePlan
    public var travelPlan: TravelSchedulePlan
    public var isV2LActive: Bool
    public var isScheduledDepartureActive: Bool
    public var scheduledDepartureSummary: String
    public var isFrunkOpen: Bool
    public var isTailgateOpen: Bool
    public var isSentryArmed: Bool
    /// HV battery thermal preconditioning (`ZAN`), read back from `hvBatteryPreHeatingActive`.
    public var isBatteryPreconditioningActive: Bool
    public var isWindowsVented: Bool
    public var suspensionHeight: SuspensionHeight
    public var doors: DoorSet
    public var location: VehicleLocation
    public var tirePressures: TirePressures
    public var reportedRangeKm: Int?
    public var reportedChargePowerKW: Double?
    public var reportedChargeVoltageV: Double?
    public var reportedMinutesToFull: Int?
    public var odometerKm: Int?
    public var twelveVoltBatteryV: Double?
    public var osVersion: String?
    public var plateNumber: String?
    public var hasConfirmedLocation: Bool
    public var hasConfirmedLockStatus: Bool
    public var hasConfirmedExteriorTemp: Bool
    public var isFreshTelemetry: Bool

    public var isRearSeatsHeated: Bool {
        get { rearLeftSeatHeatLevel > 0 || rearRightSeatHeatLevel > 0 }
        set {
            let level = newValue ? 2 : 0
            rearLeftSeatHeatLevel = level
            rearRightSeatHeatLevel = level
        }
    }

    public var isSteeringWheelHeatActive: Bool {
        get { steeringWheelHeatLevel > 0 }
        set { steeringWheelHeatLevel = newValue ? 2 : 0 }
    }

    public func seatComfort(for zone: SeatZone) -> SeatComfortState {
        switch zone {
        case .driver: driverSeatComfort
        case .passenger: passengerSeatComfort
        case .rearLeft: .heating(level: rearLeftSeatHeatLevel)
        case .rearRight: .heating(level: rearRightSeatHeatLevel)
        }
    }

    public mutating func setSeatComfort(_ comfort: SeatComfortState, for zone: SeatZone) {
        switch zone {
        case .driver: driverSeatComfort = comfort
        case .passenger: passengerSeatComfort = comfort
        case .rearLeft: rearLeftSeatHeatLevel = comfort.isHeating ? comfort.level : 0
        case .rearRight: rearRightSeatHeatLevel = comfort.isHeating ? comfort.level : 0
        }
    }

    public init(
        specs: VehicleSpecs = VehicleSpecs(),
        stateOfChargePercent: Int = 78,
        chargeLimitPercent: Int = 80,
        isLocked: Bool = true,
        isClimateActive: Bool = false,
        driverTempC: Double = 21.5,
        passengerTempC: Double = 21.5,
        rearTempC: Double = 21.0,
        interiorTempC: Double = 14.0,
        exteriorTempC: Double = 2.0,
        pm25Micrograms: Int = 6,
        driverSeatComfort: SeatComfortState = .off,
        passengerSeatComfort: SeatComfortState = .off,
        rearLeftSeatHeatLevel: Int = 0,
        rearRightSeatHeatLevel: Int = 0,
        steeringWheelHeatLevel: Int = 0,
        isMassageActive: Bool = false,
        isDefrostActive: Bool = false,
        isCampPetModeActive: Bool = false,
        isPanoramicSunshadeClosed: Bool = false,
        isFragranceActive: Bool = false,
        isChargePortOpen: Bool = false,
        isPluggedIn: Bool = false,
        isCharging: Bool = false,
        chargeMode: ChargeMode = .ac22kW,
        chargingPlan: ChargingSchedulePlan = ChargingSchedulePlan(),
        travelPlan: TravelSchedulePlan = TravelSchedulePlan(),
        isV2LActive: Bool = false,
        isScheduledDepartureActive: Bool = false,
        scheduledDepartureSummary: String = "",
        isFrunkOpen: Bool = false,
        isTailgateOpen: Bool = false,
        isSentryArmed: Bool = false,
        isBatteryPreconditioningActive: Bool = false,
        isWindowsVented: Bool = false,
        suspensionHeight: SuspensionHeight = .standard,
        doors: DoorSet = DoorSet(),
        location: VehicleLocation = .stockholmDefault,
        tirePressures: TirePressures = TirePressures(),
        reportedRangeKm: Int? = nil,
        reportedChargePowerKW: Double? = nil,
        reportedChargeVoltageV: Double? = nil,
        reportedMinutesToFull: Int? = nil,
        odometerKm: Int? = nil,
        twelveVoltBatteryV: Double? = nil,
        osVersion: String? = nil,
        plateNumber: String? = nil,
        hasConfirmedLocation: Bool = true,
        hasConfirmedLockStatus: Bool = true,
        hasConfirmedExteriorTemp: Bool = true,
        isFreshTelemetry: Bool = true
    ) {
        self.specs = specs
        self.stateOfChargePercent = stateOfChargePercent
        self.chargeLimitPercent = chargeLimitPercent
        self.isLocked = isLocked
        self.isClimateActive = isClimateActive
        self.driverTempC = driverTempC
        self.passengerTempC = passengerTempC
        self.rearTempC = rearTempC
        self.interiorTempC = interiorTempC
        self.exteriorTempC = exteriorTempC
        self.pm25Micrograms = pm25Micrograms
        self.driverSeatComfort = driverSeatComfort
        self.passengerSeatComfort = passengerSeatComfort
        self.rearLeftSeatHeatLevel = min(3, max(0, rearLeftSeatHeatLevel))
        self.rearRightSeatHeatLevel = min(3, max(0, rearRightSeatHeatLevel))
        self.steeringWheelHeatLevel = min(3, max(0, steeringWheelHeatLevel))
        self.isMassageActive = isMassageActive
        self.isDefrostActive = isDefrostActive
        self.isCampPetModeActive = isCampPetModeActive
        self.isPanoramicSunshadeClosed = isPanoramicSunshadeClosed
        self.isFragranceActive = isFragranceActive
        self.isChargePortOpen = isChargePortOpen
        self.isPluggedIn = isPluggedIn
        self.isCharging = isCharging
        self.chargeMode = chargeMode
        self.chargingPlan = chargingPlan
        self.travelPlan = travelPlan
        self.isV2LActive = isV2LActive
        self.isScheduledDepartureActive = isScheduledDepartureActive
        self.scheduledDepartureSummary = scheduledDepartureSummary
        self.isFrunkOpen = isFrunkOpen
        self.isTailgateOpen = isTailgateOpen
        self.isSentryArmed = isSentryArmed
        self.isBatteryPreconditioningActive = isBatteryPreconditioningActive
        self.isWindowsVented = isWindowsVented
        self.suspensionHeight = suspensionHeight
        self.doors = doors
        self.location = location
        self.tirePressures = tirePressures
        self.reportedRangeKm = reportedRangeKm
        self.reportedChargePowerKW = reportedChargePowerKW
        self.reportedChargeVoltageV = reportedChargeVoltageV
        self.reportedMinutesToFull = reportedMinutesToFull
        self.odometerKm = odometerKm
        self.twelveVoltBatteryV = twelveVoltBatteryV
        self.osVersion = osVersion
        self.plateNumber = plateNumber
        self.hasConfirmedLocation = hasConfirmedLocation
        self.hasConfirmedLockStatus = hasConfirmedLockStatus
        self.hasConfirmedExteriorTemp = hasConfirmedExteriorTemp
        self.isFreshTelemetry = isFreshTelemetry
    }

    public static let defaultMock = VehicleState()

    /// Neutral baseline used when parsing live EU TSP payloads so absent fields never
    /// inherit fabricated Stockholm demo coordinates or mock tire pressures.
    public static let emptyLiveBaseline = VehicleState(
        stateOfChargePercent: 0,
        chargeLimitPercent: 80,
        isLocked: true,
        isClimateActive: false,
        driverTempC: 21.0,
        passengerTempC: 21.0,
        rearTempC: 21.0,
        interiorTempC: 20.0,
        exteriorTempC: 10.0,
        pm25Micrograms: 0,
        isScheduledDepartureActive: false,
        scheduledDepartureSummary: "",
        location: VehicleLocation(locality: "", latitude: 0, longitude: 0),
        tirePressures: TirePressures(frontLeftBar: 0, frontRightBar: 0, rearLeftBar: 0, rearRightBar: 0),
        hasConfirmedLocation: false,
        hasConfirmedLockStatus: false,
        hasConfirmedExteriorTemp: false,
        isFreshTelemetry: false
    )

    // MARK: Derived Telemetry & Formatting

    public var estimatedRangeKm: Int {
        if let reportedRangeKm {
            return reportedRangeKm
        }
        return wltpEstimatedRangeKm
    }

    /// Official WLTP range scaled linearly to the current State of Charge (`543 km * SoC%`).
    public var wltpEstimatedRangeKm: Int {
        Int((Double(stateOfChargePercent) / 100.0 * Double(specs.wltpRangeKm)).rounded())
    }

    public var formattedDriverTemp: String {
        String(format: "%.1f", driverTempC)
    }

    public var formattedPassengerTemp: String {
        String(format: "%.1f", passengerTempC)
    }

    public var formattedRearTemp: String {
        String(format: "%.1f", rearTempC)
    }

    public var isClimateHeatingMist: Bool {
        driverTempC >= 19.0
    }

    public var liveChargePowerKW: Double {
        guard isCharging else { return 0.0 }
        if let reportedChargePowerKW, reportedChargePowerKW > 0 {
            return reportedChargePowerKW
        }
        switch chargeMode {
        case .ac22kW: return 22.0
        case .dc420kW: return 362.0
        }
    }

    public var liveChargePowerLabel: String {
        guard isCharging else { return "0.0 kW" }
        if let reportedChargePowerKW, reportedChargePowerKW > 0 {
            return reportedChargePowerKW >= 100
                ? "\(Int(reportedChargePowerKW.rounded())) kW"
                : String(format: "%.1f kW", reportedChargePowerKW)
        }
        switch chargeMode {
        case .ac22kW: return "22.0 kW"
        case .dc420kW: return "362 kW"
        }
    }

    public var liveChargeVoltageLabel: String {
        if !isCharging {
            switch chargeMode {
            case .ac22kW: return "400 V"
            case .dc420kW: return "800 V"
            }
        }
        if let v = reportedChargeVoltageV, v > 0 {
            let suffix = chargeMode == .dc420kW ? " DC" : " 3P"
            return "\(Int(v.rounded())) V\(suffix)"
        }
        switch chargeMode {
        case .ac22kW: return "400 V 3P"
        case .dc420kW: return "812 V DC"
        }
    }

    public var estimatedMinutesToLimit: Int? {
        guard isCharging else { return nil }
        if let reportedMinutesToFull, reportedMinutesToFull >= 0, reportedMinutesToFull < 2047 {
            return reportedMinutesToFull
        }
        let kwhNeeded = max(0, Double(chargeLimitPercent - stateOfChargePercent) / 100.0 * specs.usableBatteryKWh)
        guard kwhNeeded > 0 else { return 0 }
        let fallbackPowerKW = chargeMode == .dc420kW ? 280.0 : 22.0
        let effectivePowerKW = (reportedChargePowerKW ?? 0) > 0.5 ? reportedChargePowerKW! : fallbackPowerKW
        let rawMinutes = Int((kwhNeeded / effectivePowerKW * 60.0).rounded())
        return chargeMode == .dc420kW ? max(2, rawMinutes) : max(5, rawMinutes)
    }

    public var estimatedTimeToLimitLabel: String {
        guard let mins = estimatedMinutesToLimit else { return "--" }
        return "\(mins) min"
    }

    public var chargingState: ChargingConnectionState {
        if isCharging {
            return .charging
        }
        if isPluggedIn {
            if stateOfChargePercent >= chargeLimitPercent {
                return .completed
            }
            return .connectedPaused
        }
        return .unplugged
    }

    public var homeStatusSubtitle: String {
        switch chargingState {
        case .charging:
            if let power = reportedChargePowerKW, power > 0.1 {
                return "Charging · \(liveChargePowerLabel)"
            }
            return chargeMode == .dc420kW ? "Fast Charging · DC" : "Charging · AC"
        case .connectedPaused:
            return "Cable Connected · Charging Stopped"
        case .completed:
            return "Cable Connected · Target Reached"
        case .unplugged:
            if isChargePortOpen {
                return isLocked ? "Port Open · Locked" : "Port Open · Unlocked"
            }
            return isLocked ? "Parked · Locked" : "Parked · Unlocked"
        }
    }

    public var climateNavSubtitle: String {
        if isClimateActive {
            return "Active · \(formattedDriverTemp)°C"
        }
        return "\(formattedDriverTemp)°C · Cabin \(Int(interiorTempC.rounded()))°C"
    }

    public var chargingNavSubtitle: String {
        switch chargingState {
        case .charging:
            return "Charging · \(liveChargePowerLabel) · Limit \(chargeLimitPercent)%"
        case .connectedPaused:
            return "Cable Connected · Stopped · Limit \(chargeLimitPercent)%"
        case .completed:
            return "Target Reached (\(chargeLimitPercent)%) · Connected"
        case .unplugged:
            if isChargePortOpen {
                return "Port Open · Limit \(chargeLimitPercent)%"
            }
            return "Limit \(chargeLimitPercent)% · Unplugged"
        }
    }
}

// MARK: - Commands, Receipts & Notifications

public enum VehicleCommand: Equatable, Sendable {
    case setLocked(Bool)
    case setClimate(Bool)
    case setTargetTemperature(celsius: Double)
    case setSeatComfort(zone: SeatZone, state: SeatComfortState)
    case setSteeringWheelHeat(level: Int)
    case setDefrost(Bool)
    case setPanoramicSunshade(closed: Bool)
    case setFrunk(open: Bool)
    case setTailgate(open: Bool)
    case setChargePort(open: Bool)
    case setCharging(active: Bool)
    case setChargeLimit(percent: Int)
    case setChargingPlan(ChargingSchedulePlan)
    case setTravelPlan(TravelSchedulePlan)
    case setWindowsVented(Bool)
    case flashMatrixLEDs
    case setSentry(armed: Bool)
    case setBatteryPreconditioning(Bool)
}

public struct CommandReceipt: Equatable, Codable, Sendable {
    public let commandId: String
    public let acceptedAt: Date
    public let message: String

    public init(
        commandId: String = UUID().uuidString,
        acceptedAt: Date = Date(),
        message: String
    ) {
        self.commandId = commandId
        self.acceptedAt = acceptedAt
        self.message = message
    }
}

public struct ToastNotification: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let message: String

    public init(id: UUID = UUID(), message: String) {
        self.id = id
        self.message = message
    }
}
