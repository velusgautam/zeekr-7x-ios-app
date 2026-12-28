import Foundation

// MARK: - Telematics Command Payload

/// Single `{ "key": "...", "value": "..." }` entry inside Zeekr EU TSP's
/// `setting.serviceParameters` array.
public struct ZeekrServiceParameter: Codable, Equatable, Sendable {
    public let key: String
    public let value: String

    public init(key: String, value: String) {
        self.key = key
        self.value = value
    }
}

/// Wire `setting` container required by Zeekr EU TSP remote control and charging endpoints.
public struct ZeekrCommandSetting: Codable, Equatable, Sendable {
    public let serviceParameters: [ZeekrServiceParameter]

    public init(serviceParameters: [ZeekrServiceParameter]) {
        self.serviceParameters = serviceParameters
    }
}

/// Wire payload sent to Zeekr EU TSP telematics and charging control endpoints.
public struct ZeekrCommandPayload: Codable, Equatable, Sendable {
    public let serviceId: String
    public let command: String
    public let serviceParameters: [ZeekrServiceParameter]

    public init(
        serviceId: String,
        command: String,
        serviceParameters: [ZeekrServiceParameter] = []
    ) {
        self.serviceId = serviceId
        self.command = command
        self.serviceParameters = serviceParameters
    }

    public init(
        serviceId: String,
        command: String,
        parameters: [String: String]
    ) {
        self.serviceId = serviceId
        self.command = command
        self.serviceParameters = parameters
            .sorted { $0.key < $1.key }
            .map { ZeekrServiceParameter(key: $0.key, value: $0.value) }
    }

    public var setting: ZeekrCommandSetting {
        ZeekrCommandSetting(serviceParameters: serviceParameters)
    }

    public static func from(_ command: VehicleCommand) -> ZeekrCommandPayload {
        switch command {
        case .setLocked(let locked):
            return ZeekrCommandPayload(
                serviceId: locked ? "RDL" : "RDU",
                command: "start",
                serviceParameters: [ZeekrServiceParameter(key: "door", value: "all")]
            )

        case .setClimate(let active):
            let params: [ZeekrServiceParameter] = active
                ? [
                    ZeekrServiceParameter(key: "AC", value: "true"),
                    ZeekrServiceParameter(key: "AC.temp", value: "21.5"),
                    ZeekrServiceParameter(key: "AC.duration", value: "15")
                ]
                : [ZeekrServiceParameter(key: "AC", value: "false")]
            return ZeekrCommandPayload(
                serviceId: "ZAF",
                command: active ? "start" : "stop",
                serviceParameters: params
            )

        case .setTargetTemperature(let celsius):
            let clamped = min(28.0, max(16.0, (celsius * 10).rounded() / 10))
            return ZeekrCommandPayload(
                serviceId: "ZAF",
                command: "start",
                serviceParameters: [
                    ZeekrServiceParameter(key: "AC", value: "true"),
                    ZeekrServiceParameter(key: "AC.temp", value: String(format: "%.1f", clamped)),
                    ZeekrServiceParameter(key: "AC.duration", value: "15")
                ]
            )

        case .setSeatComfort(let zone, let state):
            let seatCode: String
            switch zone {
            case .driver: seatCode = "11"
            case .passenger: seatCode = "19"
            case .rearLeft: seatCode = "21"
            case .rearRight: seatCode = "29"
            }

            let params: [ZeekrServiceParameter]
            if state.isHeating {
                params = [
                    ZeekrServiceParameter(key: "SH.\(seatCode)", value: "true"),
                    ZeekrServiceParameter(key: "SH.\(seatCode).level", value: String(state.level))
                ]
            } else if state.isVentilating && zone.supportsVentilation {
                params = [
                    ZeekrServiceParameter(key: "SV.\(seatCode)", value: "true"),
                    ZeekrServiceParameter(key: "SV.\(seatCode).level", value: String(state.level))
                ]
            } else {
                var offParams = [ZeekrServiceParameter(key: "SH.\(seatCode)", value: "false")]
                if zone.supportsVentilation {
                    offParams.append(ZeekrServiceParameter(key: "SV.\(seatCode)", value: "false"))
                }
                params = offParams
            }

            return ZeekrCommandPayload(
                serviceId: "ZAF",
                command: state == .off ? "stop" : "start",
                serviceParameters: params
            )

        case .setSteeringWheelHeat(let level):
            let clamped = min(3, max(0, level))
            let params: [ZeekrServiceParameter] = clamped > 0
                ? [
                    ZeekrServiceParameter(key: "SW", value: "true"),
                    ZeekrServiceParameter(key: "SW.level", value: String(clamped))
                ]
                : [ZeekrServiceParameter(key: "SW", value: "false")]
            return ZeekrCommandPayload(
                serviceId: "ZAF",
                command: clamped > 0 ? "start" : "stop",
                serviceParameters: params
            )

        case .setDefrost(let active):
            return ZeekrCommandPayload(
                serviceId: "ZAF",
                command: active ? "start" : "stop",
                serviceParameters: [ZeekrServiceParameter(key: "DF", value: active ? "true" : "false")]
            )

        case .setPanoramicSunshade(let closed):
            return ZeekrCommandPayload(
                serviceId: "RWS",
                command: closed ? "stop" : "start",
                serviceParameters: [ZeekrServiceParameter(key: "target", value: "sunshade")]
            )

        case .setFrunk(let open):
            return ZeekrCommandPayload(
                serviceId: open ? "RDU" : "RDL",
                command: "start",
                serviceParameters: [ZeekrServiceParameter(key: "target", value: "hood")]
            )

        case .setTailgate(let open):
            return ZeekrCommandPayload(
                serviceId: open ? "RDU_2" : "RDL_2",
                command: "start",
                serviceParameters: [ZeekrServiceParameter(key: "target", value: "trunk")]
            )

        case .setChargePort(let open):
            return ZeekrCommandPayload(
                serviceId: open ? "RDO" : "RDC",
                command: open ? "start" : "stop",
                serviceParameters: [ZeekrServiceParameter(key: "target", value: "front-charge-lid")]
            )

        case .setCharging(let active):
            return ZeekrCommandPayload(
                serviceId: "RCS",
                command: active ? "start" : "stop",
                serviceParameters: [ZeekrServiceParameter(key: active ? "rcs.restart" : "rcs.terminate", value: "1")]
            )

        case .setChargeLimit(let percent):
            let clamped = min(100, max(50, percent))
            return ZeekrCommandPayload(
                serviceId: "RCS",
                command: "start",
                serviceParameters: [
                    ZeekrServiceParameter(key: "soc", value: String(clamped * 10)),
                    ZeekrServiceParameter(key: "rcs.setting", value: "1"),
                    ZeekrServiceParameter(key: "altCurrent", value: "1")
                ]
            )

        case .setChargingPlan(let plan):
            return ZeekrCommandPayload(
                serviceId: "CHARGE_PLAN",
                command: plan.isEnabled ? "start" : "stop",
                serviceParameters: [
                    ZeekrServiceParameter(key: "startTime", value: plan.startTime),
                    ZeekrServiceParameter(key: "endTime", value: plan.endTime)
                ]
            )

        case .setTravelPlan(let plan):
            return ZeekrCommandPayload(
                serviceId: "TRAVEL_PLAN",
                command: plan.isEnabled ? "start" : "stop",
                serviceParameters: [
                    ZeekrServiceParameter(key: "departureTime", value: plan.departureTime)
                ]
            )

        case .setWindowsVented(let vented):
            return ZeekrCommandPayload(
                serviceId: "RWS",
                command: vented ? "start" : "stop",
                serviceParameters: [ZeekrServiceParameter(key: "target", value: vented ? "ventilate" : "window")]
            )

        case .flashMatrixLEDs:
            return ZeekrCommandPayload(
                serviceId: "RHL",
                command: "start",
                serviceParameters: [ZeekrServiceParameter(key: "rhl", value: "light-flash")]
            )

        case .setSentry(let armed):
            return ZeekrCommandPayload(
                serviceId: "RSM",
                command: armed ? "start" : "stop",
                serviceParameters: [ZeekrServiceParameter(key: "rsm", value: "6")]
            )

        case .setBatteryPreconditioning(let active):
            return ZeekrCommandPayload(
                serviceId: "ZAN",
                command: active ? "start" : "stop",
                serviceParameters: []
            )
        }
    }
}

// MARK: - Wire Codec

/// Encodes outgoing Zeekr EU TSP requests and decodes auth, envelope, vehicle list,
/// and resilient CX1E-EU telemetry responses.
public enum ZeekrTSPWireCodec {
    public static let signatureFailure079025Guidance =
        "Signature authentication failed (079025) — verify Prod Secret / HMAC keys extracted for your EU Zeekr app version."

    /// Powered tailgate commands dispatched via ECARX System B (`PUT /remote-control/vehicle/telematics/{vin}`).
    public static let ecarxTelematicsServiceIDs: Set<String> = ["RDU_2", "RDL_2"]

    private static let activeChargingStateCodes: Set<Int> = [2, 15, 24, 25, 28, 30]
    private static let connectedChargerStateCodes: Set<Int> = [2, 4, 5, 6, 15, 24, 25, 26, 28, 30]

