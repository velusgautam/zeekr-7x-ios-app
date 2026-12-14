import Foundation

// MARK: - Home Assistant Entity Snapshot

/// Compact representation of a Home Assistant entity state returned by `GET /api/states`.
public struct HAEntitySnapshot: Identifiable, Equatable, Codable, Sendable {
    public var id: String { entityId }
    public let entityId: String
    public let state: String
    public let friendlyName: String
    public let unitOfMeasurement: String?

    public init(
        entityId: String,
        state: String,
        friendlyName: String,
        unitOfMeasurement: String? = nil
    ) {
        self.entityId = entityId
        self.state = state
        self.friendlyName = friendlyName
        self.unitOfMeasurement = unitOfMeasurement
    }
}

// MARK: - Home Assistant REST API Client

/// Native Home Assistant REST API client implementing `ZeekrAPIClientProtocol`.
///
/// Authenticates via a Long-Lived Access Token (`Authorization: Bearer <token>`) and maps
/// standard Home Assistant entities matching `entityPrefix` (or `"zeekr"`) into `VehicleState`
/// telemetry and `/api/services/<domain>/<service>` telematics actions.
public actor HomeAssistantAPIClient: ZeekrAPIClientProtocol {
    public let baseURL: URL
    public let entityPrefix: String

    private let token: String
    private let urlSession: URLSession
    private let requestTimeout: TimeInterval
    private let onDiagnostic: (@Sendable (APIDiagnosticEntry) -> Void)?

    private var lastKnownState: VehicleState
    private var cachedRawEntities: [RawHAEntity] = []

    private static let maxPreviewCharacters = 1_200
    private static let fallbackDisplayDomains: Set<String> = [
        "sensor",
        "binary_sensor",
        "lock",
        "climate",
        "switch",
        "number",
        "button",
        "device_tracker",
        "cover",
        "light"
    ]

    public init(
        baseURL: URL,
        token: String,
        entityPrefix: String = "zeekr_7x",
        fallbackState: VehicleState = .defaultMock,
        urlSession: URLSession = .shared,
        onDiagnostic: (@Sendable (APIDiagnosticEntry) -> Void)? = nil
    ) {
        self.baseURL = baseURL
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedPrefix = entityPrefix
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "_")
            .trimmingCharacters(in: CharacterSet(charactersIn: "._"))
        self.entityPrefix = normalizedPrefix.isEmpty ? "zeekr_7x" : normalizedPrefix
        self.lastKnownState = fallbackState
        self.urlSession = urlSession
        self.requestTimeout = 15
        self.onDiagnostic = onDiagnostic
    }

    // MARK: - Home Assistant Direct API

    /// Verifies Home Assistant connectivity and Bearer token validity via `GET /api/`.
    public func verifyConnection() async throws -> String {
        let data = try await performRequest(method: "GET", path: "/api/")
        if
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let message = object["message"] as? String,
            !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return message
        }
        let rawText = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return rawText.isEmpty ? "API running." : rawText
    }

    /// Fetches Home Assistant entities via `GET /api/states`.
    ///
    /// Returns entities matching `entityPrefix` or `"zeekr"` (case-insensitive). If none match yet,
    /// returns up to 15 non-internal entities (`sensor.`, `lock.`, `climate.`, `switch.`,
    /// `device_tracker.`, etc.) so live server state is immediately visible.
    public func fetchMatchingEntities() async throws -> [HAEntitySnapshot] {
        let rawEntities = try await fetchAllRawEntities()
        return selectEntitySnapshots(from: rawEntities)
    }

    /// Returns the most recently cached matching entity snapshots without issuing a new network request.
    public func cachedMatchingEntities() -> [HAEntitySnapshot] {
        selectEntitySnapshots(from: cachedRawEntities)
    }

    private func selectEntitySnapshots(from rawEntities: [RawHAEntity]) -> [HAEntitySnapshot] {
        let matched = rawEntities.filter { matchesVehicleEntity($0) }

        let selected: [RawHAEntity]
        if !matched.isEmpty {
            selected = matched.sorted { $0.entityId < $1.entityId }
        } else {
            let nonInternal = rawEntities
                .filter { Self.fallbackDisplayDomains.contains($0.domain) }
                .sorted { $0.entityId < $1.entityId }
            selected = Array(nonInternal.prefix(15))
        }

        return selected.map { $0.toSnapshot() }
    }

    // MARK: - ZeekrAPIClientProtocol

    public func authenticate(credentials: ZeekrCredentials) async throws -> ZeekrSession {
        _ = try await verifyConnection()
        return ZeekrSession(
            accessToken: token,
            refreshToken: "",
            userId: "home-assistant",
            expiresAt: Date().addingTimeInterval(60 * 60 * 24 * 365)
        )
    }

    public func refreshSession(_ session: ZeekrSession) async throws -> ZeekrSession {
        _ = try await verifyConnection()
        return ZeekrSession(
            accessToken: token,
            refreshToken: session.refreshToken,
            userId: session.userId.isEmpty ? "home-assistant" : session.userId,
            expiresAt: Date().addingTimeInterval(60 * 60 * 24 * 365)
        )
    }

    public func fetchVehicleList() async throws -> [DiscoveredVehicle] {
        _ = try await verifyConnection()
        let rawEntities = try await fetchAllRawEntities()
        let matchedCount = rawEntities.filter { matchesVehicleEntity($0) }.count
        let suffix = matchedCount == 1 ? "entity" : "entities"

        return [
            DiscoveredVehicle(
                vin: "HA-\(entityPrefix.uppercased())",
                modelName: "Home Assistant (\(matchedCount) \(suffix))",
                plateNumber: baseURL.host,
                series: "7X"
            )
        ]
    }

    public func fetchVehicleStatus(vin: String) async throws -> VehicleState {
        let rawEntities = try await fetchAllRawEntities()
        let matched = rawEntities.filter { matchesVehicleEntity($0) }

        var state = lastKnownState
        var hasDedicatedInteriorTemp = false

        for entity in matched {
            let lowerId = entity.entityId.lowercased()
            let objectId = entity.objectId
            let domain = entity.domain
            let rawState = entity.state.trimmingCharacters(in: .whitespacesAndNewlines)
            let isValidState = !Self.isUnavailableState(rawState)

            // Climate entity (HVAC state, target temperature, fallback interior temperature)
            if domain == "climate" {
                if let targetTemp = entity.doubleAttribute("temperature") {
                    let clamped = min(28.0, max(16.0, targetTemp))
                    state.driverTempC = clamped
                    state.passengerTempC = clamped
                }
                if !hasDedicatedInteriorTemp, let currentTemp = entity.doubleAttribute("current_temperature") {
                    state.interiorTempC = currentTemp
                }
                if isValidState {
                    let hvacAction = entity.stringAttribute("hvac_action")?.lowercased()
                    let modeLower = rawState.lowercased()
                    if modeLower == "off" {
                        state.isClimateActive = false
                    } else if let hvacAction, hvacAction == "heating" || hvacAction == "cooling" || hvacAction == "drying" || hvacAction == "fan" {
                        state.isClimateActive = true
                    } else {
                        state.isClimateActive = true
                    }
                }
                continue
            }

            // Lock entity
            if domain == "lock" {
                if isValidState {
                    let lower = rawState.lowercased()
                    if lower == "locked" || lower == "locking" {
                        state.isLocked = true
                    } else if lower == "unlocked" || lower == "unlocking" {
                        state.isLocked = false
                    }
                }
                continue
            }

            // Device tracker location entity
            if domain == "device_tracker" {
                if let lat = entity.doubleAttribute("latitude"), let lon = entity.doubleAttribute("longitude") {
                    let resolvedLocality: String
                    if let address = entity.stringAttribute("address"), !address.isEmpty {
                        resolvedLocality = address
                    } else if isValidState,
                              rawState.lowercased() != "not_home",
                              rawState.lowercased() != "away" {
                        resolvedLocality = rawState == "home" ? "Home" : rawState
                    } else if !entity.friendlyName.isEmpty {
                        resolvedLocality = entity.friendlyName
                    } else {
                        resolvedLocality = state.location.locality
                    }
                    state.location = VehicleLocation(
                        locality: resolvedLocality,
                        latitude: lat,
                        longitude: lon
                    )
                }
                continue
            }

            guard isValidState else { continue }

            // Battery SOC
            if containsAny(objectId, ["battery_level", "battery_soc", "state_of_charge"])
                || objectId.hasSuffix("_soc")
                || objectId == "soc"
            {
                if let value = Double(rawState) {
                    state.stateOfChargePercent = min(100, max(0, Int(value.rounded())))
                }
                continue
            }

            // Charge limit
            if containsAny(objectId, ["charge_limit", "charging_limit", "target_soc"]) {
                if let value = Double(rawState) {
                    state.chargeLimitPercent = min(100, max(50, Int(value.rounded())))
                }
                continue
            }

            // Interior temperature
            if containsAny(objectId, ["interior_temp", "cabin_temp", "inside_temp", "in_car_temp"]) {
                if let value = Double(rawState) {
                    state.interiorTempC = value
                    hasDedicatedInteriorTemp = true
                }
                continue
            }

            // Exterior temperature
            if containsAny(objectId, ["exterior_temp", "outside_temp", "ambient_temp"]) {
                if let value = Double(rawState) {
                    state.exteriorTempC = value
                }
                continue
            }

            // Cabin air quality PM2.5
            if containsAny(objectId, ["pm25", "pm2_5"]) {
                if let value = Double(rawState) {
                    state.pm25Micrograms = max(0, Int(value.rounded()))
                }
                continue
            }

            // Tire pressures (FL / FR / RL / RR)
            if let tireBar = parsePressureBar(rawState: rawState, unit: entity.unitOfMeasurement) {
                if containsAny(objectId, ["tire_pressure_fl", "tyre_pressure_fl", "front_left_tire_pressure", "front_left_tyre_pressure"]) {
                    state.tirePressures.frontLeftBar = tireBar
                    continue
                }
                if containsAny(objectId, ["tire_pressure_fr", "tyre_pressure_fr", "front_right_tire_pressure", "front_right_tyre_pressure"]) {
                    state.tirePressures.frontRightBar = tireBar
                    continue
                }
                if containsAny(objectId, ["tire_pressure_rl", "tyre_pressure_rl", "rear_left_tire_pressure", "rear_left_tyre_pressure"]) {
                    state.tirePressures.rearLeftBar = tireBar
                    continue
                }
                if containsAny(objectId, ["tire_pressure_rr", "tyre_pressure_rr", "rear_right_tire_pressure", "rear_right_tyre_pressure"]) {
                    state.tirePressures.rearRightBar = tireBar
                    continue
                }
            }

            // Charge port
            if containsAny(objectId, ["charge_port", "charging_port", "charge_flap"]) {
                if let isOpen = parseBooleanState(rawState) {
                    state.isChargePortOpen = isOpen
                }
                continue
            }

            // Charging status (binary_sensor / switch / sensor / input_boolean)
            if (domain == "binary_sensor" || domain == "switch" || domain == "sensor" || domain == "input_boolean")
                && containsAny(objectId, ["charging", "charger_status"])
                && !objectId.contains("limit")
                && !objectId.contains("port")
                && !objectId.contains("mode")
            {
                if let isCharging = parseBooleanState(rawState) {
                    state.isCharging = isCharging
                }
                continue
            }

            // Climate power & 3-zone target temps (input_boolean / input_number helpers)
            if (domain == "input_boolean" || domain == "switch")
                && (objectId.hasSuffix("_climate") || objectId == "climate")
            {
                if let active = parseBooleanState(rawState) {
                    state.isClimateActive = active
                }
                continue
            }
            if containsAny(objectId, ["driver_temp", "target_temp_driver"]), let temp = Double(rawState) {
                state.driverTempC = min(28.0, max(16.0, temp))
                continue
            }
            if containsAny(objectId, ["passenger_temp", "target_temp_passenger"]), let temp = Double(rawState) {
                state.passengerTempC = min(28.0, max(16.0, temp))
                continue
            }
            if containsAny(objectId, ["rear_temp", "target_temp_rear"]), let temp = Double(rawState) {
                state.rearTempC = min(28.0, max(16.0, temp))
                continue
            }

            // Suspension height & charge mode selects (select / input_select)
            if containsAny(objectId, ["suspension_height", "ride_height"]),
               let height = SuspensionHeight(rawValue: rawState.lowercased())
            {
                state.suspensionHeight = height
                continue
            }
            if containsAny(objectId, ["charge_mode", "charging_mode"]),
               let mode = ChargeMode(rawValue: rawState)
            {
                state.chargeMode = mode
                continue
            }

            // Doors
            if containsAny(objectId, ["front_left_door", "door_front_left", "door_fl"]) {
                if let isOpen = parseBooleanState(rawState) {
                    state.doors.frontLeft = isOpen
                }
                continue
            }
            if containsAny(objectId, ["front_right_door", "door_front_right", "door_fr"]) {
                if let isOpen = parseBooleanState(rawState) {
                    state.doors.frontRight = isOpen
                }
                continue
            }
            if containsAny(objectId, ["rear_left_door", "door_rear_left", "door_rl"]) {
                if let isOpen = parseBooleanState(rawState) {
                    state.doors.rearLeft = isOpen
                }
                continue
            }
            if containsAny(objectId, ["rear_right_door", "door_rear_right", "door_rr"]) {
                if let isOpen = parseBooleanState(rawState) {
                    state.doors.rearRight = isOpen
                }
                continue
            }

            // Frunk
            if containsAny(objectId, ["frunk", "front_trunk", "hood"]) {
                if let isOpen = parseBooleanState(rawState) {
                    state.isFrunkOpen = isOpen
                }
                continue
            }

            // Trunk / Tailgate
            if containsAny(objectId, ["tailgate", "trunk", "boot", "liftgate"]) && !objectId.contains("front_trunk") {
                if let isOpen = parseBooleanState(rawState) {
                    state.isTailgateOpen = isOpen
                }
                continue
            }

            // Sentry / Guard mode
            if containsAny(objectId, ["sentry", "guard_mode"]) {
                if let isArmed = parseBooleanState(rawState) {
                    state.isSentryArmed = isArmed
                }
                continue
            }

            // Defrost / Steering / V2L / Windows / Sunshade
            if objectId.contains("defrost"), let active = parseBooleanState(rawState) {
                state.isDefrostActive = active
                continue
            }
            if containsAny(objectId, ["steering_wheel_heat", "heated_steering"]), let active = parseBooleanState(rawState) {
                state.isSteeringWheelHeatActive = active
                continue
            }
            if containsAny(objectId, ["v2l", "vehicle_to_load"]), let active = parseBooleanState(rawState) {
                state.isV2LActive = active
                continue
            }
            if containsAny(objectId, ["windows_vent", "vent_windows"]), let vented = parseBooleanState(rawState) {
                state.isWindowsVented = vented
                continue
            }
            if objectId.contains("sunshade"),
               let closed = parseSunshadeClosedState(rawState: rawState, entity: entity) {
                state.isPanoramicSunshadeClosed = closed
                continue
            }
            if containsAny(objectId, ["rear_seats_heat", "rear_seat_heat"]), let active = parseBooleanState(rawState) {
                state.isRearSeatsHeated = active
                continue
            }
            if objectId.contains("massage"), let active = parseBooleanState(rawState) {
                state.isMassageActive = active
                continue
            }
            if containsAny(objectId, ["camp_pet", "camp_mode", "pet_mode"]), let active = parseBooleanState(rawState) {
                state.isCampPetModeActive = active
                continue
            }
            if objectId.contains("fragrance"), let active = parseBooleanState(rawState) {
                state.isFragranceActive = active
                continue
            }

            // Fallback lock sensor when lock entity is exposed as binary_sensor/sensor/input_boolean
            if lowerId.contains("door_lock"), let locked = parseLockState(rawState) {
                state.isLocked = locked
            }
        }

        lastKnownState = state
        return state
    }

    public func sendCommand(
        _ command: VehicleCommand,
        vin: String
    ) async throws -> (state: VehicleState, receipt: CommandReceipt) {
        if cachedRawEntities.isEmpty {
            _ = try await fetchAllRawEntities()
        }

        let plan = buildServicePlan(for: command)

        if let invocation = resolveServiceInvocation(for: plan, command: command) {
            var payload = invocation.parameters
            payload["entity_id"] = invocation.entityId

            let bodyData = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
            _ = try await performRequest(
                method: "POST",
                path: "/api/services/\(invocation.domain)/\(invocation.service)",
                body: bodyData
            )

            plan.mutateState(&lastKnownState)
            let refreshedState = (try? await fetchVehicleStatus(vin: vin)) ?? lastKnownState
            lastKnownState = refreshedState
            return (state: refreshedState, receipt: CommandReceipt(message: plan.toastMessage))
        }

        // Entity not yet configured in Home Assistant: log clear actionable diagnostic and update local preview state.
        let path = "/api/services/\(plan.domain)/\(plan.service)"
        let diagnostic = APIDiagnosticEntry(
            method: "POST",
            path: path,
            statusCode: nil,
            durationMs: 0,
            isSuccess: true,
            summary: "Local preview — expected entity \(plan.expectedEntityId) not found in Home Assistant",
            responsePreview: "No matching Home Assistant entity found for \(plan.expectedEntityId). Configure this entity in Home Assistant to forward '\(plan.domain).\(plan.service)' to your Zeekr 7X."
        )
        onDiagnostic?(diagnostic)

        plan.mutateState(&lastKnownState)
        return (
            state: lastKnownState,
            receipt: CommandReceipt(message: "\(plan.toastMessage) · Preview (add \(plan.expectedEntityId))")
        )
    }

    // MARK: - Service Command Mapping

    private struct ServiceCommandPlan {
        let domain: String
        let service: String
        let expectedEntityId: String
        let fallbackKeywords: [String]
        let extraParameters: [String: Any]
        let toastMessage: String
        let mutateState: (inout VehicleState) -> Void
    }

    private func buildServicePlan(for command: VehicleCommand) -> ServiceCommandPlan {
        let p = entityPrefix

        switch command {
        case .setLocked(let locked):
            return ServiceCommandPlan(
                domain: "lock",
                service: locked ? "lock" : "unlock",
                expectedEntityId: "lock.\(p)_door_lock",
                fallbackKeywords: ["door_lock", "lock"],
                extraParameters: [:],
                toastMessage: locked ? "Zeekr 7X Locked" : "Zeekr 7X Unlocked",
                mutateState: { $0.isLocked = locked }
            )

        case .setClimate(let active):
            return ServiceCommandPlan(
                domain: "climate",
                service: active ? "turn_on" : "turn_off",
                expectedEntityId: "climate.\(p)_climate",
                fallbackKeywords: ["climate", "hvac", "ac"],
                extraParameters: [:],
                toastMessage: active ? "Climate Preconditioning Active" : "Climate Off",
                mutateState: { $0.isClimateActive = active }
            )

        case .setTargetTemperature(let celsius):
            let clamped = min(28.0, max(16.0, (celsius * 10.0).rounded() / 10.0))
            let formatted = String(format: "%.1f", clamped)
            return ServiceCommandPlan(
                domain: "climate",
                service: "set_temperature",
                expectedEntityId: "climate.\(p)_climate",
                fallbackKeywords: ["climate", "hvac", "ac"],
                extraParameters: ["temperature": clamped],
                toastMessage: "Cabin Target \(formatted)°C",
                mutateState: { state in
                    state.driverTempC = clamped
                    state.passengerTempC = clamped
                    state.rearTempC = clamped
                }
            )

        case .setSeatComfort(let zone, let comfortState):
            let zoneSlug: String
            switch zone {
            case .driver: zoneSlug = "driver"
            case .passenger: zoneSlug = "passenger"
            case .rearLeft: zoneSlug = "rear_left"
            case .rearRight: zoneSlug = "rear_right"
            }
            return ServiceCommandPlan(
                domain: "select",
                service: "select_option",
                expectedEntityId: "select.\(p)_\(zoneSlug)_seat_comfort",
                fallbackKeywords: ["\(zoneSlug)_seat", "seat_comfort"],
                extraParameters: ["option": comfortState.displayLabel],
                toastMessage: "\(zone.displayName): \(comfortState.displayLabel)",
                mutateState: { state in
                    state.setSeatComfort(comfortState, for: zone)
                }
            )

        case .setSteeringWheelHeat(let level):
            let clamped = min(3, max(0, level))
            return ServiceCommandPlan(
                domain: "switch",
                service: clamped > 0 ? "turn_on" : "turn_off",
                expectedEntityId: "switch.\(p)_steering_wheel_heat",
                fallbackKeywords: ["steering_wheel_heat", "heated_steering"],
                extraParameters: [:],
                toastMessage: clamped > 0
                    ? "Steering Wheel Heat · Level \(clamped)"
                    : "Steering Wheel Heater Off",
                mutateState: { $0.steeringWheelHeatLevel = clamped }
            )

        case .setDefrost(let active):
            return ServiceCommandPlan(
                domain: "switch",
                service: active ? "turn_on" : "turn_off",
                expectedEntityId: "switch.\(p)_defrost",
                fallbackKeywords: ["defrost"],
                extraParameters: [:],
                toastMessage: active ? "Front & Mirror Defrost Active" : "Front & Mirror Defrost Off",
                mutateState: { $0.isDefrostActive = active }
            )

        case .setPanoramicSunshade(let closed):
            return ServiceCommandPlan(
                domain: "switch",
                service: closed ? "turn_on" : "turn_off",
                expectedEntityId: "switch.\(p)_sunshade",
                fallbackKeywords: ["sunshade"],
                extraParameters: [:],
                toastMessage: closed ? "Panoramic Sunshade Closing" : "Panoramic Sunshade Opening",
                mutateState: { $0.isPanoramicSunshadeClosed = closed }
            )

        case .setFrunk(let open):
            return ServiceCommandPlan(
                domain: "button",
                service: "press",
                expectedEntityId: "button.\(p)_frunk",
                fallbackKeywords: ["frunk", "front_trunk"],
                extraParameters: [:],
                toastMessage: open ? "42 L Frunk Unlatched" : "Frunk Closed",
                mutateState: { $0.isFrunkOpen = open }
            )

        case .setTailgate(let open):
            return ServiceCommandPlan(
                domain: "button",
                service: "press",
                expectedEntityId: "button.\(p)_tailgate",
                fallbackKeywords: ["tailgate", "trunk"],
                extraParameters: [:],
                toastMessage: open ? "539 L Power Tailgate Opening" : "Tailgate Closing",
                mutateState: { $0.isTailgateOpen = open }
            )

        case .setChargePort(let open):
            return ServiceCommandPlan(
                domain: "button",
                service: "press",
                expectedEntityId: "button.\(p)_charge_port",
                fallbackKeywords: ["charge_port", "charging_port"],
                extraParameters: [:],
                toastMessage: open ? "Charge Port Opened" : "Charge Port Closed",
                mutateState: { $0.isChargePortOpen = open }
            )

        case .setCharging(let active):
            return ServiceCommandPlan(
                domain: "switch",
                service: active ? "turn_on" : "turn_off",
                expectedEntityId: "switch.\(p)_charging",
                fallbackKeywords: ["charging", "charger"],
                extraParameters: [:],
                toastMessage: active ? "Charging Started" : "Charging Stopped",
                mutateState: { state in
                    state.isCharging = active
                    if active {
                        state.isChargePortOpen = true
                    }
                }
            )

        case .setChargeLimit(let percent):
            let clamped = min(100, max(50, percent))
            return ServiceCommandPlan(
                domain: "number",
                service: "set_value",
                expectedEntityId: "number.\(p)_charge_limit",
                fallbackKeywords: ["charge_limit", "charging_limit", "target_soc"],
                extraParameters: ["value": clamped],
                toastMessage: "Charge Limit Set to \(clamped)%",
                mutateState: { $0.chargeLimitPercent = clamped }
            )

        case .setChargingPlan(let plan):
            return ServiceCommandPlan(
                domain: "switch",
                service: plan.isEnabled ? "turn_on" : "turn_off",
                expectedEntityId: "switch.\(p)_scheduled_charging",
                fallbackKeywords: ["scheduled_charging", "charging_plan"],
                extraParameters: [:],
                toastMessage: plan.isEnabled
                    ? "Scheduled Charging: \(plan.windowSummary)"
                    : "Scheduled Charging Off",
                mutateState: { $0.chargingPlan = plan }
            )

        case .setTravelPlan(let plan):
            return ServiceCommandPlan(
                domain: "switch",
                service: plan.isEnabled ? "turn_on" : "turn_off",
                expectedEntityId: "switch.\(p)_scheduled_trip",
                fallbackKeywords: ["scheduled_trip", "travel_plan", "scheduled_departure"],
                extraParameters: [:],
                toastMessage: plan.isEnabled
                    ? "Scheduled Trip: \(plan.dayLabel) \(plan.departureTime)"
                    : "Scheduled Trip Off",
                mutateState: { $0.travelPlan = plan }
            )

        case .setWindowsVented(let vented):
            return ServiceCommandPlan(
                domain: "switch",
                service: vented ? "turn_on" : "turn_off",
                expectedEntityId: "switch.\(p)_vent_windows",
                fallbackKeywords: ["vent_windows", "windows_vent"],
                extraParameters: [:],
                toastMessage: vented ? "Windows Vented 15%" : "All Windows Closed",
                mutateState: { $0.isWindowsVented = vented }
            )

        case .flashMatrixLEDs:
            return ServiceCommandPlan(
                domain: "button",
                service: "press",
                expectedEntityId: "button.\(p)_flash_lights",
                fallbackKeywords: ["flash_lights", "flash", "honk_flash", "lights"],
                extraParameters: [:],
                toastMessage: "EU Matrix LED Welcome Sequence",
                mutateState: { _ in }
            )

        case .setSentry(let armed):
            return ServiceCommandPlan(
                domain: "switch",
                service: armed ? "turn_on" : "turn_off",
                expectedEntityId: "switch.\(p)_sentry",
                fallbackKeywords: ["sentry", "guard_mode"],
                extraParameters: [:],
                toastMessage: armed ? "Sentry Mode Armed · 360° Active" : "Sentry Mode Disarmed",
                mutateState: { $0.isSentryArmed = armed }
            )
        }
    }

    private struct ResolvedServiceInvocation {
        let domain: String
        let service: String
        let entityId: String
        let parameters: [String: Any]
    }

    private func resolveServiceInvocation(
        for plan: ServiceCommandPlan,
        command: VehicleCommand
    ) -> ResolvedServiceInvocation? {
        // 1. Prefer real vehicle integration domain (lock, climate, switch, number, select, button)
        if let entityId = resolveExistingEntityId(
            expectedEntityId: plan.expectedEntityId,
            domain: plan.domain,
            fallbackKeywords: plan.fallbackKeywords
        ) {
            return ResolvedServiceInvocation(
                domain: plan.domain,
                service: plan.service,
                entityId: entityId,
                parameters: plan.extraParameters
            )
        }

        // 2. Fallback to built-in Home Assistant helpers (input_boolean, input_number, input_select, input_button)
        let p = entityPrefix
        let objectName = plan.expectedEntityId.split(separator: ".", maxSplits: 1).last.map(String.init) ?? plan.expectedEntityId

        switch command {
        case .setTargetTemperature(let celsius):
            let clamped = min(28.0, max(16.0, (celsius * 10.0).rounded() / 10.0))
            let expectedHelper = "input_number.\(p)_driver_temp"
            if let helperId = resolveExistingEntityId(
                expectedEntityId: expectedHelper,
                domain: "input_number",
                fallbackKeywords: ["driver_temp", "cabin_temp", "target_temp"]
            ) {
                return ResolvedServiceInvocation(
                    domain: "input_number",
                    service: "set_value",
                    entityId: helperId,
                    parameters: ["value": clamped]
                )
            }
            return nil

        case .setLocked(let locked):
            if let helperId = resolveExistingEntityId(
                expectedEntityId: "input_boolean.\(objectName)",
                domain: "input_boolean",
                fallbackKeywords: plan.fallbackKeywords
            ) {
                return ResolvedServiceInvocation(
                    domain: "input_boolean",
                    service: locked ? "turn_on" : "turn_off",
                    entityId: helperId,
                    parameters: [:]
                )
            }
            return nil

        case .setClimate(let active):
            if let helperId = resolveExistingEntityId(
                expectedEntityId: "input_boolean.\(objectName)",
                domain: "input_boolean",
                fallbackKeywords: plan.fallbackKeywords
            ) {
                return ResolvedServiceInvocation(
                    domain: "input_boolean",
                    service: active ? "turn_on" : "turn_off",
                    entityId: helperId,
                    parameters: [:]
                )
            }
            return nil

        default:
            let helperDomain: String
            switch plan.domain {
            case "switch": helperDomain = "input_boolean"
            case "number": helperDomain = "input_number"
            case "select": helperDomain = "input_select"
            case "button": helperDomain = "input_button"
            default: return nil
            }
            if let helperId = resolveExistingEntityId(
                expectedEntityId: "\(helperDomain).\(objectName)",
                domain: helperDomain,
                fallbackKeywords: plan.fallbackKeywords
            ) {
                return ResolvedServiceInvocation(
                    domain: helperDomain,
                    service: plan.service,
                    entityId: helperId,
                    parameters: plan.extraParameters
                )
            }
            return nil
        }
    }

    private func resolveExistingEntityId(
        expectedEntityId: String,
        domain: String,
        fallbackKeywords: [String]
    ) -> String? {
        let lowerExpected = expectedEntityId.lowercased()
        if let exact = cachedRawEntities.first(where: { $0.entityId.lowercased() == lowerExpected }) {
            return exact.entityId
        }

        let vehicleEntitiesInDomain = cachedRawEntities.filter {
            $0.domain == domain && matchesVehicleEntity($0)
        }
        for keyword in fallbackKeywords {
            if let match = vehicleEntitiesInDomain.first(where: { $0.objectId.contains(keyword) }) {
                return match.entityId
            }
        }
        if vehicleEntitiesInDomain.count == 1, domain == "lock" || domain == "climate" {
            return vehicleEntitiesInDomain[0].entityId
        }
        return nil
    }

    // MARK: - HTTP Transport & State Parsing

    private func fetchAllRawEntities() async throws -> [RawHAEntity] {
        let data = try await performRequest(method: "GET", path: "/api/states")
        guard let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw ZeekrAPIError.decodingFailed("Expected JSON array from Home Assistant /api/states")
        }

        let parsed = array.compactMap(RawHAEntity.init(json:))
        cachedRawEntities = parsed
        return parsed
    }

    private func performRequest(
        method: String,
        path: String,
        body: Data? = nil
    ) async throws -> Data {
        guard !token.isEmpty else {
            throw ZeekrAPIError.unauthenticated
        }

        guard let url = buildEndpointURL(path: path) else {
            throw ZeekrAPIError.invalidURL
        }

        var request = URLRequest(url: url, timeoutInterval: requestTimeout)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = body

        let startedAt = Date()

        do {
            let (data, response) = try await urlSession.data(for: request)
            let durationMs = max(0, Int(Date().timeIntervalSince(startedAt) * 1000))
            let statusCode = (response as? HTTPURLResponse)?.statusCode
            let preview = Self.makeResponsePreview(from: data)

            guard let httpStatus = statusCode else {
                emitDiagnostic(
                    method: method,
                    path: path,
                    statusCode: nil,
                    durationMs: durationMs,
                    isSuccess: false,
                    summary: "Non-HTTP response from Home Assistant",
                    responsePreview: preview
                )
                throw ZeekrAPIError.httpStatus(0, "Non-HTTP response")
            }

            let isSuccess = (200...299).contains(httpStatus)
            let summary: String
            if isSuccess {
                summary = "Home Assistant \(method) \(path) succeeded"
            } else if httpStatus == 401 {
                summary = "Unauthorized (401) — verify Long-Lived Access Token"
            } else {
                summary = "Home Assistant returned HTTP \(httpStatus)"
            }

            emitDiagnostic(
                method: method,
                path: path,
                statusCode: httpStatus,
                durationMs: durationMs,
                isSuccess: isSuccess,
                summary: summary,
                responsePreview: preview
            )

            guard isSuccess else {
                let reason = httpStatus == 401
                    ? "Unauthorized — verify your Home Assistant Long-Lived Access Token."
                    : (preview.isEmpty ? "HTTP \(httpStatus)" : preview)
                throw ZeekrAPIError.httpStatus(httpStatus, reason)
            }

            return data
        } catch let apiError as ZeekrAPIError {
            throw apiError
        } catch {
            let durationMs = max(0, Int(Date().timeIntervalSince(startedAt) * 1000))
            emitDiagnostic(
                method: method,
                path: path,
                statusCode: nil,
                durationMs: durationMs,
                isSuccess: false,
                summary: error.localizedDescription,
                responsePreview: "Host: \(baseURL.absoluteString)"
            )
            throw error
        }
    }

    private func buildEndpointURL(path: String) -> URL? {
        var baseString = baseURL.absoluteString
        while baseString.hasSuffix("/") {
            baseString.removeLast()
        }
        let normalizedPath = path.hasPrefix("/") ? path : "/\(path)"
        return URL(string: "\(baseString)\(normalizedPath)")
    }

    private func emitDiagnostic(
        method: String,
        path: String,
        statusCode: Int?,
        durationMs: Int,
        isSuccess: Bool,
        summary: String,
        responsePreview: String
    ) {
        let entry = APIDiagnosticEntry(
            method: method,
            path: path,
            statusCode: statusCode,
            durationMs: durationMs,
            isSuccess: isSuccess,
            summary: summary,
            responsePreview: responsePreview
        )
        onDiagnostic?(entry)
    }

    // MARK: - Entity Matching & Value Parsers

    private func matchesVehicleEntity(_ entity: RawHAEntity) -> Bool {
        let lowerId = entity.entityId.lowercased()
        let lowerName = entity.friendlyName.lowercased()
        return lowerId.contains(entityPrefix)
            || lowerName.contains(entityPrefix)
            || lowerId.contains("zeekr")
            || lowerName.contains("zeekr")
    }

    private func containsAny(_ text: String, _ needles: [String]) -> Bool {
        needles.contains { text.contains($0) }
    }

    private func parseBooleanState(_ state: String) -> Bool? {
        switch state.lowercased() {
        case "on", "true", "1", "yes", "open", "opening", "armed", "active", "charging", "connected", "closed_shade":
            return true
        case "off", "false", "0", "no", "closed", "closing", "disarmed", "inactive", "idle", "stopped", "not_charging", "disconnected":
            return false
        default:
            return nil
        }
    }

    private func parseSunshadeClosedState(rawState: String, entity: RawHAEntity) -> Bool? {
        let lower = rawState.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let objectId = entity.objectId
        if (objectId.contains("pos") || entity.unitOfMeasurement == "%"),
           let position = Double(lower),
           (0.0...100.0).contains(position) {
            return position <= 5.0
        }

        switch lower {
        case "closed", "closing", "closed_shade", "on", "true", "1", "yes":
            return true
        case "open", "opening", "off", "false", "0", "no":
            return false
        default:
            if entity.domain == "cover",
               let position = entity.doubleAttribute("current_position"),
               (0.0...100.0).contains(position) {
                return position <= 5.0
            }
            return nil
        }
    }

    private func parseLockState(_ state: String) -> Bool? {
        switch state.lowercased() {
        case "locked", "locking", "on", "true", "1":
            return true
        case "unlocked", "unlocking", "off", "false", "0":
            return false
        default:
            return nil
        }
    }

    private func parsePressureBar(rawState: String, unit: String?) -> Double? {
        guard let raw = Double(rawState), raw > 0 else { return nil }
        let lowerUnit = unit?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let bar: Double
        if lowerUnit == "kpa" {
            bar = raw / 100.0
        } else if lowerUnit == "psi" {
            bar = raw / 14.5038
        } else if lowerUnit == "bar" {
            bar = raw
        } else if raw > 100.0 {
            bar = raw / 100.0
        } else if raw > 15.0 {
            bar = raw / 14.5038
        } else {
            bar = raw
        }
        return (bar * 10.0).rounded() / 10.0
    }

    private static func isUnavailableState(_ state: String) -> Bool {
        let lower = state.lowercased()
        return lower.isEmpty || lower == "unknown" || lower == "unavailable" || lower == "none"
    }

    private static func makeResponsePreview(from data: Data) -> String {
        guard !data.isEmpty else { return "" }
        let text = String(data: data, encoding: .utf8) ?? "<binary \(data.count) bytes>"
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= maxPreviewCharacters {
            return trimmed
        }
        let endIndex = trimmed.index(trimmed.startIndex, offsetBy: maxPreviewCharacters)
        return "\(trimmed[..<endIndex])… (\(data.count) bytes)"
    }
}

