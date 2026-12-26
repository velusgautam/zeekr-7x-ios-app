import CoreLocation
import Foundation
import MapKit
import Observation
import UserNotifications

// MARK: - Trusted Zones

/// A geofenced "trusted area" (Home, Office, ...) where Sentry Mode is never auto-armed.
public struct TrustedZone: Codable, Equatable, Identifiable, Sendable {
    public static let defaultRadiusMeters: Double = 150
    public static let radiusRange: ClosedRange<Double> = 50...500

    public var id: UUID
    public var name: String
    public var latitude: Double
    public var longitude: Double
    public var radiusMeters: Double
    public var address: String?

    public init(
        id: UUID = UUID(),
        name: String,
        latitude: Double,
        longitude: Double,
        radiusMeters: Double = TrustedZone.defaultRadiusMeters,
        address: String? = nil
    ) {
        self.id = id
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.radiusMeters = min(Self.radiusRange.upperBound, max(Self.radiusRange.lowerBound, radiusMeters))
        let trimmedAddress = address?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.address = (trimmedAddress?.isEmpty == false) ? trimmedAddress : nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, latitude, longitude, radiusMeters, address
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let lat = try container.decode(Double.self, forKey: .latitude)
        let lon = try container.decode(Double.self, forKey: .longitude)
        guard VehicleAutomationPolicy.isValidCoordinate(latitude: lat, longitude: lon) else {
            throw DecodingError.dataCorruptedError(
                forKey: .latitude,
                in: container,
                debugDescription: "Invalid trusted zone coordinates"
            )
        }
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.name = try container.decodeIfPresent(String.self, forKey: .name) ?? "Trusted Zone"
        self.latitude = lat
        self.longitude = lon
        let rawRadius = try container.decodeIfPresent(Double.self, forKey: .radiusMeters) ?? Self.defaultRadiusMeters
        self.radiusMeters = min(Self.radiusRange.upperBound, max(Self.radiusRange.lowerBound, rawRadius))
        let decodedAddress = try container.decodeIfPresent(String.self, forKey: .address)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.address = (decodedAddress?.isEmpty == false) ? decodedAddress : nil
    }

    public func distanceMeters(toLatitude lat: Double, longitude lon: Double) -> Double {
        CLLocation(latitude: latitude, longitude: longitude)
            .distance(from: CLLocation(latitude: lat, longitude: lon))
    }

    public func contains(latitude lat: Double, longitude lon: Double) -> Bool {
        guard VehicleAutomationPolicy.isValidCoordinate(latitude: lat, longitude: lon),
              VehicleAutomationPolicy.isValidCoordinate(latitude: latitude, longitude: longitude) else {
            return false
        }
        return distanceMeters(toLatitude: lat, longitude: lon) <= radiusMeters
    }
}

// MARK: - Automation Settings

/// User-configurable automations, persisted via `ProtectedLocalStore` (backup-excluded protected file).
public struct AutomationSettings: Codable, Equatable, Sendable {
    public var autoSentryEnabled: Bool
    public var trustedZones: [TrustedZone]
    public var autoBatteryPreconditioningEnabled: Bool
    public var batteryPreconditioningThresholdC: Double
    public var notificationsEnabled: Bool
    public var requireDeviceAuthForSensitiveActions: Bool

    public init(
        autoSentryEnabled: Bool = false,
        trustedZones: [TrustedZone] = [],
        autoBatteryPreconditioningEnabled: Bool = true,
        batteryPreconditioningThresholdC: Double = 5.0,
        notificationsEnabled: Bool = true,
        requireDeviceAuthForSensitiveActions: Bool = true
    ) {
        self.autoSentryEnabled = autoSentryEnabled
        self.trustedZones = trustedZones
        self.autoBatteryPreconditioningEnabled = autoBatteryPreconditioningEnabled
        self.batteryPreconditioningThresholdC = batteryPreconditioningThresholdC
        self.notificationsEnabled = notificationsEnabled
        self.requireDeviceAuthForSensitiveActions = requireDeviceAuthForSensitiveActions
    }