    // MARK: Envelope Validation

    public static func inspectEnvelopeStatus(from json: [String: Any]) -> (success: Bool?, code: String?, message: String?)? {
        let success = parseBool(json["success"])

        let code: String?
        if let strCode = json["code"] as? String {
            code = strCode
        } else if !isJSONBoolean(json["code"]), let intCode = json["code"] as? Int {
            code = String(intCode)
        } else {
            code = nil
        }
        let message = (json["message"] as? String) ?? (json["msg"] as? String)
        if success == nil && code == nil && message == nil {
            return nil
        }
        return (success: success, code: code, message: message)
    }

    public static func inspectEnvelopeStatus(from data: Data) -> (success: Bool?, code: String?, message: String?)? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return inspectEnvelopeStatus(from: json)
    }

    public static func isEnvelopeAccepted(
        _ status: (success: Bool?, code: String?, message: String?)?
    ) -> Bool {
        guard let status else { return false }
        if status.success == false { return false }
        if let code = status.code { return isSuccessTSPCode(code) }
        return status.success ?? true
    }

    public static func isJSONEnvelopeSuccessful(from data: Data) -> Bool {
        guard !data.isEmpty,
              (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) != nil
        else {
            return false
        }
        guard let status = inspectEnvelopeStatus(from: data) else {
            return true
        }
        return isEnvelopeAccepted(status)
    }

    public static func validateJSONEnvelope(from data: Data) throws {
        guard !data.isEmpty else {
            throw ZeekrAPIError.decodingFailed("Empty response body from Zeekr EU TSP")
        }
        guard (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) != nil else {
            throw ZeekrAPIError.decodingFailed("Non-JSON response body received from Zeekr EU TSP")
        }
        let status = inspectEnvelopeStatus(from: data)
        if status != nil && !isEnvelopeAccepted(status) {
            throw makeRejectionError(code: status?.code ?? "ERROR", message: status?.message)
        }
    }

    public static func isSuccessTSPCode(_ code: String) -> Bool {
        code == "000000" || code == "0" || code == "200" || code == "1000"
    }

    public static func makeRejectionError(code: String, message: String?) -> ZeekrAPIError {
        let safeMessage = message.map { ZeekrDiagnosticRedactor.sanitizeSummaryMessage($0) }
        if code == "079025" {
            let reason: String
            if let safeMessage, !safeMessage.isEmpty {
                reason = "\(signatureFailure079025Guidance) (\(safeMessage))"
            } else {
                reason = signatureFailure079025Guidance
            }
            return ZeekrAPIError.commandRejected(code: code, reason: reason)
        }
        return ZeekrAPIError.commandRejected(
            code: code,
            reason: (safeMessage?.isEmpty == false ? safeMessage : nil) ?? "Unknown EU TSP rejection"
        )
    }

    // MARK: Auth & Ack Decoders

    public static func parseAppAuthToken(from data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let tokenKeys = ["tokenValue", "token", "accessToken", "access_token", "userToken", "authToken", "jwt"]

        if let dataString = nonEmptyString(root["data"]) {
            return dataString
        }
        if let dataDict = root["data"] as? [String: Any] {
            if let found = firstString(in: dataDict, keys: tokenKeys) {
                return found
            }
            if let userInfo = dataDict["userInfo"] as? [String: Any],
               let found = firstString(in: userInfo, keys: tokenKeys) {
                return found
            }
            if let auth = dataDict["auth"] as? [String: Any],
               let found = firstString(in: auth, keys: tokenKeys) {
                return found
            }
        }
        return firstString(in: root, keys: tokenKeys)
    }

    public static func parseTSPCodeResult(from data: Data) -> (tspCode: String, loginId: String?)? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        if let dataString = nonEmptyString(root["data"]) {
            return (tspCode: dataString, loginId: firstStringOrIntString(in: root, keys: ["loginId", "login_id"]))
        }
        if let dataDict = root["data"] as? [String: Any] {
            if let found = firstString(in: dataDict, keys: ["code", "tspCode", "tsp_code", "authCode"]) {
                let loginId = firstStringOrIntString(in: dataDict, keys: ["loginId", "login_id"])
                    ?? firstStringOrIntString(in: root, keys: ["loginId", "login_id"])
                return (tspCode: found, loginId: loginId)
            }
        }
        if let found = firstString(in: root, keys: ["tspCode", "tsp_code", "authCode"]) {
            let loginId = firstStringOrIntString(in: root, keys: ["loginId", "login_id"])
            return (tspCode: found, loginId: loginId)
        }
        return nil
    }

    public static func parseBearerSession(
        from data: Data,
        fallbackUserId: String,
        fallbackRefreshToken: String,
        now: Date = Date()
    ) throws -> ZeekrSession {
        let jsonObject: Any
        do {
            jsonObject = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw ZeekrAPIError.decodingFailed(error.localizedDescription)
        }

        guard let root = jsonObject as? [String: Any] else {
            throw ZeekrAPIError.decodingFailed("Expected JSON object in bearer login response")
        }

        let payloadDict = (root["data"] as? [String: Any]) ?? root
        let accessTokenKeys = ["accessToken", "access_token", "token", "jwt", "bearerToken"]
        let refreshTokenKeys = ["refreshToken", "refresh_token"]
        let userIdKeys = ["userId", "user_id", "uid", "openId", "accountId"]

        guard let accessToken = firstString(in: payloadDict, keys: accessTokenKeys)
            ?? firstString(in: root, keys: accessTokenKeys)
        else {
            throw ZeekrAPIError.decodingFailed("Missing accessToken in TSP bearer auth response")
        }

        let refreshToken = firstString(in: payloadDict, keys: refreshTokenKeys)
            ?? firstString(in: root, keys: refreshTokenKeys)
            ?? fallbackRefreshToken

        let userId = firstStringOrIntString(in: payloadDict, keys: userIdKeys)
            ?? firstStringOrIntString(in: root, keys: userIdKeys)
            ?? extractJWTUserId(from: accessToken)
            ?? fallbackUserId

        let rawExpires = firstDouble(
            in: payloadDict,
            keys: ["expiresIn", "expiresInSeconds", "expires_in", "expireIn", "expireTime", "ttl"]
        ) ?? firstDouble(
            in: root,
            keys: ["expiresIn", "expiresInSeconds", "expires_in", "expireIn", "expireTime", "ttl"]
        )

        let expiresAt: Date
        if let rawExpires, rawExpires > 0 {
            if rawExpires > 1_000_000_000_000 {
                expiresAt = Date(timeIntervalSince1970: rawExpires / 1000.0)
            } else if rawExpires > 1_000_000_000 {
                expiresAt = Date(timeIntervalSince1970: rawExpires)
            } else {
                expiresAt = now.addingTimeInterval(rawExpires)
            }
        } else if let jwtExp = extractJWTExpiration(from: accessToken) {
            expiresAt = jwtExp
        } else {
            expiresAt = now.addingTimeInterval(86400)
        }

        return ZeekrSession(
            accessToken: accessToken,
            refreshToken: refreshToken,
            userId: userId,
            expiresAt: expiresAt
        )
    }

    public static func parseCommandAck(from data: Data) -> (commandId: String?, message: String?) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (nil, nil)
        }
        let dataDict = root["data"] as? [String: Any]
        let commandId = dataDict.flatMap { firstStringOrIntString(in: $0, keys: ["commandId", "taskId", "requestId", "id"]) }
            ?? firstStringOrIntString(in: root, keys: ["commandId", "taskId", "requestId"])
        let message = dataDict.flatMap { firstString(in: $0, keys: ["message", "msg", "status"]) }
            ?? firstString(in: root, keys: ["message", "msg"])
        return (commandId, message)
    }

    // MARK: Command Encoding

    public static func encodeCommandBody(
        _ command: VehicleCommand,
        vin: String,
        encoder: JSONEncoder,
        userId: String = "",
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws -> (endpoint: ZeekrEUTSPEndpoint, bodyData: Data, contextLabel: String) {
        switch command {
        case .setChargingPlan(let plan):
            let body = try buildChargingPlanRequestBody(for: plan, now: now, calendar: calendar)
            return (.setChargingPlan(vin: vin), body, "Command · Charging Plan")

        case .setTravelPlan(let plan):
            let wireScheduleList: [[String: String]] = plan.scheduleList.map { slot in
                [
                    "day": slot.day,
                    "startTime": slot.startTime,
                    "timerActivation": slot.timerActivation
                ]
            }
            let scheduledMs: String
            if !plan.scheduledTimeMs.isEmpty {
                scheduledMs = plan.scheduledTimeMs
            } else if plan.isEnabled {
                scheduledMs = nextScheduledTimestampMs(forHHMM: plan.departureTime, now: now, calendar: calendar)
            } else {
                scheduledMs = ""
            }
            let dto = SetTravelPlanRequestDTO(
                ac: plan.acPreconditioning ? "true" : "false",
                btActive: plan.batteryPreconditioning,
                btTempActive: plan.batteryPreconditioning,
                bw: plan.steeringWheelHeating ? "1" : "0",
                bwl: "1",
                command: plan.isEnabled ? "start" : "stop",
                scheduleList: wireScheduleList,
                scheduledTime: scheduledMs,
                timerId: plan.timerId
            )
            let body = try encodeJSON(dto, with: encoder)
            return (.setTravelPlan(vin: vin), body, "Command · Travel Plan")

        default:
            let payload = ZeekrCommandPayload.from(command)
            let targetEndpoint = endpoint(for: payload.serviceId, vin: vin)
            if ecarxTelematicsServiceIDs.contains(payload.serviceId) {
                let ecarxBody = EcarxControlRequestDTO(
                    command: payload.command,
                    creator: "tc",
                    operationScheduling: [:],
                    serviceId: payload.serviceId,
                    serviceParameters: payload.serviceParameters,
                    timestamp: String(Int64(now.timeIntervalSince1970 * 1000)),
                    userId: userId
                )
                let body = try encodeJSON(ecarxBody, with: encoder)
                return (targetEndpoint, body, "Command · \(payload.serviceId) (Telematics)")
            }
            let wireBody = RemoteControlRequestDTO(
                command: payload.command,
                serviceId: payload.serviceId,
                setting: payload.setting
            )
            let body = try encodeJSON(wireBody, with: encoder)
            let label = payload.serviceId == "RCS"
                ? "Command · RCS (\(payload.command))"
                : "Command · \(payload.serviceId)"
            return (targetEndpoint, body, label)
        }
    }

    /// System A fallback payload when ECARX System B (`PUT /remote-control/vehicle/telematics/{vin}`)
    /// is unrouted or rejected for the tailgate. Mirrors the verified Zeekr 7X latch-release payload
    /// (`RDU` + `start` + `target=trunk`, matching Frunk `RDU` + `start` + `target=hood`).
    public static func encodeTailgateSystemAFallback(
        open: Bool,
        vin: String,
        encoder: JSONEncoder
    ) throws -> (endpoint: ZeekrEUTSPEndpoint, bodyData: Data, contextLabel: String) {
        let serviceId = open ? "RDU" : "RDL_2"
        let payload = ZeekrCommandPayload(
            serviceId: serviceId,
            command: "start",
            serviceParameters: [ZeekrServiceParameter(key: "target", value: "trunk")]
        )
        let wireBody = RemoteControlRequestDTO(
            command: payload.command,
            serviceId: payload.serviceId,
            setting: payload.setting
        )
        let body = try encodeJSON(wireBody, with: encoder)
        let label = open
            ? "Command · RDU (Tailgate Latch Fallback)"
            : "Command · RDL_2 (Tailgate Close Fallback)"
        return (.remoteCommand(vin: vin, serviceId: serviceId), body, label)
    }

    public static func endpoint(for serviceId: String, vin: String) -> ZeekrEUTSPEndpoint {
        if serviceId == "RCS" {
            return .chargingControl(vin: vin)
        }
        if ecarxTelematicsServiceIDs.contains(serviceId) {
            return .ecarxTelematicsControl(vin: vin, serviceId: serviceId)
        }
        return .remoteCommand(vin: vin, serviceId: serviceId)
    }

    public static func encodeJSON<T: Encodable>(_ value: T, with encoder: JSONEncoder) throws -> Data {
        do {
            return try encoder.encode(value)
        } catch {
            throw ZeekrAPIError.encodingFailed(error.localizedDescription)
        }
    }

    // MARK: Charging / Travel Plan Builders

    public static func buildChargingPlanRequestBody(
        for plan: ChargingSchedulePlan,
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws -> Data {
        let trimmedTarget = plan.target.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTimerId = plan.timerId.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedScheduledTime = plan.scheduledTime.trimmingCharacters(in: .whitespacesAndNewlines)
        let scheduledTime: String
        if plan.isEnabled {
            scheduledTime = nextScheduledTimestampMs(forHHMM: plan.startTime, now: now, calendar: calendar)
        } else if !trimmedScheduledTime.isEmpty {
            scheduledTime = trimmedScheduledTime
        } else {
            scheduledTime = nextScheduledTimestampMs(forHHMM: plan.startTime, now: now, calendar: calendar)
        }
        let dto = SetChargingPlanRequestDTO(
            bcCycleActive: plan.bcCycleActive,
            bcTempActive: plan.bcTempActive,
            command: plan.isEnabled ? "start" : "stop",
            endTime: plan.isEnabled ? plan.endTime : nil,
            scheduledTime: scheduledTime,
            startTime: plan.isEnabled ? plan.startTime : nil,
            target: trimmedTarget.isEmpty ? "2" : trimmedTarget,
            timerId: trimmedTimerId.isEmpty ? "2" : trimmedTimerId
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encodeJSON(dto, with: encoder)
    }

    public static func nextScheduledTimestampMs(
        forHHMM hhmm: String,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        let parts = hhmm.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else {
            return String(Int64(now.addingTimeInterval(3600).timeIntervalSince1970 * 1000.0))
        }
        var comps = calendar.dateComponents([.year, .month, .day], from: now)
        comps.hour = parts[0]
        comps.minute = parts[1]
        comps.second = 0
        guard var target = calendar.date(from: comps) else {
            return String(Int64(now.addingTimeInterval(3600).timeIntervalSince1970 * 1000.0))
        }
        if target <= now {
            target = calendar.date(byAdding: .day, value: 1, to: target) ?? target
        }
        return String(Int64(target.timeIntervalSince1970 * 1000.0))
    }

    // MARK: Resilient Telemetry Parser

    public static func parseEUTSPPayloads(
        statusData: Data? = nil,
        latestSocData: Data? = nil,
        remoteControlStateData: Data? = nil,
        chargingStatusData: Data? = nil,
        chargingPlanData: Data? = nil,
        travelPlanData: Data? = nil,
        baseState: VehicleState = .defaultMock,
        isFreshTelemetry: Bool = true,
        calendar: Calendar = .current
    ) -> VehicleState {
        // Capture prior confirmed location before clearing per-poll confirmation flags so
        // `updateLocation` preserves geocoded locality outside Stockholm.
        let previousLocation = baseState.location
        let hadConfirmedPreviousLocation = baseState.hasConfirmedLocation

        var state = baseState
        state.hasConfirmedLocation = false
        state.hasConfirmedLockStatus = false
        state.hasConfirmedExteriorTemp = false
        state.hasConfirmedTravelPlan = false
        state.isFreshTelemetry = isFreshTelemetry

        var hasAuthoritativeStatusSoc = false
        if let statusDict = extractPayloadDict(from: statusData) {
            applyFlatStatusFields(
                from: statusDict,
                to: &state,
                previousLocation: previousLocation,
                hadConfirmedPreviousLocation: hadConfirmedPreviousLocation,
                hasAuthoritativeStatusSoc: &hasAuthoritativeStatusSoc
            )
            if let vehicleStatus = statusDict["vehicleStatus"] as? [String: Any] {
                applyFlatStatusFields(
                    from: vehicleStatus,
                    to: &state,
                    previousLocation: previousLocation,
                    hadConfirmedPreviousLocation: hadConfirmedPreviousLocation,
                    hasAuthoritativeStatusSoc: &hasAuthoritativeStatusSoc
                )
                applyNestedZeekrStatus(
                    from: vehicleStatus,
                    to: &state,
                    previousLocation: previousLocation,
                    hadConfirmedPreviousLocation: hadConfirmedPreviousLocation,
                    hasAuthoritativeStatusSoc: &hasAuthoritativeStatusSoc
                )
            } else {
                applyNestedZeekrStatus(
                    from: statusDict,
                    to: &state,
                    previousLocation: previousLocation,
                    hadConfirmedPreviousLocation: hadConfirmedPreviousLocation,
                    hasAuthoritativeStatusSoc: &hasAuthoritativeStatusSoc
                )
            }
        }

        if let socDict = extractPayloadDict(from: latestSocData) {
            applyLatestSoc(
                from: socDict,
                to: &state,
                hasAuthoritativeStatusSoc: hasAuthoritativeStatusSoc
            )
        }

        if let chargingDict = extractPayloadDict(from: chargingStatusData) {
            applyChargingStatusQRVS(from: chargingDict, to: &state)
        }

        if let rcDict = extractPayloadDict(from: remoteControlStateData) {
            applyRemoteControlState(from: rcDict, to: &state)
        }

        if let planDict = extractPayloadDict(from: chargingPlanData) {
            applyChargingPlan(from: planDict, to: &state)
        }

        if let travelDict = extractPayloadDict(from: travelPlanData) {
            applyTravelPlan(from: travelDict, to: &state, calendar: calendar)
        }

        return state
    }

    private static func extractPayloadDict(from data: Data?) -> [String: Any]? {
        guard
            let data,
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return nil
        }
        if let dataDict = root["data"] as? [String: Any] {
            return dataDict
        }
        return root
    }

    private static func applyLatestSoc(
        from payload: [String: Any],
        to state: inout VehicleState,
        hasAuthoritativeStatusSoc: Bool = false
    ) {
        if let rawLimit = firstNormalizedPercent(
            in: payload,
            keys: ["soc", "targetSoc", "chargeLimit", "socLimit", "limitSoc", "maxSoc", "chargeTargetSoc"]
        ) {
            state.chargeLimitPercent = min(100, max(50, rawLimit))
        }

        if !hasAuthoritativeStatusSoc,
           let currentSoc = firstNormalizedPercent(
               in: payload,
               keys: ["currentSoc", "stateOfCharge", "batteryLevel", "chargeLevel"]
           ),
           (currentSoc > 0 || state.stateOfChargePercent == 0) {
            state.stateOfChargePercent = currentSoc
        }
    }

    private static func applyChargingStatusQRVS(from dict: [String: Any], to state: inout VehicleState) {
        let power = firstDouble(in: dict, keys: ["chargePower", "chargingPower"]) ?? 0
        let voltage = firstDouble(in: dict, keys: ["chargeVoltage"]) ?? 0
        let current = firstDouble(in: dict, keys: ["chargeCurrent"]) ?? 0
        let hasLivePowerFlow = power > 0.1 || (voltage > 10.0 && current > 0.1)

        if power > 0.1 {
            state.reportedChargePowerKW = power
            state.chargeMode = power > 25.0 ? .dc420kW : .ac22kW
        } else if dict["chargePower"] != nil || dict["chargingPower"] != nil {
            state.reportedChargePowerKW = nil
        }

        if voltage > 10.0 {
            state.reportedChargeVoltageV = voltage
            if voltage > 450.0 {
                state.chargeMode = .dc420kW
            }
            state.isChargePortOpen = true
        } else if !state.isCharging && !hasLivePowerFlow && dict["chargeVoltage"] != nil {
            state.reportedChargeVoltageV = nil
        }

        if hasLivePowerFlow {
            state.isCharging = true
            state.isPluggedIn = true
            state.isChargePortOpen = true
        } else {
            let chargerStateRaw = dict["chargerState"]
            let stateInt = chargerStateRaw.flatMap(parseInt)
            let hasZeroPowerReading = (dict["chargePower"] != nil || dict["chargingPower"] != nil)
                && power <= 0.1
                && current <= 0.1

            if hasZeroPowerReading {
                state.isCharging = false
            } else if let chargerStateRaw, let active = parseChargerActive(chargerStateRaw) {
                state.isCharging = active
                if active {
                    state.isPluggedIn = true
                    state.isChargePortOpen = true
                }
            }

            if let stateInt, connectedChargerStateCodes.contains(stateInt) {
                state.isPluggedIn = true
                state.isChargePortOpen = true
            }
        }
    }

    private static func parsePlanEnabledFlag(from dict: [String: Any]) -> Bool? {
        if let cmd = firstString(in: dict, keys: ["command", "status", "switchStatus", "state"])?.lowercased() {
            if cmd == "start" || cmd == "1" || cmd == "true" || cmd == "on" || cmd == "active" {
                return true
            }
            if cmd == "stop" || cmd == "0" || cmd == "2" || cmd == "false" || cmd == "off" {
                return false
            }
        }
        return firstBool(in: dict, keys: ["isActive", "enabled", "openStatus"])
    }

    private static func applyChargingPlan(from dict: [String: Any], to state: inout VehicleState) {
        var plan = state.chargingPlan
        if let start = firstString(in: dict, keys: ["startTime", "chargeStartTime"]), start.contains(":") {
            plan.startTime = start
        }
        if let end = firstString(in: dict, keys: ["endTime", "chargeEndTime"]), end.contains(":") {
            plan.endTime = end
        }
        if let enabled = parsePlanEnabledFlag(from: dict) {
            plan.isEnabled = enabled
        }
        if let bcCycle = parseBool(dict["bcCycleActive"]) {
            plan.bcCycleActive = bcCycle
        }
        if let bcTemp = parseBool(dict["bcTempActive"]) {
            plan.bcTempActive = bcTemp
        }
        if let target = firstStringOrIntString(in: dict, keys: ["target"]), !target.isEmpty {
            plan.target = target
        }
        if let timerId = firstStringOrIntString(in: dict, keys: ["timerId"]), !timerId.isEmpty {
            plan.timerId = timerId
        }
        if let scheduledTime = firstStringOrIntString(in: dict, keys: ["scheduledTime"]), !scheduledTime.isEmpty {
            plan.scheduledTime = scheduledTime
        }
        state.chargingPlan = plan
    }

    private static func normalizeHHMM(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ":")
        guard parts.count >= 2,
              let hour = Int(parts[0]), (0..<24).contains(hour),
              let minute = Int(parts[1]), (0..<60).contains(minute)
        else {
            return trimmed
        }
        return String(format: "%02d:%02d", hour, minute)
    }

    public static func applyTravelPlan(
        from dict: [String: Any],
        to state: inout VehicleState,
        calendar: Calendar = .current
    ) {
        var plan = state.travelPlan
        let explicitEnabled = parsePlanEnabledFlag(from: dict)
        if let explicitEnabled {
            plan.isEnabled = explicitEnabled
        }
        if let btActive = parseBool(dict["btActive"]) {
            plan.batteryPreconditioning = btActive
        } else if let btTempActive = parseBool(dict["btTempActive"]) {
            plan.batteryPreconditioning = btTempActive
        }
        if let ac = parseBool(dict["ac"]) {
            plan.acPreconditioning = ac
        }
        if let bw = parseOneActiveStatus(dict["bw"]) {
            plan.steeringWheelHeating = bw
        }
        if let timerId = firstStringOrIntString(in: dict, keys: ["timerId"]), !timerId.isEmpty {
            plan.timerId = timerId
        }
        var parsedSlots: [TravelScheduleSlot] = []
        if let rawList = dict["scheduleList"] as? [[String: Any]] {
            for item in rawList {
                if let rawDay = firstStringOrIntString(in: item, keys: ["day"]),
                   let start = firstString(in: item, keys: ["startTime", "departureTime"]),
                   !rawDay.isEmpty,
                   start.contains(":") {
                    let trimmedDay = rawDay.trimmingCharacters(in: .whitespacesAndNewlines)
                    let normalizedDay = Int(trimmedDay).map(String.init) ?? trimmedDay
                    let normalizedStart = normalizeHHMM(start)
                    let activation: String
                    if let parsedActivation = parseOneActiveStatus(item["timerActivation"]) {
                        activation = parsedActivation ? "1" : "0"
                    } else {
                        activation = "1"
                    }
                    parsedSlots.append(
                        TravelScheduleSlot(day: normalizedDay, startTime: normalizedStart, timerActivation: activation)
                    )
                }
            }
        }
        plan.scheduleList = parsedSlots

        let primarySlot = parsedSlots.first(where: { $0.timerActivation == "1" }) ?? parsedSlots.first
        var didResolveTime = false
        var hasValidScheduledTimestamp = false
        if let start = firstString(in: dict, keys: ["startTime", "departureTime"]), start.contains(":") {
            plan.departureTime = normalizeHHMM(start)
            if let scheduledMs = firstStringOrIntString(in: dict, keys: ["scheduledTime"]), !scheduledMs.isEmpty {
                plan.scheduledTimeMs = scheduledMs
                if let msVal = Double(scheduledMs), msVal > 1_000_000_000_000 {
                    hasValidScheduledTimestamp = true
                    let date = Date(timeIntervalSince1970: msVal / 1000.0)
                    plan.dayLabel = formatShortWeekday(from: date, calendar: calendar)
                } else if let primarySlot {
                    plan.dayLabel = TravelScheduleSlot.weekdayShortLabel(for: primarySlot.day)
                }
            } else {
                plan.scheduledTimeMs = ""
                if let primarySlot {
                    plan.dayLabel = TravelScheduleSlot.weekdayShortLabel(for: primarySlot.day)
                }
            }
            didResolveTime = true
        } else if let scheduledMs = firstStringOrIntString(in: dict, keys: ["scheduledTime"]),
                  let msVal = Double(scheduledMs),
                  msVal > 1_000_000_000_000 {
            hasValidScheduledTimestamp = true
            plan.scheduledTimeMs = scheduledMs
            let date = Date(timeIntervalSince1970: msVal / 1000.0)
            plan.departureTime = formatHHMM(from: date, calendar: calendar)
            plan.dayLabel = formatShortWeekday(from: date, calendar: calendar)
            didResolveTime = true
        }

        if !didResolveTime, let primarySlot {
            plan.dayLabel = TravelScheduleSlot.weekdayShortLabel(for: primarySlot.day)
            plan.departureTime = normalizeHHMM(primarySlot.startTime)
            plan.scheduledTimeMs = ""
        }

        if explicitEnabled == nil {
            if parsedSlots.contains(where: { $0.timerActivation == "1" })
                || (hasValidScheduledTimestamp && plan.hasAnyOptionSelected) {
                plan.isEnabled = true
            }
        }
        state.travelPlan = plan
        state.hasConfirmedTravelPlan = true
    }

    private static func formatHHMM(from date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    private static func formatShortWeekday(from date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "EEE"
        return formatter.string(from: date)
    }

    private static func applyRemoteControlState(from dict: [String: Any], to state: inout VehicleState) {
        if let vstd = parseOneActiveStatus(dict["vstdModeState"]) {
            state.isSentryArmed = vstd
        } else if let sentry = firstBool(in: dict, keys: ["sentryArmed", "isSentryArmed", "sentryMode"]) {
            state.isSentryArmed = sentry
        }

        if let camping = parseOneActiveStatus(dict["campingModeState"]) {
            state.isCampPetModeActive = camping
        } else if let campPet = firstBool(in: dict, keys: ["campPetMode", "isCampPetModeActive"]) {
            state.isCampPetModeActive = campPet
        }
    }

    private static func applyFlatStatusFields(
        from dict: [String: Any],
        to state: inout VehicleState,
        previousLocation: VehicleLocation,
        hadConfirmedPreviousLocation: Bool,
        hasAuthoritativeStatusSoc: inout Bool
    ) {
        if let soc = firstNormalizedPercent(in: dict, keys: ["chargeLevel", "stateOfCharge", "soc", "batteryLevel", "batterySoc"]),
           (soc > 0 || state.stateOfChargePercent == 0) {
            state.stateOfChargePercent = soc
            hasAuthoritativeStatusSoc = true
        }
        if let limit = firstNormalizedPercent(in: dict, keys: ["chargeLimit", "targetSoc", "socLimit", "chargeTargetSoc"]) {
            state.chargeLimitPercent = min(100, max(50, limit))
        }
        if let dte = firstRoundedInt(in: dict, keys: ["distanceToEmptyOnBatteryOnly", "distanceToEmpty", "estimatedRangeKm", "rangeKm"]),
           (dte > 0 || (dte == 0 && state.stateOfChargePercent == 0)) {
            state.reportedRangeKm = dte
        }
        if let locked = firstBool(in: dict, keys: ["locked", "isLocked", "lockStatus"]) {
            state.isLocked = locked
            state.hasConfirmedLockStatus = true
        }
        if let climate = firstBool(in: dict, keys: ["climateActive", "isClimateActive", "acActive", "preClimateActive"]) {
            state.isClimateActive = climate
        }
        if let driverTemp = firstDouble(in: dict, keys: ["driverTempC", "driverTemp", "drvTemp"]) {
            state.driverTempC = driverTemp
        }
        if let passengerTemp = firstDouble(in: dict, keys: ["passengerTempC", "passengerTemp", "passTemp"]) {
            state.passengerTempC = passengerTemp
        }
        if let rearTemp = firstDouble(in: dict, keys: ["rearTempC", "rearTemp"]) {
            state.rearTempC = rearTemp
        }
        if let interiorTemp = firstDouble(in: dict, keys: ["interiorTempC", "interiorTemp", "cabinTemp"]) {
            state.interiorTempC = interiorTemp
        }
        if let exteriorTemp = firstDouble(in: dict, keys: ["exteriorTempC", "exteriorTemp", "ambientTemp"]) {
            state.exteriorTempC = exteriorTemp
            state.hasConfirmedExteriorTemp = true
        }
        if let pm25 = firstRoundedInt(in: dict, keys: ["pm25", "interiorPM25", "pm25Value"]) {
            state.pm25Micrograms = max(0, pm25)
        }
        if let rearHeat = firstBool(in: dict, keys: ["rearSeatsHeated", "rearSeatHeatStatus"]) {
            state.isRearSeatsHeated = rearHeat
        }
        if let sunshade = firstBool(in: dict, keys: ["panoramicSunshadeClosed", "sunshadeClosed"]) {
            state.isPanoramicSunshadeClosed = sunshade
        }
        if let fragrance = firstBool(in: dict, keys: ["fragranceActive", "fragActive"]) {
            state.isFragranceActive = fragrance
        }
        if let charging = firstBool(in: dict, keys: ["charging", "isCharging", "chargingStatus"]) {
            state.isCharging = charging
        }
        if let chargePort = firstBool(in: dict, keys: ["chargePortOpen", "isChargePortOpen"]) {
            state.isChargePortOpen = chargePort
        }
        if let frunk = firstBool(in: dict, keys: ["frunkOpen", "isFrunkOpen", "hoodOpen"]) {
            state.isFrunkOpen = frunk
        }
        if let tailgate = firstBool(in: dict, keys: ["tailgateOpen", "isTailgateOpen", "trunkOpen"]) {
            state.isTailgateOpen = tailgate
        }
        if let sentry = firstBool(in: dict, keys: ["sentryArmed", "isSentryArmed", "sentryMode"]) {
            state.isSentryArmed = sentry
        }
        if let windows = firstBool(in: dict, keys: ["windowsVented", "isWindowsVented"]) {
            state.isWindowsVented = windows
        }
        if let lat = firstDouble(in: dict, keys: ["latitude", "lat"]),
           let lon = firstDouble(in: dict, keys: ["longitude", "lon", "lng"]),
           lat != 0 || lon != 0 {
            updateLocation(
                latitude: lat,
                longitude: lon,
                previousLocation: previousLocation,
                hadConfirmedPreviousLocation: hadConfirmedPreviousLocation,
                in: &state
            )
        }
    }

    private static func updateLocation(
        latitude lat: Double,
        longitude lon: Double,
        previousLocation: VehicleLocation,
        hadConfirmedPreviousLocation: Bool,
        in state: inout VehicleState
    ) {
        guard VehicleAutomationPolicy.isValidCoordinate(latitude: lat, longitude: lon) else {
            return
        }
        let isNearStockholm = abs(lat - 59.3293) < 0.25 && abs(lon - 18.0686) < 0.40
        let referenceLocation = state.hasConfirmedLocation ? state.location : previousLocation
        let canComparePrevious = state.hasConfirmedLocation || hadConfirmedPreviousLocation
        let isNearPrevious = canComparePrevious
            && abs(lat - referenceLocation.latitude) < 0.0045
            && abs(lon - referenceLocation.longitude) < 0.008
        let locality: String
        if isNearPrevious && !referenceLocation.locality.isEmpty {
            locality = referenceLocation.locality
        } else if isNearStockholm {
            locality = VehicleLocation.stockholmDefault.locality
        } else {
            locality = ""
        }
        state.location = VehicleLocation(
            locality: locality,
            latitude: lat,
            longitude: lon
        )
        state.hasConfirmedLocation = true
    }

    private static func applyNestedZeekrStatus(
        from vehicleStatus: [String: Any],
        to state: inout VehicleState,
        previousLocation: VehicleLocation,
        hadConfirmedPreviousLocation: Bool,
        hasAuthoritativeStatusSoc: inout Bool
    ) {
        let basic = vehicleStatus["basicVehicleStatus"] as? [String: Any]
        if let basic,
           let position = basic["position"] as? [String: Any],
           let lat = firstDouble(in: position, keys: ["latitude", "lat"]),
           let lon = firstDouble(in: position, keys: ["longitude", "lon", "lng"]),
           lat != 0 || lon != 0 {
            updateLocation(
                latitude: lat,
                longitude: lon,
                previousLocation: previousLocation,
                hadConfirmedPreviousLocation: hadConfirmedPreviousLocation,
                in: &state
            )
        } else if let position = vehicleStatus["position"] as? [String: Any],
                  let lat = firstDouble(in: position, keys: ["latitude", "lat"]),
                  let lon = firstDouble(in: position, keys: ["longitude", "lon", "lng"]),
                  lat != 0 || lon != 0 {
            updateLocation(
                latitude: lat,
                longitude: lon,
                previousLocation: previousLocation,
                hadConfirmedPreviousLocation: hadConfirmedPreviousLocation,
                in: &state
            )
        }

        let additional = (vehicleStatus["additionalVehicleStatus"] as? [String: Any]) ?? vehicleStatus

        // Electric Vehicle Status
        if let ev = additional["electricVehicleStatus"] as? [String: Any] {
            let explicitSoc = firstNormalizedPercent(in: ev, keys: ["chargeLevel", "stateOfCharge", "soc", "batteryLevel"])
            if let chargeLevel = explicitSoc,
               (chargeLevel > 0 || state.stateOfChargePercent == 0) {
                state.stateOfChargePercent = chargeLevel
                hasAuthoritativeStatusSoc = true
            }
            if let targetSoc = firstNormalizedPercent(in: ev, keys: ["chargeLimit", "targetSoc", "socLimit"]) {
                state.chargeLimitPercent = min(100, max(50, targetSoc))
            }

            let evDte = firstRoundedInt(in: ev, keys: ["distanceToEmptyOnBatteryOnly", "distanceToEmpty", "remainingRange", "evRange"])
            let basicDte = basic.flatMap { firstRoundedInt(in: $0, keys: ["distanceToEmpty", "distanceToEmptyOnBatteryOnly"]) }
            let resolvedDte: Int? = {
                if let evDte, evDte > 0 { return evDte }
                if let basicDte, basicDte > 0 { return basicDte }
                if state.stateOfChargePercent == 0 {
                    if let evDte, evDte == 0 { return 0 }
                    if let basicDte, basicDte == 0 { return 0 }
                }
                return nil
            }()
            if let dte = resolvedDte {
                state.reportedRangeKm = dte
                if explicitSoc == nil, !hasAuthoritativeStatusSoc, state.stateOfChargePercent == 0, dte > 0 {
                    let inferredSoc = Int((Double(dte) / Double(max(1, state.specs.wltpRangeKm)) * 100.0).rounded())
                    state.stateOfChargePercent = min(100, max(0, inferredSoc))
                }
            }

            let preheatChargerState = parseInt(ev["chargerState"])
            if let preheating = parseBool(ev["hvBatteryPreHeatingActive"]) {
                state.isBatteryPreconditioningActive = preheating || (preheatChargerState == 5)
            } else if let preheatChargerState {
                state.isBatteryPreconditioningActive = (preheatChargerState == 5)
            }

            let acVoltage = parseDouble(ev["chargeUAct"]) ?? 0
            let acCurrent = parseDouble(ev["chargeIAct"]) ?? 0
            let dcVoltage = parseDouble(ev["dcChargePileUAct"]) ?? 0
            let dcCurrent = parseDouble(ev["dcChargePileIAct"]) ?? 0
            let evPower = firstDouble(in: ev, keys: ["chargePower", "chargingPower", "dcChargePower"]) ?? 0
            let hasLiveEvFlow = evPower > 0.1
                || (acVoltage > 10.0 && acCurrent > 0.1)
                || (dcVoltage > 10.0 && dcCurrent > 0.1)

            let evIsChargingBool = parseBool(ev["isCharging"])
            let evChargerStateActive = ev["chargerState"].flatMap(parseChargerActive)
            let hasExplicitZeroEvFlow = (ev["chargeIAct"] != nil || ev["chargeUAct"] != nil)
                && acCurrent <= 0.1
                && dcCurrent <= 0.1
                && evPower <= 0.1

            if hasLiveEvFlow || evIsChargingBool == true {
                state.isCharging = true
            } else if let active = evChargerStateActive {
                state.isCharging = active && !hasExplicitZeroEvFlow
            } else if evIsChargingBool == false {
                state.isCharging = false
            }

            if let chargerStateRaw = ev["chargerState"],
               let mode = parseChargeMode(from: chargerStateRaw, evDict: ev) {
                state.chargeMode = mode
            }

            let connCode = parseInt(ev["statusOfChargerConnection"]) ?? 0
            let dcConnCode = parseInt(ev["dcDcConnectStatus"]) ?? 0
            let chargerStateInt = parseInt(ev["chargerState"]) ?? 0
            let isPluggedIn = state.isCharging
                || (parseBool(ev["isPluggedIn"]) == true)
                || (1...3).contains(connCode)
                || (1...3).contains(dcConnCode)
                || connectedChargerStateCodes.contains(chargerStateInt)
                || acVoltage > 10.0
                || dcVoltage > 10.0
                || hasLiveEvFlow
            let lidAcOpen = parseOneActiveStatus(ev["chargeLidAcStatus"]) == true
            let lidDcAcOpen = parseOneActiveStatus(ev["chargeLidDcAcStatus"]) == true
            let explicitPortOpen = firstBool(in: ev, keys: ["chargePortOpen", "isChargePortOpen"]) == true

            state.isPluggedIn = isPluggedIn

            if isPluggedIn || lidAcOpen || lidDcAcOpen || explicitPortOpen {
                state.isChargePortOpen = true
            } else if ev["chargeLidAcStatus"] != nil
                        || ev["chargeLidDcAcStatus"] != nil
                        || ev["isPluggedIn"] != nil
                        || ev["statusOfChargerConnection"] != nil
                        || ev["chargePortOpen"] != nil
                        || ev["isChargePortOpen"] != nil {
                state.isChargePortOpen = false
            }

            if let minutesToFull = firstRoundedInt(in: ev, keys: ["timeToFullyCharged"]) {
                state.reportedMinutesToFull = (minutesToFull >= 0 && minutesToFull < 2047) ? minutesToFull : nil
            }

            if dcVoltage > 10.0 {
                state.reportedChargeVoltageV = dcVoltage
                if dcVoltage > 450.0 {
                    state.chargeMode = .dc420kW
                }
            } else if acVoltage > 10.0 {
                state.reportedChargeVoltageV = acVoltage
            } else if ev["chargeUAct"] != nil || ev["dcChargePileUAct"] != nil {
                state.reportedChargeVoltageV = nil
            }

            if evPower > 0.1 {
                state.reportedChargePowerKW = evPower
            } else if dcVoltage > 10.0 && dcCurrent > 0.1 {
                state.reportedChargePowerKW = (dcVoltage * dcCurrent) / 1000.0
            } else if acVoltage > 10.0 && acCurrent > 0.1 {
                let phaseFactor = acVoltage >= 300.0 ? sqrt(3.0) : 1.0
                state.reportedChargePowerKW = (phaseFactor * acVoltage * acCurrent) / 1000.0
            } else if !state.isCharging
                        || ev["chargePower"] != nil
                        || ev["chargingPower"] != nil
                        || ev["dcChargePower"] != nil
                        || ev["chargeIAct"] != nil
                        || ev["dcChargePileIAct"] != nil {
                state.reportedChargePowerKW = nil
            }

            if let dischargeRaw = ev["disChargeSts"] {
                if let s = dischargeRaw as? String {
                    state.isV2LActive = s.trimmingCharacters(in: .whitespacesAndNewlines) == "1"
                } else if let active = parseOneActiveStatus(dischargeRaw) {
                    state.isV2LActive = active
                }
            }
        } else if let basic,
                  let basicDte = firstRoundedInt(in: basic, keys: ["distanceToEmpty", "distanceToEmptyOnBatteryOnly"]),
                  (basicDte > 0 || (basicDte == 0 && state.stateOfChargePercent == 0)) {
            state.reportedRangeKm = basicDte
        }

        // Climate Status
        if let climate = additional["climateStatus"] as? [String: Any] {
            if let interior = firstDouble(in: climate, keys: ["interiorTemp", "interiorTemperature", "cabinTemp"]) {
                state.interiorTempC = interior
            }
            if let exterior = firstDouble(in: climate, keys: ["exteriorTemp", "exteriorTemperature", "ambientTemp"]) {
                state.exteriorTempC = exterior
                state.hasConfirmedExteriorTemp = true
            }
            if let driverTemp = firstDouble(in: climate, keys: ["driverTemp", "drvTemp", "drvSetTemp"]) {
                state.driverTempC = driverTemp
            }
            if let passTemp = firstDouble(in: climate, keys: ["passengerTemp", "passTemp", "passSetTemp"]) {
                state.passengerTempC = passTemp
            }
            if let rearTemp = firstDouble(in: climate, keys: ["rearTemp", "rearSetTemp"]) {
                state.rearTempC = rearTemp
            }

            let preClimate = parseBool(climate["preClimateActive"])
            let climateSts = parseOneActiveStatus(climate["climateSts"])
            if preClimate != nil || climateSts != nil {
                state.isClimateActive = (preClimate == true) || (climateSts == true)
            } else if let legacyClimate = firstBool(
                in: climate,
                keys: ["acStatus", "airConditionerStatus", "climateActive"]
            ) {
                state.isClimateActive = legacyClimate
            }

            let winPosKeys = ["winPosDriver", "winPosPassenger", "winPosDriverRear", "winPosPassengerRear"]
            let winStatusKeys = ["winStatusDriver", "winStatusPassenger", "winStatusDriverRear", "winStatusPassengerRear"]
            let winPosValues = winPosKeys.compactMap { parseDouble(climate[$0]) }
            let winStatusValues = winStatusKeys.compactMap { parseDoorOpenStatus(climate[$0]) }
            if !winPosValues.isEmpty || !winStatusValues.isEmpty {
                state.isWindowsVented = winPosValues.contains(where: { $0 > 0 }) || winStatusValues.contains(true)
            }

            if let curtainPos = parseDouble(climate["curtainPos"]), (0.0...100.0).contains(curtainPos) {
                state.isPanoramicSunshadeClosed = curtainPos <= 5.0
            } else if let closed = parseCurtainOpenStatusClosed(climate["curtainOpenStatus"]) {
                state.isPanoramicSunshadeClosed = closed
            } else if let sunshadeClosed = firstBool(in: climate, keys: ["sunCurtainRearClosed", "sunshadeClosed"]) {
                state.isPanoramicSunshadeClosed = sunshadeClosed
            }

            if let steerActive = parseOneActiveStatus(climate["steerWhlHeatingSts"]) {
                if steerActive {
                    let detail = firstInt(in: climate, keys: ["steerWhlHeatingDetail", "steerWhlHeatLevel", "steerWhlHeatingLevel"])
                    if let detail, (1...3).contains(detail) {
                        state.steeringWheelHeatLevel = detail
                    } else if state.steeringWheelHeatLevel == 0 {
                        state.steeringWheelHeatLevel = 2
                    }
                } else {
                    state.steeringWheelHeatLevel = 0
                }
            } else if let steerHeat = firstBool(in: climate, keys: ["steeringWheelHeat"]) {
                state.steeringWheelHeatLevel = steerHeat ? max(1, state.steeringWheelHeatLevel) : 0
            }

            if let defrost = parseOneActiveStatus(climate["defrost"]) {
                state.isDefrostActive = defrost
            } else if let defrost = firstBool(in: climate, keys: ["frontDefrostStatus", "defrostStatus"]) {
                state.isDefrostActive = defrost
            }

            if let frag = firstBool(in: climate, keys: ["fragActive", "fragranceStatus"]) {
                state.isFragranceActive = frag
            }

            if let driverSeat = parseSeatComfort(heatStatus: climate["drvHeatSts"], ventDetail: climate["drvVentDetail"]) {
                state.driverSeatComfort = driverSeat
            }
            if let passengerSeat = parseSeatComfort(heatStatus: climate["passHeatingSts"], ventDetail: climate["passVentDetail"]) {
                state.passengerSeatComfort = passengerSeat
            }

            if let rlHeat = parseInt(climate["rlHeatingSts"]) {
                state.rearLeftSeatHeatLevel = min(3, max(0, rlHeat))
            }
            if let rrHeat = parseInt(climate["rrHeatingSts"]) {
                state.rearRightSeatHeatLevel = min(3, max(0, rrHeat))
            }

            if let pm25 = firstRoundedInt(in: climate, keys: ["pm25", "interiorPM25"]) {
                state.pm25Micrograms = max(0, pm25)
            }
        }

        if let pollution = additional["pollutionStatus"] as? [String: Any],
           let pm25 = firstRoundedInt(in: pollution, keys: ["interiorPM25"]) {
            state.pm25Micrograms = max(0, pm25)
        }

        let safetyDicts: [[String: Any]] = [
            additional["safetyStatus"] as? [String: Any],
            additional["drivingSafetyStatus"] as? [String: Any]
        ].compactMap { $0 }

        var resolvedWindowsFromSafety: Bool?
        for safety in safetyDicts {
            if let lockRaw = safety["centralLockingStatus"] ?? safety["doorLockStatus"],
               let locked = parseCentralLockStatus(lockRaw) {
                state.isLocked = locked
                state.hasConfirmedLockStatus = true
            }
            if let fl = parseDoorOpenStatus(safety["doorOpenStatusDriver"]) { state.doors.frontLeft = fl }
            if let fr = parseDoorOpenStatus(safety["doorOpenStatusPassenger"]) { state.doors.frontRight = fr }
            if let rl = parseDoorOpenStatus(safety["doorOpenStatusDriverRear"]) { state.doors.rearLeft = rl }
            if let rr = parseDoorOpenStatus(safety["doorOpenStatusPassengerRear"]) { state.doors.rearRight = rr }
            if let hood = parseDoorOpenStatus(safety["engineHoodOpenStatus"]) { state.isFrunkOpen = hood }
            if let trunk = parseDoorOpenStatus(safety["trunkOpenStatus"]) { state.isTailgateOpen = trunk }
            if let sentry = firstBool(in: safety, keys: ["sentryStatus", "sentryModeStatus", "sentryArmed"]) {
                state.isSentryArmed = sentry
            }

            let windowKeys = [
                "windowOpenStatusDriver",
                "windowOpenStatusPassenger",
                "windowOpenStatusDriverRear",
                "windowOpenStatusPassengerRear"
            ]
            let windowValues = windowKeys.compactMap { parseDoorOpenStatus(safety[$0]) }
            if !windowValues.isEmpty && resolvedWindowsFromSafety == nil {
                resolvedWindowsFromSafety = windowValues.contains(true)
            }
        }
        if let resolvedWindowsFromSafety {
            state.isWindowsVented = resolvedWindowsFromSafety
        }

        if let maintenance = additional["maintenanceStatus"] as? [String: Any] {
            if let fl = firstTireBar(in: maintenance, keys: ["tyreStatusDriver", "tyrePressureDriver", "tyrePreDriver"]) {
                state.tirePressures.frontLeftBar = fl
            }
            if let fr = firstTireBar(in: maintenance, keys: ["tyreStatusPassenger", "tyrePressurePassenger", "tyrePrePassenger"]) {
                state.tirePressures.frontRightBar = fr
            }
            if let rl = firstTireBar(in: maintenance, keys: ["tyreStatusDriverRear", "tyrePressureDriverRear", "tyrePreDriverRear"]) {
                state.tirePressures.rearLeftBar = rl
            }
            if let rr = firstTireBar(in: maintenance, keys: ["tyreStatusPassengerRear", "tyrePressurePassengerRear", "tyrePrePassengerRear"]) {
                state.tirePressures.rearRightBar = rr
            }
            if let odometer = firstRoundedInt(in: maintenance, keys: ["odometer"]), odometer >= 0 {
                state.odometerKm = odometer
            }
            if let mainBattery = maintenance["mainBatteryStatus"] as? [String: Any],
               let voltage = firstDouble(in: mainBattery, keys: ["voltage"]),
               voltage > 0 {
                state.twelveVoltBatteryV = voltage
            }
        }
    }

    // MARK: Vehicle List Decoder

    public static func parseVehicleList(from data: Data) throws -> [DiscoveredVehicle] {
        let jsonObject: Any
        do {
            jsonObject = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw ZeekrAPIError.decodingFailed(error.localizedDescription)
        }

        if let root = jsonObject as? [String: Any] {
            if let envelopeStatus = inspectEnvelopeStatus(from: root), !isEnvelopeAccepted(envelopeStatus) {
                throw makeRejectionError(code: envelopeStatus.code ?? "ERROR", message: envelopeStatus.message)
            }

            let rawItems: [[String: Any]]
            if let list = root["data"] as? [[String: Any]] {
                rawItems = list
            } else if let dataDict = root["data"] as? [String: Any] {
                if let vehicles = dataDict["vehicles"] as? [[String: Any]] {
                    rawItems = vehicles
                } else if let vehicleList = dataDict["vehicleList"] as? [[String: Any]] {
                    rawItems = vehicleList
                } else if let list = dataDict["list"] as? [[String: Any]] {
                    rawItems = list
                } else if dataDict["vin"] != nil || dataDict["vehicleVin"] != nil {
                    rawItems = [dataDict]
                } else {
                    rawItems = []
                }
            } else if let vehicles = root["vehicles"] as? [[String: Any]] {
                rawItems = vehicles
            } else if root["vin"] != nil || root["vehicleVin"] != nil {
                rawItems = [root]
            } else {
                throw ZeekrAPIError.decodingFailed("Unexpected vehicle list payload structure")
            }

            return rawItems.compactMap(parseDiscoveredVehicle(from:))
        }

        if let topLevelArray = jsonObject as? [[String: Any]] {
            return topLevelArray.compactMap(parseDiscoveredVehicle(from:))
        }

        throw ZeekrAPIError.decodingFailed("Expected JSON object or array for vehicle list")
    }

    private static func parseDiscoveredVehicle(from dict: [String: Any]) -> DiscoveredVehicle? {
        guard let vin = firstString(in: dict, keys: ["vin", "vehicleVin", "VIN"]) else {
            return nil
        }

        let explicitModelName = firstString(in: dict, keys: ["modelName", "vehicleModelName", "model", "vehicleName", "name", "nickName"])
        let appModelCode = firstString(in: dict, keys: ["appModelCode", "appInnerCode"])
        let modelName: String
        if let explicitModelName {
            modelName = explicitModelName
        } else if let appModelCode {
            if appModelCode.uppercased().hasPrefix("CX1E") {
                modelName = "Zeekr 7X (\(appModelCode))"
            } else {
                modelName = "Zeekr (\(appModelCode))"
            }
        } else {
            modelName = "Zeekr 7X"
        }

        return DiscoveredVehicle(
            vin: vin,
            modelName: modelName,
            plateNumber: firstString(in: dict, keys: ["plateNumber", "plateNo", "licensePlate", "plate"]),
            series: firstString(in: dict, keys: ["series", "vehicleSeries", "seriesName", "appModelCode", "appInnerCode"]),
            osVersion: firstString(in: dict, keys: ["displayOSVersion", "osVersion", "softwareVersion"])
        )
    }

    // MARK: Primitive Extraction Helpers

    private static func isJSONBoolean(_ raw: Any?) -> Bool {
        guard let num = raw as? NSNumber else { return false }
        return CFGetTypeID(num) == CFBooleanGetTypeID()
    }

    private static func nonEmptyString(_ raw: Any?) -> String? {
        guard let str = raw as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func firstString(in dict: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = nonEmptyString(dict[key]) { return value }
        }
        return nil
    }

    private static func firstStringOrIntString(in dict: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = nonEmptyString(dict[key]) { return value }
            if isJSONBoolean(dict[key]) { continue }
            if let intVal = dict[key] as? Int { return String(intVal) }
            if let int64Val = dict[key] as? Int64 { return String(int64Val) }
        }
        return nil
    }

    private static func firstDouble(in dict: [String: Any], keys: [String]) -> Double? {
        for key in keys {
            if let d = parseDouble(dict[key]) { return d }
        }
        return nil
    }

    private static func firstInt(in dict: [String: Any], keys: [String]) -> Int? {
        for key in keys {
            if let i = parseInt(dict[key]) { return i }
        }
        return nil
    }

    /// Rounded integer extractor for continuous telemetry fields (SoC, charge limit, range,
    /// minutes to full, PM2.5, odometer). Discrete status/enum codes continue to use `parseInt`.
    internal static func firstRoundedInt(in dict: [String: Any], keys: [String]) -> Int? {
        guard let d = firstDouble(in: dict, keys: keys) else { return nil }
        return Int(exactly: d.rounded())
    }

    /// Normalizes percentage fields that EU TSP may report as either `0...100` or tenths `0...1000`
    /// (for example `"785"` -> `79`, `"800"` -> `80`).
    private static func firstNormalizedPercent(in dict: [String: Any], keys: [String]) -> Int? {
        guard let raw = firstDouble(in: dict, keys: keys) else { return nil }
        let normalized = (raw > 100.0 && raw <= 1000.0) ? (raw / 10.0) : raw
        guard let rounded = Int(exactly: normalized.rounded()) else { return nil }
        return min(100, max(0, rounded))
    }

    /// Strict integer parser rejecting booleans, non-finite values, and fractional values (e.g. `"2.7"`).
    public static func parseInt(_ raw: Any?) -> Int? {
        guard let raw, !(raw is NSNull), !isJSONBoolean(raw) else { return nil }
        if let i = raw as? Int { return i }
        if let i64 = raw as? Int64 { return Int(exactly: i64) }
        if let s = raw as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            if let exact = Int(trimmed) { return exact }
            if let d = Double(trimmed), d.isFinite, d.rounded(.towardZero) == d {
                return Int(exactly: d)
            }
            return nil
        }
        if let d = parseDouble(raw), d.rounded(.towardZero) == d {
            return Int(exactly: d)
        }
        return nil
    }

    private static func parseDouble(_ raw: Any?) -> Double? {
        guard let raw, !(raw is NSNull), !isJSONBoolean(raw) else { return nil }
        switch raw {
        case let d as Double:
            return d.isFinite ? d : nil
        case let i as Int:
            return Double(i)
        case let n as NSNumber:
            let d = n.doubleValue
            return d.isFinite ? d : nil
        case let s as String:
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let d = Double(trimmed), d.isFinite else { return nil }
            return d
        default:
            return nil
        }
    }

    private static func firstBool(in dict: [String: Any], keys: [String]) -> Bool? {
        for key in keys {
            if let b = parseBool(dict[key]) { return b }
        }
        return nil
    }

    private static func parseBool(_ raw: Any?) -> Bool? {
        guard let raw, !(raw is NSNull) else { return nil }
        if isJSONBoolean(raw), let num = raw as? NSNumber { return num.boolValue }
        if let i = raw as? Int { return i != 0 }
        if let s = raw as? String {
            switch s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "1", "true", "yes", "on", "active", "open", "opened", "locked", "armed", "charging":
                return true
            case "0", "false", "no", "off", "inactive", "closed", "close", "unlocked", "disarmed", "idle", "stopped":
                return false
            default:
                return nil
            }
        }
        return nil
    }

    /// Unified parser for Zeekr `CX1E-EU` tri-state flags where `1` = true and `0`/`2` = false.
    private static func parseTriStateFlag(
        _ raw: Any?,
        trueTokens: Set<String>,
        falseTokens: Set<String>
    ) -> Bool? {
        guard let raw, !(raw is NSNull) else { return nil }
        if isJSONBoolean(raw), let num = raw as? NSNumber { return num.boolValue }
        if let i = raw as? Int {
            if i == 1 { return true }
            if i == 0 || i == 2 { return false }
            return nil
        }
        if let s = raw as? String {
            let lower = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if trueTokens.contains(lower) { return true }
            if falseTokens.contains(lower) { return false }
        }
        return nil
    }

    private static func parseOneActiveStatus(_ raw: Any?) -> Bool? {
        parseTriStateFlag(
            raw,
            trueTokens: ["1", "true", "on", "active", "open", "opened", "armed"],
            falseTokens: ["0", "2", "false", "off", "inactive", "closed", "close", "disarmed"]
        )
    }

    private static func parseCentralLockStatus(_ raw: Any?) -> Bool? {
        parseTriStateFlag(
            raw,
            trueTokens: ["1", "locked", "true"],
            falseTokens: ["0", "2", "unlocked", "false"]
        )
    }

    private static func parseDoorOpenStatus(_ raw: Any?) -> Bool? {
        parseTriStateFlag(
            raw,
            trueTokens: ["1", "open", "opened", "true"],
            falseTokens: ["0", "2", "closed", "close", "false"]
        )
    }

    private static func parseCurtainOpenStatusClosed(_ raw: Any?) -> Bool? {
        if let code = parseInt(raw) {
            if code == 1 { return true }
            if code == 2 { return false }
            return nil
        }
        if let s = raw as? String {
            switch s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "closed", "close": return true
            case "open", "opened": return false
            default: return nil
            }
        }
        return nil
    }

    private static func parseChargerActive(_ raw: Any) -> Bool? {
        if raw is NSNull { return nil }
        if isJSONBoolean(raw), let num = raw as? NSNumber { return num.boolValue }
        if let i = raw as? Int {
            if activeChargingStateCodes.contains(i) { return true }
            if i == 0 || i == 3 || i == 4 || i == 5 || i == 6 || i == 26 { return false }
            return nil
        }
        if let s = raw as? String {
            let lower = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let i = Int(lower) {
                if activeChargingStateCodes.contains(i) { return true }
                if i == 0 || i == 3 || i == 4 || i == 5 || i == 6 || i == 26 { return false }
                return nil
            }
            if lower.contains("charging") && !lower.contains("not") { return true }
            if lower.contains("idle") || lower.contains("unplug") || lower.contains("stop") || lower.contains("complete") {
                return false
            }
        }
        return nil
    }

    private static func parseSeatComfort(heatStatus: Any?, ventDetail: Any?) -> SeatComfortState? {
        let heat = parseInt(heatStatus)
        let vent = parseInt(ventDetail)
        guard heat != nil || vent != nil else { return nil }

        if let heat {
            switch heat {
            case 1: return .heating1
            case 2: return .heating2
            case 3: return .heating3
            default: break
            }
        }
        if let vent {
            switch vent {
            case 1: return .ventilation1
            case 2: return .ventilation2
            case 3: return .ventilation3
            default: break
            }
        }
        return .off
    }

    private static func parseChargeMode(from raw: Any, evDict: [String: Any]) -> ChargeMode? {
        if let power = firstDouble(in: evDict, keys: ["chargePower", "chargingPower", "dcChargePower"]), power > 25 {
            return .dc420kW
        }
        if let dcVoltage = parseDouble(evDict["dcChargePileUAct"]), dcVoltage > 450 {
            return .dc420kW
        }
        if !isJSONBoolean(raw), let i = raw as? Int, i == 15 {
            return .dc420kW
        }
        if let s = raw as? String {
            let lower = s.lowercased()
            if lower.contains("dc") || lower.contains("fast") || lower == "15" { return .dc420kW }
            if lower.contains("ac") { return .ac22kW }
        }
        return nil
    }

    private static func firstTireBar(in dict: [String: Any], keys: [String]) -> Double? {
        guard let rawValue = firstDouble(in: dict, keys: keys), rawValue > 0 else { return nil }
        if rawValue > 20.0 {
            return rawValue.rounded() / 100.0
        }
        if rawValue >= 0.5 && rawValue <= 6.0 {
            return (rawValue * 100.0).rounded() / 100.0
        }
        return nil
    }

    private static func decodeJWTPayload(from token: String) -> [String: Any]? {
        let stripped = token.hasPrefix("Bearer ")
            ? String(token.dropFirst("Bearer ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            : token.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = stripped.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var base64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: base64),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return nil
        }
        return json
    }

    private static func extractJWTUserId(from token: String) -> String? {
        guard let json = decodeJWTPayload(from: token) else { return nil }
        return firstStringOrIntString(in: json, keys: ["userId", "user_id", "uid"])
    }

    private static func extractJWTExpiration(from token: String) -> Date? {
        guard let json = decodeJWTPayload(from: token),
              let exp = parseDouble(json["exp"]),
              exp > 1_000_000_000
        else {
            return nil
        }
        return Date(timeIntervalSince1970: exp)
    }
}