// MARK: - Internal Raw Entity Representation

private struct RawHAEntity: Sendable {
    let entityId: String
    let state: String
    let friendlyName: String
    let unitOfMeasurement: String?
    let numericAttributes: [String: Double]
    let stringAttributes: [String: String]

    var domain: String {
        entityId.split(separator: ".", maxSplits: 1).first.map { String($0).lowercased() } ?? ""
    }

    var objectId: String {
        let parts = entityId.split(separator: ".", maxSplits: 1)
        return parts.count > 1 ? String(parts[1]).lowercased() : entityId.lowercased()
    }

    init?(json: [String: Any]) {
        guard
            let entityId = json["entity_id"] as? String,
            !entityId.isEmpty,
            let state = json["state"] as? String
        else {
            return nil
        }

        let attributes = json["attributes"] as? [String: Any] ?? [:]
        let friendlyName = (attributes["friendly_name"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let unit = (attributes["unit_of_measurement"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var doubles: [String: Double] = [:]
        var strings: [String: String] = [:]

        for (key, value) in attributes {
            if let num = value as? Double {
                doubles[key] = num
            } else if let intVal = value as? Int {
                doubles[key] = Double(intVal)
            } else if let strVal = value as? String {
                strings[key] = strVal
                if let parsed = Double(strVal) {
                    doubles[key] = parsed
                }
            }
        }

        self.entityId = entityId
        self.state = state
        self.friendlyName = (friendlyName?.isEmpty == false) ? friendlyName! : entityId
        self.unitOfMeasurement = (unit?.isEmpty == false) ? unit : nil
        self.numericAttributes = doubles
        self.stringAttributes = strings
    }

    func doubleAttribute(_ key: String) -> Double? {
        numericAttributes[key]
    }

    func stringAttribute(_ key: String) -> String? {
        stringAttributes[key]
    }

    func toSnapshot() -> HAEntitySnapshot {
        HAEntitySnapshot(
            entityId: entityId,
            state: state,
            friendlyName: friendlyName,
            unitOfMeasurement: unitOfMeasurement
        )
    }
}