    private enum CodingKeys: String, CodingKey {
        case autoSentryEnabled
        case trustedZones
        case autoBatteryPreconditioningEnabled
        case batteryPreconditioningThresholdC
        case notificationsEnabled
        case requireDeviceAuthForSensitiveActions
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.autoSentryEnabled = try container.decodeIfPresent(Bool.self, forKey: .autoSentryEnabled) ?? false
        self.trustedZones = try container.decodeIfPresent([TrustedZone].self, forKey: .trustedZones) ?? []
        self.autoBatteryPreconditioningEnabled = try container.decodeIfPresent(Bool.self, forKey: .autoBatteryPreconditioningEnabled) ?? true
        self.batteryPreconditioningThresholdC = try container.decodeIfPresent(Double.self, forKey: .batteryPreconditioningThresholdC) ?? 5.0
        self.notificationsEnabled = try container.decodeIfPresent(Bool.self, forKey: .notificationsEnabled) ?? true
        self.requireDeviceAuthForSensitiveActions = try container.decodeIfPresent(Bool.self, forKey: .requireDeviceAuthForSensitiveActions) ?? true
    }

    static let storageKey = "zeekr7x.automationSettings"

    public static func load(from defaults: UserDefaults = .standard) -> AutomationSettings {
        guard let data = ProtectedLocalStore.loadData(forKey: storageKey, defaults: defaults),
              let decoded = try? JSONDecoder().decode(AutomationSettings.self, from: data)
        else {
            return AutomationSettings()
        }
        return decoded
    }

    public func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            ProtectedLocalStore.saveData(data, forKey: Self.storageKey, defaults: defaults)
        }
    }
}

// MARK: - Lock Episodes

/// Bookkeeping for one "parked and locked" episode so Sentry is auto-armed at most once per
/// parking (a manual disarm is then respected until the car is unlocked or moved).
/// Stored with SHA-256-hashed VIN keys in `ProtectedLocalStore` to protect VIN/GPS privacy.
public struct SentryLockEpisode: Codable, Equatable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public var odometerKm: Int?
    public var handledAt: Date

    public init(
        latitude: Double,
        longitude: Double,
        odometerKm: Int? = nil,
        handledAt: Date = Date()
    ) {
        self.latitude = latitude
        self.longitude = longitude
        self.odometerKm = odometerKm
        self.handledAt = handledAt
    }

    static let storageKey = "zeekr7x.sentryLockEpisode"
    static let storageByVINKey = "zeekr7x.sentryLockEpisodesByVIN"

    private static func storageKeyForVIN(_ vin: String) -> String {
        ProtectedLocalStore.hashedVINKey(for: vin)
    }

    public static func load(forVIN vin: String, from defaults: UserDefaults = .standard) -> SentryLockEpisode? {
        let hashedKey = storageKeyForVIN(vin)
        let rawUpper = vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !hashedKey.isEmpty else { return nil }
        return ProtectedLocalStore.withLock {
            guard let data = ProtectedLocalStore.loadData(forKey: storageByVINKey, defaults: defaults),
                  let map = try? JSONDecoder().decode([String: SentryLockEpisode].self, from: data)
            else {
                return nil
            }
            if let episode = map[hashedKey] {
                return episode
            }
            // One-time read support for legacy raw-VIN entries.
            return map[rawUpper]
        }
    }

    public static func save(_ episode: SentryLockEpisode?, forVIN vin: String, to defaults: UserDefaults = .standard) {
        let hashedKey = storageKeyForVIN(vin)
        let rawUpper = vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !hashedKey.isEmpty else { return }

        ProtectedLocalStore.withLock {
            var map: [String: SentryLockEpisode] = [:]
            if let data = ProtectedLocalStore.loadData(forKey: storageByVINKey, defaults: defaults),
               let decoded = try? JSONDecoder().decode([String: SentryLockEpisode].self, from: data) {
                map = decoded
            }
            // Migrate away legacy plaintext raw-VIN key if present.
            if rawUpper != hashedKey {
                map.removeValue(forKey: rawUpper)
            }
            if let episode {
                map[hashedKey] = episode
            } else {
                map.removeValue(forKey: hashedKey)
            }
            if map.isEmpty {
                ProtectedLocalStore.removeData(forKey: storageByVINKey, defaults: defaults)
            } else if let encoded = try? JSONEncoder().encode(map) {
                ProtectedLocalStore.saveData(encoded, forKey: storageByVINKey, defaults: defaults)
            }
        }
    }

    public static func clearAll(from defaults: UserDefaults = .standard) {
        ProtectedLocalStore.removeData(forKey: storageByVINKey, defaults: defaults)
        ProtectedLocalStore.removeData(forKey: storageKey, defaults: defaults)
    }
}

