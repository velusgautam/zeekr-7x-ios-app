import CoreLocation
import Foundation
#if canImport(WeatherKit)
import WeatherKit
#endif

// MARK: - Atmosphere Kind

public enum VehicleAtmosphereKind: String, CaseIterable, Equatable, Codable, Sendable {
    case clearDay
    case clearNight
    case cloudy
    case rain
    case storm
    case snow
    case fog
    case wind

    public var displayName: String {
        switch self {
        case .clearDay: "Clear"
        case .clearNight: "Clear Night"
        case .cloudy: "Cloudy"
        case .rain: "Rain"
        case .storm: "Storm"
        case .snow: "Snow"
        case .fog: "Fog"
        case .wind: "Windy"
        }
    }

    public var defaultSymbolName: String {
        switch self {
        case .clearDay: "sun.max.fill"
        case .clearNight: "moon.stars.fill"
        case .cloudy: "cloud.fill"
        case .rain: "cloud.rain.fill"
        case .storm: "cloud.bolt.rain.fill"
        case .snow: "snowflake"
        case .fog: "cloud.fog.fill"
        case .wind: "wind"
        }
    }
}

// MARK: - Weather Snapshot & Attribution

public struct VehicleWeatherSnapshot: Equatable, Sendable {
    public let conditionKind: VehicleAtmosphereKind
    public let conditionDescription: String
    public let symbolName: String
    public let temperatureC: Double
    public let isDaylight: Bool
    public let fetchedAt: Date
    public let latitude: Double
    public let longitude: Double

    public init(
        conditionKind: VehicleAtmosphereKind,
        conditionDescription: String,
        symbolName: String,
        temperatureC: Double,
        isDaylight: Bool,
        fetchedAt: Date = Date(),
        latitude: Double,
        longitude: Double
    ) {
        self.conditionKind = conditionKind
        self.conditionDescription = conditionDescription
        self.symbolName = symbolName
        self.temperatureC = temperatureC
        self.isDaylight = isDaylight
        self.fetchedAt = fetchedAt
        self.latitude = latitude
        self.longitude = longitude
    }
}

public struct WeatherAttributionInfo: Equatable, Sendable {
    public let legalPageURL: URL
    public let combinedMarkLightURL: URL?
    public let combinedMarkDarkURL: URL?

    public static let fallbackLegalURL = URL(string: "https://weatherkit.apple.com/legal-attribution.html")!

    public init(
        legalPageURL: URL,
        combinedMarkLightURL: URL? = nil,
        combinedMarkDarkURL: URL? = nil
    ) {
        self.legalPageURL = legalPageURL
        self.combinedMarkLightURL = combinedMarkLightURL
        self.combinedMarkDarkURL = combinedMarkDarkURL
    }
}

// MARK: - Mapping & Refresh Policy

public enum VehicleWeatherMapper {
    #if canImport(WeatherKit)
    public static func atmosphereKind(for condition: WeatherCondition, isDaylight: Bool) -> VehicleAtmosphereKind {
        switch condition {
        case .snow, .flurries, .heavySnow, .blizzard, .blowingSnow,
             .sleet, .freezingDrizzle, .freezingRain, .wintryMix, .hail, .frigid, .sunFlurries:
            return .snow
        case .thunderstorms, .isolatedThunderstorms, .scatteredThunderstorms,
             .strongStorms, .tropicalStorm, .hurricane:
            return .storm
        case .drizzle, .rain, .heavyRain, .sunShowers:
            return .rain
        case .foggy, .haze, .smoky:
            return .fog
        case .breezy, .windy, .blowingDust:
            return .wind
        case .cloudy, .mostlyCloudy, .partlyCloudy:
            return .cloudy
        case .clear, .mostlyClear, .hot:
            return isDaylight ? .clearDay : .clearNight
        @unknown default:
            return isDaylight ? .clearDay : .clearNight
        }
    }
    #endif

    public static func fallbackAtmosphereKind(
        for season: NordicSeason,
        date: Date = Date(),
        calendar: Calendar = .current
    ) -> VehicleAtmosphereKind {
        switch season {
        case .winter:
            return .snow
        case .autumn:
            return .wind
        case .spring, .summer:
            let hour = calendar.component(.hour, from: date)
            return (6..<21).contains(hour) ? .clearDay : .clearNight
        }
    }

    public static func shouldRefresh(
        lastFetchedAt: Date?,
        lastLatitude: Double?,
        lastLongitude: Double?,
        currentLatitude: Double,
        currentLongitude: Double,
        now: Date = Date(),
        ttlSeconds: TimeInterval = 15 * 60,
        minDistanceMeters: Double = 1000
    ) -> Bool {
        guard VehicleAutomationPolicy.isValidCoordinate(latitude: currentLatitude, longitude: currentLongitude) else {
            return false
        }
        guard let lastFetchedAt else {
            return true
        }
        if now.timeIntervalSince(lastFetchedAt) >= ttlSeconds {
            return true
        }
        guard let lastLatitude,
              let lastLongitude,
              VehicleAutomationPolicy.isValidCoordinate(latitude: lastLatitude, longitude: lastLongitude)
        else {
            return true
        }
        let previous = CLLocation(latitude: lastLatitude, longitude: lastLongitude)
        let current = CLLocation(latitude: currentLatitude, longitude: currentLongitude)
        return previous.distance(from: current) >= minDistanceMeters
    }
}

// MARK: - Provider Protocol & Apple WeatherKit Implementation

public protocol VehicleWeatherProviding: Sendable {
    func fetchCurrentWeather(
        latitude: Double,
        longitude: Double
    ) async throws -> (snapshot: VehicleWeatherSnapshot, attribution: WeatherAttributionInfo)
}

public struct AppleWeatherKitProvider: VehicleWeatherProviding {
    public init() {}

    public func fetchCurrentWeather(
        latitude: Double,
        longitude: Double
    ) async throws -> (snapshot: VehicleWeatherSnapshot, attribution: WeatherAttributionInfo) {
        #if canImport(WeatherKit)
        let location = CLLocation(latitude: latitude, longitude: longitude)
        async let currentWeatherTask = WeatherService.shared.weather(for: location, including: .current)
        async let attributionTask = WeatherService.shared.attribution
        let (current, attribution) = try await (currentWeatherTask, attributionTask)

        let snapshot = VehicleWeatherSnapshot(
            conditionKind: VehicleWeatherMapper.atmosphereKind(
                for: current.condition,
                isDaylight: current.isDaylight
            ),
            conditionDescription: current.condition.description,
            symbolName: current.symbolName,
            temperatureC: current.temperature.converted(to: .celsius).value,
            isDaylight: current.isDaylight,
            fetchedAt: Date(),
            latitude: latitude,
            longitude: longitude
        )
        let attributionInfo = WeatherAttributionInfo(
            legalPageURL: attribution.legalPageURL,
            combinedMarkLightURL: attribution.combinedMarkLightURL,
            combinedMarkDarkURL: attribution.combinedMarkDarkURL
        )
        return (snapshot, attributionInfo)
        #else
        throw CancellationError()
        #endif
    }
}