// MARK: - Live EU TSP Wire DTOs

struct CheckUserV2RequestDTO: Encodable {
    let checkType: String
    let email: String
}

struct LoginByEmailEncryptRequestDTO: Encodable {
    let code: String
    let codeId: String
    let email: String
    let password: String
}

struct TSPCodeLoginRequestDTO: Encodable {
    let identifier: String
    let identityType: Int
    let loginDeviceId: String
    let loginDeviceJgId: String
    let loginDeviceType: Int
    let loginPhoneBrand: String
    let loginPhoneModel: String
    let loginSystem: String
}

struct RefreshTokenRequestDTO: Encodable {
    let refreshToken: String
}

struct RemoteControlRequestDTO: Encodable {
    let command: String
    let serviceId: String
    let setting: ZeekrCommandSetting
}

struct EcarxControlRequestDTO: Encodable {
    let command: String
    let creator: String
    let operationScheduling: [String: Int]
    let serviceId: String
    let serviceParameters: [ZeekrServiceParameter]
    let timestamp: String
    let userId: String
}

struct AppHeartbeatRequestDTO: Encodable {
    let deviceId: String
    let deviceType: Int
    let hbType: Int
    let ts: Int64
}

struct SetChargingPlanRequestDTO: Encodable {
    let bcCycleActive: Bool
    let bcTempActive: Bool
    let command: String
    let endTime: String?
    let scheduledTime: String
    let startTime: String?
    let target: String
    let timerId: String
}

struct SetTravelPlanRequestDTO: Encodable {
    let ac: String
    let btActive: Bool
    let btTempActive: Bool
    let bw: String
    let bwl: String
    let command: String
    let scheduleList: [[String: String]]
    let scheduledTime: String
    let timerId: String
}