// MARK: - Policy

public enum AutoSentryDecision: Equatable, Sendable {
    case arm
    case skipDisabled
    case skipLockStatusUnavailable
    case skipUnlocked
    case skipAlreadyArmed
    case skipAlreadyHandled
    case skipLocationUnavailable
    case skipInsideTrustedZone(name: String)

    public var consumesEpisode: Bool {
        switch self {
        case .arm, .skipAlreadyArmed, .skipInsideTrustedZone:
            return true
        case .skipDisabled, .skipLockStatusUnavailable, .skipUnlocked, .skipAlreadyHandled, .skipLocationUnavailable:
            return false
        }
    }
}

/// Pure decision logic for vehicle automations (unit-testable, no side effects).
public enum VehicleAutomationPolicy {
    public static let newEpisodeDistanceMeters: Double = 200
    public static let episodeTTLSeconds: TimeInterval = 12 * 3600

    public static func isValidCoordinate(latitude: Double, longitude: Double) -> Bool {
        guard latitude.isFinite, longitude.isFinite else { return false }
        guard abs(latitude) <= 90, abs(longitude) <= 180 else { return false }
        return !(abs(latitude) < 0.0001 && abs(longitude) < 0.0001)
    }

    public static func enclosingZone(
        latitude: Double,
        longitude: Double,
        zones: [TrustedZone]
    ) -> TrustedZone? {
        zones.first { $0.contains(latitude: latitude, longitude: longitude) }
    }

    public static func isNewLockEpisode(
        state: VehicleState,
        previous: SentryLockEpisode?,
        now: Date = Date()
    ) -> Bool {
        guard let previous else { return true }
        if abs(now.timeIntervalSince(previous.handledAt)) > episodeTTLSeconds {
            return true
        }
        if let prevOdo = previous.odometerKm, let currOdo = state.odometerKm, currOdo != prevOdo {
            return true
        }
        let moved = CLLocation(latitude: previous.latitude, longitude: previous.longitude)
            .distance(from: CLLocation(latitude: state.location.latitude, longitude: state.location.longitude))
        return moved > newEpisodeDistanceMeters
    }

    public static func evaluateAutoSentry(
        state: VehicleState,
        settings: AutomationSettings,
        previousEpisode: SentryLockEpisode?,
        hasFreshTelemetry: Bool,
        now: Date = Date()
    ) -> AutoSentryDecision {
        guard settings.autoSentryEnabled else { return .skipDisabled }
        guard state.hasConfirmedLockStatus else { return .skipLockStatusUnavailable }
        guard state.isLocked else { return .skipUnlocked }
        guard hasFreshTelemetry,
              state.isFreshTelemetry,
              state.hasConfirmedLocation,
              isValidCoordinate(latitude: state.location.latitude, longitude: state.location.longitude)
        else {
            return .skipLocationUnavailable
        }
        guard isNewLockEpisode(state: state, previous: previousEpisode, now: now) else { return .skipAlreadyHandled }
        if state.isSentryArmed { return .skipAlreadyArmed }
        if let zone = enclosingZone(
            latitude: state.location.latitude,
            longitude: state.location.longitude,
            zones: settings.trustedZones
        ) {
            return .skipInsideTrustedZone(name: zone.name)
        }
        return .arm
    }

    public static func shouldAutoPreconditionBattery(
        state: VehicleState,
        settings: AutomationSettings,
        hasFreshTelemetry: Bool
    ) -> Bool {
        guard settings.autoBatteryPreconditioningEnabled,
              hasFreshTelemetry,
              state.isFreshTelemetry,
              state.hasConfirmedExteriorTemp
        else { return false }
        guard !state.isBatteryPreconditioningActive else { return false }
        return state.exteriorTempC < settings.batteryPreconditioningThresholdC
    }
}

// MARK: - Local Notifications

public protocol AutomationNotifying: Sendable {
    func postAsync(title: String, lines: [String], identifier: String) async
}

/// Posts local notifications that summarise what an automation switched on.
public final class AutomationNotifier: NSObject, UNUserNotificationCenterDelegate, AutomationNotifying, @unchecked Sendable {
    public static let shared = AutomationNotifier()

    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
    }

    public func activate() {
        center?.delegate = self
    }

    @discardableResult
    public func requestAuthorizationIfNeeded() async -> Bool {
        guard let center else { return false }
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional:
            return true
        #if os(iOS)
        case .ephemeral:
            return true
        #endif
        case .denied:
            return false
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        @unknown default:
            return false
        }
    }

    public func postAsync(title: String, lines: [String], identifier: String) async {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = lines.joined(separator: "\n")
        content.sound = .default
        content.threadIdentifier = "zeekr7x.automation"
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        try? await center.add(request)
    }

    public func post(title: String, lines: [String], identifier: String) {
        Task {
            await self.postAsync(title: title, lines: lines, identifier: identifier)
        }
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }
}

// MARK: - Tire Pressure Unit

public enum TirePressureUnit: String, CaseIterable, Sendable {
    case bar
    case psi

    public static let barToPSI: Double = 14.503773773

    public var toggled: TirePressureUnit {
        self == .bar ? .psi : .bar
    }

    public var label: String {
        rawValue
    }

    public func formattedValue(fromBar bar: Double) -> String {
        switch self {
        case .bar:
            return String(format: "%.1f bar", bar)
        case .psi:
            return String(format: "%.1f psi", bar * Self.barToPSI)
        }
    }
}

// MARK: - Reverse Geocoding

public enum VehicleLocationResolver {
    public static func coordinateCacheKey(latitude: Double, longitude: Double) -> String {
        String(format: "%.4f,%.4f", latitude, longitude)
    }

    public static func formatAddressParts(
        thoroughfare: String?,
        subThoroughfare: String?,
        subLocality: String?,
        locality: String?,
        administrativeArea: String?,
        country: String?
    ) -> String? {
        let street = thoroughfare?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let number = subThoroughfare?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let streetLine: String
        if !street.isEmpty && !number.isEmpty {
            streetLine = "\(street) \(number)"
        } else if !street.isEmpty {
            streetLine = street
        } else {
            streetLine = ""
        }

        var areaParts: [String] = []
        for candidate in [subLocality, locality] {
            let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !trimmed.isEmpty else { continue }
            if !areaParts.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                areaParts.append(trimmed)
            }
        }
        if areaParts.isEmpty {
            for candidate in [administrativeArea, country] {
                let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !trimmed.isEmpty else { continue }
                if !areaParts.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                    areaParts.append(trimmed)
                }
            }
        }

        var components: [String] = []
        if !streetLine.isEmpty {
            components.append(streetLine)
        }
        components.append(contentsOf: areaParts)
        guard !components.isEmpty else { return nil }
        return components.joined(separator: ", ")
    }

    public static func reverseGeocode(latitude: Double, longitude: Double) async -> String? {
        guard VehicleAutomationPolicy.isValidCoordinate(latitude: latitude, longitude: longitude),
              !Task.isCancelled else {
            return nil
        }
        let location = CLLocation(latitude: latitude, longitude: longitude)
        let geocoder = CLGeocoder()
        let placemarks: [CLPlacemark]? = await withTaskCancellationHandler {
            try? await geocoder.reverseGeocodeLocation(location)
        } onCancel: {
            geocoder.cancelGeocode()
        }
        guard !Task.isCancelled, let placemark = placemarks?.first else {
            return nil
        }
        if let formatted = formatAddressParts(
            thoroughfare: placemark.thoroughfare,
            subThoroughfare: placemark.subThoroughfare,
            subLocality: placemark.subLocality,
            locality: placemark.locality,
            administrativeArea: placemark.administrativeArea,
            country: placemark.country
        ) {
            return formatted
        }
        let fallbackName = placemark.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return fallbackName.isEmpty ? nil : fallbackName
    }
}

// MARK: - Address Autocomplete (MapKit)

@MainActor
@Observable
public final class AddressSearchCompleter: NSObject, MKLocalSearchCompleterDelegate {
    public var query: String = "" {
        didSet {
            searchGeneration &+= 1
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                isSearching = false
                results = []
                lastError = nil
                completer.cancel()
            } else {
                isSearching = true
                lastError = nil
                completer.queryFragment = trimmed
            }
        }
    }

    public private(set) var results: [MKLocalSearchCompletion] = []
    public private(set) var isSearching: Bool = false
    public private(set) var lastError: String?

    private let completer: MKLocalSearchCompleter
    private var searchGeneration: UInt64 = 0
    private var activeSearch: MKLocalSearch?

    public override init() {
        let completer = MKLocalSearchCompleter()
        completer.resultTypes = [.address, .pointOfInterest]
        self.completer = completer
        super.init()
        self.completer.delegate = self
    }

    public func clear() {
        activeSearch?.cancel()
        activeSearch = nil
        query = ""
        results = []
        isSearching = false
        lastError = nil
        completer.cancel()
    }

    public func resolve(_ completion: MKLocalSearchCompletion) async -> (address: String, latitude: Double, longitude: Double)? {
        activeSearch?.cancel()
        let request = MKLocalSearch.Request(completion: completion)
        let search = MKLocalSearch(request: request)
        activeSearch = search
        defer {
            if activeSearch === search {
                activeSearch = nil
            }
        }
        guard let response = try? await search.start(),
              !Task.isCancelled,
              let item = response.mapItems.first
        else {
            return nil
        }
        let coordinate = item.placemark.coordinate
        guard VehicleAutomationPolicy.isValidCoordinate(latitude: coordinate.latitude, longitude: coordinate.longitude) else {
            return nil
        }
        let summary = [completion.title, completion.subtitle]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
        let fallback = item.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (
            address: summary.isEmpty ? fallback : summary,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
    }

    nonisolated public func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let snapshot = Array(completer.results.prefix(5))
        let completedFragment = completer.queryFragment.trimmingCharacters(in: .whitespacesAndNewlines)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let currentQuery = self.query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !currentQuery.isEmpty, completedFragment == currentQuery else {
                return
            }
            self.results = snapshot
            self.lastError = nil
            self.isSearching = false
        }
    }

    nonisolated public func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        let message = error.localizedDescription
        let failedFragment = completer.queryFragment.trimmingCharacters(in: .whitespacesAndNewlines)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let currentQuery = self.query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !currentQuery.isEmpty, failedFragment == currentQuery else {
                return
            }
            self.isSearching = false
            self.lastError = message
        }
    }
}
