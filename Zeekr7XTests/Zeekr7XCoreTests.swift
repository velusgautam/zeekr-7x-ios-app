import CryptoKit
import Security
import XCTest
@testable import Zeekr7X

final class Zeekr7XCoreTests: XCTestCase {

    // MARK: - 2026 Zeekr 7X Privilege AWD Specs & Telemetry

    func testDefault2026PrivilegeAWDSpecs() {
        let state = VehicleState.defaultMock

        XCTAssertEqual(state.specs.modelYear, 2026)
        XCTAssertEqual(state.specs.modelName, "Zeekr 7X")
        XCTAssertEqual(state.specs.trimName, "Privilege AWD")
        XCTAssertEqual(state.specs.batteryChemistry, "NMC")
        XCTAssertEqual(state.specs.grossBatteryKWh, 100.0)
        XCTAssertEqual(state.specs.usableBatteryKWh, 94.0)
        XCTAssertEqual(state.specs.wltpRangeKm, 543)
        XCTAssertEqual(state.specs.maxACPowerKW, 22.0)
        XCTAssertEqual(state.specs.maxDCPowerKW, 420.0)
        XCTAssertEqual(state.specs.maxV2LPowerKW, 3.3)
        XCTAssertEqual(state.specs.maxPowerKW, 475)
        XCTAssertEqual(state.specs.maxHorsepower, 639)
        XCTAssertEqual(state.specs.maxTorqueNm, 710)
        XCTAssertEqual(state.specs.zeroToHundredSeconds, 3.8, accuracy: 0.001)
        XCTAssertEqual(state.specs.tireSize, "265/40R21")
        XCTAssertEqual(state.specs.frunkVolumeLiters, 42)
        XCTAssertEqual(state.specs.tailgateVolumeLiters, 539)
    }

    func testRangeAndChargingEstimates() {
        var state = VehicleState.defaultMock
        XCTAssertEqual(state.stateOfChargePercent, 78)
        XCTAssertEqual(state.estimatedRangeKm, 424)
        XCTAssertEqual(state.liveChargePowerLabel, "0.0 kW")
        XCTAssertEqual(state.estimatedTimeToLimitLabel, "--")

        // Active charging without telemetry must show "--" instead of fabricated 22 kW / 362 kW values
        state.isCharging = true
        state.chargeMode = .ac22kW
        state.reportedChargePowerKW = nil
        state.reportedChargeVoltageV = nil
        state.reportedMinutesToFull = nil
        XCTAssertEqual(state.liveChargePowerKW, 0.0)
        XCTAssertEqual(state.liveChargePowerLabel, "--")
        XCTAssertEqual(state.liveChargeVoltageLabel, "--")
        XCTAssertNil(state.estimatedMinutesToLimit)
        XCTAssertEqual(state.estimatedTimeToLimitLabel, "--")
        XCTAssertEqual(state.chargingNavSubtitle, "Charging · Limit 80%")
        XCTAssertEqual(state.homeStatusSubtitle, "Charging")

        // Real AC telemetry reported
        state.reportedChargePowerKW = 11.0
        state.reportedChargeVoltageV = 400.0
        XCTAssertEqual(state.liveChargePowerKW, 11.0)
        XCTAssertEqual(state.liveChargePowerLabel, "11.0 kW")
        XCTAssertEqual(state.liveChargeVoltageLabel, "400 V 3P")
        XCTAssertEqual(state.estimatedMinutesToLimit, 10)
        XCTAssertEqual(state.chargingNavSubtitle, "Charging · 11.0 kW · Limit 80%")
        XCTAssertEqual(state.homeStatusSubtitle, "Charging · 11.0 kW")

        // Real DC telemetry reported
        state.chargeMode = .dc420kW
        state.reportedChargePowerKW = 362.0
        state.reportedChargeVoltageV = 812.0
        XCTAssertEqual(state.liveChargePowerLabel, "362 kW")
        XCTAssertEqual(state.liveChargeVoltageLabel, "812 V DC")
        XCTAssertEqual(state.estimatedMinutesToLimit, 2)
    }

    func testEstimatedTimeToLimitFormatting() {
        var state = VehicleState.defaultMock
        state.isCharging = true

        state.reportedMinutesToFull = nil
        state.reportedChargePowerKW = nil
        XCTAssertEqual(state.estimatedTimeToLimitLabel, "--")

        let cases: [(minutes: Int, expected: String)] = [
            (0, "0 min"),
            (45, "45 min"),
            (59, "59 min"),
            (60, "1h"),
            (61, "1h 1m"),
            (120, "2h"),
            (154, "2h 34m")
        ]
        for (minutes, expected) in cases {
            state.reportedMinutesToFull = minutes
            XCTAssertEqual(state.estimatedTimeToLimitLabel, expected, "Unexpected formatting for \(minutes) minutes")
        }
    }

    func testScheduledChargingPlanWireFormatAndReadback() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 12, minute: 0, second: 0))!

        // Later today stays on same date
        let laterMs = ZeekrEUTSPClient.nextScheduledTimestampMs(forHHMM: "15:30", now: now, calendar: calendar)
        let laterExpected = calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 15, minute: 30, second: 0))!
        XCTAssertEqual(laterMs, String(Int64(laterExpected.timeIntervalSince1970 * 1000.0)))

        // Earlier or equal time advances to tomorrow
        let earlierMs = ZeekrEUTSPClient.nextScheduledTimestampMs(forHHMM: "01:15", now: now, calendar: calendar)
        let earlierExpected = calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 1, minute: 15, second: 0))!
        XCTAssertEqual(earlierMs, String(Int64(earlierExpected.timeIntervalSince1970 * 1000.0)))

        let equalMs = ZeekrEUTSPClient.nextScheduledTimestampMs(forHHMM: "12:00", now: now, calendar: calendar)
        let equalExpected = calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 12, minute: 0, second: 0))!
        XCTAssertEqual(equalMs, String(Int64(equalExpected.timeIntervalSince1970 * 1000.0)))

        // Enabled plan includes non-empty future scheduledTime, startTime, endTime, custom timerId & target
        let enabledPlan = ChargingSchedulePlan(
            isEnabled: true,
            startTime: "01:15",
            endTime: "06:45",
            bcCycleActive: false,
            bcTempActive: false,
            target: "1",
            timerId: "7",
            scheduledTime: "1000000000000"
        )
        let enabledBody = try ZeekrEUTSPClient.buildChargingPlanRequestBody(for: enabledPlan, now: now, calendar: calendar)
        let enabledJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: enabledBody) as? [String: Any])
        XCTAssertEqual(enabledJSON["command"] as? String, "start")
        XCTAssertEqual(enabledJSON["startTime"] as? String, "01:15")
        XCTAssertEqual(enabledJSON["endTime"] as? String, "06:45")
        XCTAssertEqual(enabledJSON["target"] as? String, "1")
        XCTAssertEqual(enabledJSON["timerId"] as? String, "7")
        XCTAssertEqual(enabledJSON["scheduledTime"] as? String, earlierMs)

        // Disabled plan omits startTime and endTime and retains non-empty scheduledTime
        var disabledPlan = enabledPlan
        disabledPlan.isEnabled = false
        let disabledBody = try ZeekrEUTSPClient.buildChargingPlanRequestBody(for: disabledPlan, now: now, calendar: calendar)
        let disabledJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: disabledBody) as? [String: Any])
        XCTAssertEqual(disabledJSON["command"] as? String, "stop")
        XCTAssertNil(disabledJSON["startTime"])
        XCTAssertNil(disabledJSON["endTime"])
        XCTAssertEqual(disabledJSON["scheduledTime"] as? String, "1000000000000")

        // Readback preserves target, timerId, and scheduledTime
        let readbackData = Data("""
        {
          "code": "000000",
          "data": {
            "command": "start",
            "startTime": "22:30",
            "endTime": "06:00",
            "target": "1",
            "timerId": "5",
            "scheduledTime": "1798330500000"
          }
        }
        """.utf8)
        let parsed = ZeekrEUTSPClient.parseEUTSPPayloads(chargingPlanData: readbackData)
        XCTAssertTrue(parsed.chargingPlan.isEnabled)
        XCTAssertEqual(parsed.chargingPlan.startTime, "22:30")
        XCTAssertEqual(parsed.chargingPlan.endTime, "06:00")
        XCTAssertEqual(parsed.chargingPlan.target, "1")
        XCTAssertEqual(parsed.chargingPlan.timerId, "5")
        XCTAssertEqual(parsed.chargingPlan.scheduledTime, "1798330500000")
    }

    func testDoorGeometryAndSeatComfortCycling() {
        XCTAssertEqual(DoorPosition.frontLeft.openRotationDegrees, 42)
        XCTAssertEqual(DoorPosition.rearLeft.openRotationDegrees, 42)
        XCTAssertEqual(DoorPosition.frontRight.openRotationDegrees, -42)
        XCTAssertEqual(DoorPosition.rearRight.openRotationDegrees, -42)

        var seat = SeatComfortState.off
        let expected: [SeatComfortState] = [
            .heating1, .heating2, .heating3,
            .ventilation1, .ventilation2, .ventilation3, .off
        ]
        for target in expected {
            seat = seat.next
            XCTAssertEqual(seat, target)
        }
    }

    func testSuspensionHeightOffsets() {
        XCTAssertEqual(SuspensionHeight.entry.millimeterOffset, -20)
        XCTAssertEqual(SuspensionHeight.standard.millimeterOffset, 0)
        XCTAssertEqual(SuspensionHeight.high.millimeterOffset, 25)
        XCTAssertEqual(SuspensionHeight.offroad.millimeterOffset, 45)
        XCTAssertEqual(SuspensionHeight.offroad.next, .entry)
    }

    // MARK: - EU TSP Request Signing (HMAC-SHA256)

    func testHost1AndHost2RequestSigningIsDeterministic() {
        var host1Request = URLRequest(url: URL(string: "https://gateway-pub-azure.zeekr.eu/zeekr-cuc-idaas/user/tspCode?tspClientId=abc")!)
        host1Request.httpMethod = "GET"
        ZeekrRequestSigner.applyHost1HMACHeaders(
            to: &host1Request,
            accessKey: "test-access-key",
            secretKey: "test-secret-key-never-commit",
            countryCode: "SE",
            authToken: "sample-token",
            gmtDate: "Fri, 26 Dec 2026 12:00:00 GMT"
        )
        var host1Repeat = URLRequest(url: URL(string: "https://gateway-pub-azure.zeekr.eu/zeekr-cuc-idaas/user/tspCode?tspClientId=abc")!)
        host1Repeat.httpMethod = "GET"
        ZeekrRequestSigner.applyHost1HMACHeaders(
            to: &host1Repeat,
            accessKey: "test-access-key",
            secretKey: "test-secret-key-never-commit",
            countryCode: "SE",
            authToken: "sample-token",
            gmtDate: "Fri, 26 Dec 2026 12:00:00 GMT"
        )
        XCTAssertEqual(host1Request.value(forHTTPHeaderField: "X-HMAC-SIGNATURE"), host1Repeat.value(forHTTPHeaderField: "X-HMAC-SIGNATURE"))
        XCTAssertEqual(host1Request.value(forHTTPHeaderField: "X-HMAC-ALGORITHM"), "hmac-sha256")
        XCTAssertEqual(host1Request.value(forHTTPHeaderField: "X-HMAC-ACCESS-KEY"), "test-access-key")
        XCTAssertEqual(host1Request.value(forHTTPHeaderField: "authorization"), "sample-token")

        var host2Request = URLRequest(url: URL(string: "https://eu-snc-tsp-api-gw.zeekrlife.com/ms-remote-control/v1.0/remoteControl/control")!)
        host2Request.httpMethod = "POST"
        host2Request.httpBody = Data(#"{"serviceId":"RDL","command":"start"}"#.utf8)
        ZeekrRequestSigner.applyHost2AppSigHeaders(
            to: &host2Request,
            prodSecret: "test-prod-secret",
            appId: "zeekr-eu-ios-test",
            bearerToken: "sample-bearer",
            encryptedVIN: "ENCRYPTED_VIN_B64",
            deviceId: "device-001",
            timestampMs: 1_765_280_000_000,
            nonce: "fixed-nonce-001"
        )
        XCTAssertFalse((host2Request.value(forHTTPHeaderField: "X-SIGNATURE") ?? "").isEmpty)
        XCTAssertEqual(host2Request.value(forHTTPHeaderField: "X-APP-ID"), "zeekr-eu-ios-test")
        XCTAssertEqual(host2Request.value(forHTTPHeaderField: "X-TIMESTAMP"), "1765280000000")
        XCTAssertEqual(host2Request.value(forHTTPHeaderField: "X-PROJECT-ID"), "ZEEKR_EU")
        XCTAssertEqual(host2Request.value(forHTTPHeaderField: "authorization"), "sample-bearer")
        XCTAssertEqual(host2Request.value(forHTTPHeaderField: "X-VIN"), "ENCRYPTED_VIN_B64")
    }

    func testLiveClientRequiresSecrets() async {
        let client = ZeekrEUTSPClient(
            configuration: .productionEU,
            secrets: nil
        )
        do {
            _ = try await client.fetchVehicleStatus(vin: "L6T79T2E5SN000001")
            XCTFail("Expected missingSigningSecrets error")
        } catch let error as ZeekrAPIError {
            XCTAssertEqual(error, .missingSigningSecrets)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    // MARK: - Mock API Client Command Dispatch

    func testMockAPIClientCommandsAndStateSync() async throws {
        let client = MockZeekrAPIClient(simulatedLatencyNanoseconds: 0)
        let vin = "L6T79T2E5SN000001"

        let (afterUnlock, unlockReceipt) = try await client.sendCommand(.setLocked(false), vin: vin)
        XCTAssertFalse(afterUnlock.isLocked)
        XCTAssertEqual(unlockReceipt.message, "Zeekr 7X Unlocked")

        let (afterTemp, tempReceipt) = try await client.sendCommand(.setTargetTemperature(celsius: 22.5), vin: vin)
        XCTAssertEqual(afterTemp.driverTempC, 22.5)
        XCTAssertEqual(tempReceipt.message, "Cabin Target 22.5°C")

        let (afterSunshade, _) = try await client.sendCommand(.setPanoramicSunshade(closed: true), vin: vin)
        XCTAssertTrue(afterSunshade.isPanoramicSunshadeClosed)

        let (afterLimit, limitReceipt) = try await client.sendCommand(.setChargeLimit(percent: 90), vin: vin)
        XCTAssertEqual(afterLimit.chargeLimitPercent, 90)
        XCTAssertEqual(limitReceipt.message, "Charge Limit Set to 90%")

        let (afterCharge, _) = try await client.sendCommand(.setCharging(active: true), vin: vin)
        XCTAssertTrue(afterCharge.isCharging)
        XCTAssertTrue(afterCharge.isChargePortOpen)
    }

    func testRemoteControlPayloadsUseServiceParametersArray() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]

        let unlock = ZeekrCommandPayload.from(.setLocked(false))
        XCTAssertEqual(unlock.serviceId, "RDU")
        XCTAssertEqual(unlock.command, "start")
        XCTAssertEqual(unlock.serviceParameters, [ZeekrServiceParameter(key: "door", value: "all")])
        let unlockSettingJSON = String(decoding: try encoder.encode(unlock.setting), as: UTF8.self)
        XCTAssertEqual(unlockSettingJSON, #"{"serviceParameters":[{"key":"door","value":"all"}]}"#)

        let lock = ZeekrCommandPayload.from(.setLocked(true))
        XCTAssertEqual(lock.serviceId, "RDL")
        XCTAssertEqual(lock.command, "start")

        let chargeLimit = ZeekrCommandPayload.from(.setChargeLimit(percent: 85))
        XCTAssertEqual(chargeLimit.serviceId, "RCS")
        XCTAssertEqual(chargeLimit.command, "start")
        XCTAssertEqual(
            chargeLimit.serviceParameters,
            [
                ZeekrServiceParameter(key: "soc", value: "850"),
                ZeekrServiceParameter(key: "rcs.setting", value: "1"),
                ZeekrServiceParameter(key: "altCurrent", value: "1")
            ]
        )

        let climateOn = ZeekrCommandPayload.from(.setClimate(true))
        XCTAssertEqual(climateOn.serviceId, "ZAF")
        XCTAssertEqual(climateOn.command, "start")
        XCTAssertEqual(climateOn.serviceParameters.first, ZeekrServiceParameter(key: "AC", value: "true"))

        let wheelL3 = ZeekrCommandPayload.from(.setSteeringWheelHeat(level: 3))
        XCTAssertEqual(wheelL3.serviceId, "ZAF")
        XCTAssertEqual(wheelL3.command, "start")
        XCTAssertEqual(
            wheelL3.serviceParameters,
            [
                ZeekrServiceParameter(key: "SW", value: "true"),
                ZeekrServiceParameter(key: "SW.level", value: "3")
            ]
        )

        let rearRightL2 = ZeekrCommandPayload.from(.setSeatComfort(zone: .rearRight, state: .heating2))
        XCTAssertEqual(rearRightL2.serviceId, "ZAF")
        XCTAssertEqual(rearRightL2.command, "start")
        XCTAssertEqual(
            rearRightL2.serviceParameters,
            [
                ZeekrServiceParameter(key: "SH.29", value: "true"),
                ZeekrServiceParameter(key: "SH.29.level", value: "2")
            ]
        )
    }

    func testChargingAndChargePortTelemetryDetection() {
        // 1. Unplugged
        let unpluggedStatus = Data(#"""
        {"data":{"additionalVehicleStatus":{"electricVehicleStatus":{"isCharging":false,"isPluggedIn":false,"statusOfChargerConnection":"0","chargeLidAcStatus":"2","chargeLidDcAcStatus":"2","dcDcConnectStatus":"0","chargeSts":"0","chargerState":"0","chargeIAct":"0.0","chargeUAct":"0.0"}}}}
        """#.utf8)
        let unpluggedQRVS = Data(#"""
        {"data":{"chargerState":"0","chargeVoltage":"0.0","chargeCurrent":"0.0","chargePower":"0.0"}}
        """#.utf8)
        let unplugged = ZeekrEUTSPClient.parseEUTSPPayloads(
            statusData: unpluggedStatus,
            chargingStatusData: unpluggedQRVS
        )
        XCTAssertEqual(unplugged.chargingState, .unplugged)
        XCTAssertFalse(unplugged.isCharging)
        XCTAssertFalse(unplugged.isPluggedIn)
        XCTAssertFalse(unplugged.isChargePortOpen)

        // 1b. Charge port lid open only (unplugged)
        let lidOpenStatus = Data(#"""
        {"data":{"additionalVehicleStatus":{"electricVehicleStatus":{"isCharging":false,"isPluggedIn":false,"statusOfChargerConnection":"0","chargeLidAcStatus":"2","chargeLidDcAcStatus":"1","dcDcConnectStatus":"0","chargeSts":"0","chargerState":"0","chargeIAct":"0.0","chargeUAct":"0.0"}}}}
        """#.utf8)
        let lidOpen = ZeekrEUTSPClient.parseEUTSPPayloads(
            statusData: lidOpenStatus,
            chargingStatusData: unpluggedQRVS
        )
        XCTAssertEqual(lidOpen.chargingState, .unplugged)
        XCTAssertFalse(lidOpen.isCharging)
        XCTAssertFalse(lidOpen.isPluggedIn)
        XCTAssertTrue(lidOpen.isChargePortOpen)
        XCTAssertTrue(lidOpen.chargingNavSubtitle.contains("Port Open"))

        // 1c. Partial/invalid connection codes 8/9/10 must NOT mark cable connected
        for partialCode in ["8", "9", "10"] {
            let partialStatus = Data(#"""
            {"data":{"additionalVehicleStatus":{"electricVehicleStatus":{"isCharging":false,"isPluggedIn":false,"statusOfChargerConnection":"\#(partialCode)","dcDcConnectStatus":"\#(partialCode)","chargeLidAcStatus":"2","chargeLidDcAcStatus":"2","chargerState":"0"}}}}
            """#.utf8)
            let partial = ZeekrEUTSPClient.parseEUTSPPayloads(statusData: partialStatus)
            XCTAssertFalse(partial.isPluggedIn, "Connection code \(partialCode) must not report plugged in")
            XCTAssertFalse(partial.isCharging)
            XCTAssertFalse(partial.isChargePortOpen)
        }

        // 2. Cable Connected · Charging Stopped (actual CX1E-EU payload with dcChargeIAct=-1638.0 and timeToFullyCharged=2047)
        let pausedStatus = Data(#"""
        {"data":{"additionalVehicleStatus":{"electricVehicleStatus":{"chargeLevel":"84.0","isCharging":false,"isPluggedIn":false,"statusOfChargerConnection":"1","chargeLidAcStatus":"2","chargeLidDcAcStatus":"1","dcDcConnectStatus":"0","chargeSts":"3","chargerState":"4","dcChargeIAct":"-1638.0","timeToFullyCharged":"2047","chargeIAct":"0.0","chargeUAct":"0.0"}}}}
        """#.utf8)
        let pausedQRVS = Data(#"""
        {"data":{"chargerState":"4","chargeVoltage":"0.0","chargeCurrent":"0.0","chargePower":"0.0"}}
        """#.utf8)
        let pausedSoc = Data(#"""
        {"data":{"soc":"900"}}
        """#.utf8)
        let paused = ZeekrEUTSPClient.parseEUTSPPayloads(
            statusData: pausedStatus,
            latestSocData: pausedSoc,
            chargingStatusData: pausedQRVS
        )
        XCTAssertEqual(paused.chargingState, .connectedPaused)
        XCTAssertFalse(paused.isCharging)
        XCTAssertTrue(paused.isPluggedIn)
        XCTAssertTrue(paused.isChargePortOpen)
        XCTAssertNil(paused.reportedMinutesToFull)

        // 3. Actively Charging
        let chargingStatus = Data(#"""
        {"data":{"additionalVehicleStatus":{"electricVehicleStatus":{"chargeLevel":"84.0","isCharging":true,"isPluggedIn":true,"statusOfChargerConnection":"3","chargeLidAcStatus":"2","chargeLidDcAcStatus":"1","dcDcConnectStatus":"0","chargeSts":"2","chargerState":"25","chargeIAct":"16.0","chargeUAct":"230.0"}}}}
        """#.utf8)
        let chargingQRVS = Data(#"""
        {"data":{"chargerState":"25","chargeVoltage":"230.0","chargeCurrent":"16.0","chargePower":"11.0"}}
        """#.utf8)
        let charging = ZeekrEUTSPClient.parseEUTSPPayloads(
            statusData: chargingStatus,
            latestSocData: pausedSoc,
            chargingStatusData: chargingQRVS
        )
        XCTAssertEqual(charging.chargingState, .charging)
        XCTAssertTrue(charging.isCharging)
        XCTAssertTrue(charging.isPluggedIn)
        XCTAssertTrue(charging.isChargePortOpen)
        XCTAssertEqual(charging.reportedChargePowerKW ?? 0, 11.0, accuracy: 0.01)

        // 4. Active chargerState codes 24/25/28/30 override unreliable ev.isCharging=false when no explicit 0A reading
        for activeCode in ["24", "25", "28", "30"] {
            let activeStatus = Data(#"""
            {"data":{"additionalVehicleStatus":{"electricVehicleStatus":{"isCharging":false,"statusOfChargerConnection":"3","chargeLidDcAcStatus":"1","chargerState":"\#(activeCode)"}}}}
            """#.utf8)
            let parsedActive = ZeekrEUTSPClient.parseEUTSPPayloads(statusData: activeStatus)
            XCTAssertTrue(parsedActive.isCharging, "chargerState \(activeCode) should parse as active charging")
            XCTAssertTrue(parsedActive.isPluggedIn)
            XCTAssertTrue(parsedActive.isChargePortOpen)
            XCTAssertEqual(parsedActive.chargingState, .charging)
        }
    }

    func testSoCAndDynamicVsWLTPRangeParsingResilience() {
        // 1. Fractional chargeLevel and distanceToEmptyOnBatteryOnly keep dynamic and WLTP distinct
        let fractionalStatus = Data(#"""
        {"data":{"additionalVehicleStatus":{"electricVehicleStatus":{"chargeLevel":"74.6","distanceToEmptyOnBatteryOnly":"312.4"}}}}
        """#.utf8)
        let fractional = ZeekrEUTSPClient.parseEUTSPPayloads(statusData: fractionalStatus, baseState: .emptyLiveBaseline)
        XCTAssertEqual(fractional.stateOfChargePercent, 75)
        XCTAssertEqual(fractional.reportedRangeKm, 312)
        XCTAssertEqual(fractional.estimatedRangeKm, 312)
        XCTAssertEqual(fractional.wltpEstimatedRangeKm, 407)
        XCTAssertNotEqual(fractional.estimatedRangeKm, fractional.wltpEstimatedRangeKm)

        // 2. Fallback to stateOfCharge when chargeLevel is blank
        let stateOfChargeFallback = Data(#"""
        {"data":{"additionalVehicleStatus":{"electricVehicleStatus":{"chargeLevel":"","stateOfCharge":"82","distanceToEmptyOnBatteryOnly":"345"}}}}
        """#.utf8)
        let socFallback = ZeekrEUTSPClient.parseEUTSPPayloads(statusData: stateOfChargeFallback, baseState: .emptyLiveBaseline)
        XCTAssertEqual(socFallback.stateOfChargePercent, 82)
        XCTAssertEqual(socFallback.estimatedRangeKm, 345)
        XCTAssertEqual(socFallback.wltpEstimatedRangeKm, 445)

        // 3. Fallback to basicVehicleStatus.distanceToEmpty when EV DTE is "0"
        let basicDteFallback = Data(#"""
        {"data":{"basicVehicleStatus":{"distanceToEmpty":"355"},"additionalVehicleStatus":{"electricVehicleStatus":{"chargeLevel":"80","distanceToEmptyOnBatteryOnly":"0"}}}}
        """#.utf8)
        let dteFallback = ZeekrEUTSPClient.parseEUTSPPayloads(statusData: basicDteFallback, baseState: .emptyLiveBaseline)
        XCTAssertEqual(dteFallback.stateOfChargePercent, 80)
        XCTAssertEqual(dteFallback.reportedRangeKm, 355)
        XCTAssertEqual(dteFallback.estimatedRangeKm, 355)
        XCTAssertEqual(dteFallback.wltpEstimatedRangeKm, 434)

        // 4. Partial poll omitting chargeLevel must not clobber known baseState SoC via inferredSoc
        var knownBase = VehicleState.emptyLiveBaseline
        knownBase.stateOfChargePercent = 80
        knownBase.reportedRangeKm = 350
        let partialRangeOnly = Data(#"""
        {"data":{"additionalVehicleStatus":{"electricVehicleStatus":{"distanceToEmptyOnBatteryOnly":"340"}}}}
        """#.utf8)
        let partial = ZeekrEUTSPClient.parseEUTSPPayloads(statusData: partialRangeOnly, baseState: knownBase)
        XCTAssertEqual(partial.stateOfChargePercent, 80)
        XCTAssertEqual(partial.reportedRangeKm, 340)
        XCTAssertEqual(partial.estimatedRangeKm, 340)
        XCTAssertEqual(partial.wltpEstimatedRangeKm, 434)

        // 5. getLatestSoc must not overwrite authoritative status SoC, while still updating limit;
        //    when status omits SoC, tenths-scaled currentSoc normalizes cleanly (785 -> 79).
        let latestSocClobber = Data(#"""
        {"data":{"soc":"850","currentSoc":"780"}}
        """#.utf8)
        let withAuthoritativeStatus = ZeekrEUTSPClient.parseEUTSPPayloads(
            statusData: basicDteFallback,
            latestSocData: latestSocClobber,
            baseState: .emptyLiveBaseline
        )
        XCTAssertEqual(withAuthoritativeStatus.stateOfChargePercent, 80)
        XCTAssertEqual(withAuthoritativeStatus.chargeLimitPercent, 85)

        let latestSocZero = Data(#"""
        {"data":{"soc":"850","currentSoc":"0"}}
        """#.utf8)
        let zeroGuarded = ZeekrEUTSPClient.parseEUTSPPayloads(
            statusData: basicDteFallback,
            latestSocData: latestSocZero,
            baseState: .emptyLiveBaseline
        )
        XCTAssertEqual(zeroGuarded.stateOfChargePercent, 80)
        XCTAssertEqual(zeroGuarded.chargeLimitPercent, 85)

        let latestSocTenths = Data(#"""
        {"data":{"soc":"900","currentSoc":"785"}}
        """#.utf8)
        let fromLatestOnly = ZeekrEUTSPClient.parseEUTSPPayloads(
            statusData: Data(#"{"data":{}}"#.utf8),
            latestSocData: latestSocTenths,
            baseState: .emptyLiveBaseline
        )
        XCTAssertEqual(fromLatestOnly.stateOfChargePercent, 79)
        XCTAssertEqual(fromLatestOnly.chargeLimitPercent, 90)
    }

    // MARK: - VehicleStateMachine Tests

    func testVehicleStateMachineVisualResolutionAndOverlays() {
        let partialAssets: Set<String> = [
            "zeekr7x-hero", "zeekr7x-hero-dark",
            "zeekr7x-hero-charging", "zeekr7x-hero-charging-dark",
            "zeekr7x-hero-connected", "zeekr7x-hero-connected-dark",
            "zeekr7x-hero-port-open", "zeekr7x-hero-port-open-dark",
            "zeekr7x-hero-frunk-open", "zeekr7x-hero-frunk-open-dark",
            "zeekr7x-hero-sentry", "zeekr7x-hero-sentry-dark",
            "zeekr7x-side", "zeekr7x-side-dark",
            "zeekr7x-side-charging", "zeekr7x-side-charging-dark",
            "zeekr7x-side-sentry", "zeekr7x-side-sentry-dark",
            "zeekr7x-rear34", "zeekr7x-rear34-dark",
            "zeekr7x-rear34-charging", "zeekr7x-rear34-charging-dark",
            "zeekr7x-rear34-connected", "zeekr7x-rear34-connected-dark",
            "zeekr7x-rear34-port-open", "zeekr7x-rear34-port-open-dark",
            "zeekr7x-rear34-tailgate-open", "zeekr7x-rear34-tailgate-open-dark",
            "zeekr7x-rear34-sentry", "zeekr7x-rear34-sentry-dark"
        ]
        let exists: (String) -> Bool = { partialAssets.contains($0) }

        // 1. Active charging displays cable flow and .charging port aura
        var state = VehicleState.defaultMock
        state.isCharging = true
        state.isPluggedIn = true
        state.isChargePortOpen = true
        state.isSentryArmed = false
        let chargingSnap = VehicleStateMachine.stageSnapshot(for: state, angle: .rear34, isDarkMode: true, assetExists: exists)
        XCTAssertEqual(chargingSnap.displayedState, .charging)
        XCTAssertEqual(chargingSnap.assetName, "zeekr7x-rear34-charging-dark")
        XCTAssertTrue(chargingSnap.isFullDarkStudio)
        XCTAssertTrue(chargingSnap.overlays.showsCableFlow)
        XCTAssertEqual(chargingSnap.overlays.portAuraMode, .charging)

        // 2. Frunk open overrides charging on front34 -> cable flow & port aura MUST turn off
        state.isFrunkOpen = true
        let frunkOverride = VehicleStateMachine.stageSnapshot(for: state, angle: .front34, isDarkMode: true, assetExists: exists)
        XCTAssertEqual(frunkOverride.requestedState, .frunkOpen)
        XCTAssertEqual(frunkOverride.displayedState, .frunkOpen)
        XCTAssertFalse(frunkOverride.overlays.showsCableFlow)
        XCTAssertEqual(frunkOverride.overlays.portAuraMode, .none)

        // 3. Tailgate open overrides charging on rear34 -> cable flow & port aura MUST turn off
        state.isFrunkOpen = false
        state.isTailgateOpen = true
        let tailgateOverride = VehicleStateMachine.stageSnapshot(for: state, angle: .rear34, isDarkMode: false, assetExists: exists)
        XCTAssertEqual(tailgateOverride.displayedState, .tailgateOpen)
        XCTAssertFalse(tailgateOverride.overlays.showsCableFlow)
        XCTAssertEqual(tailgateOverride.overlays.portAuraMode, .none)

        // 4. ChargingView projection ignores tailgate/frunk/windows and stays on .rear34 charging
        state.isFrunkOpen = true
        state.isTailgateOpen = true
        state.isWindowsVented = true
        let chargingHeroSnap = VehicleStateMachine.chargingStageSnapshot(for: state, isDarkMode: true, assetExists: exists)
        XCTAssertEqual(chargingHeroSnap.angle, .rear34)
        XCTAssertEqual(chargingHeroSnap.displayedState, .charging)
        XCTAssertTrue(chargingHeroSnap.overlays.showsCableFlow)
        XCTAssertEqual(chargingHeroSnap.overlays.portAuraMode, .charging)

        // 5. Fallback when optional port-open asset is missing on .side
        state.isFrunkOpen = false
        state.isTailgateOpen = false
        state.isWindowsVented = false
        state.isCharging = false
        state.isPluggedIn = false
        state.isChargePortOpen = true
        state.isSentryArmed = true
        let sideFallback = VehicleStateMachine.stageSnapshot(for: state, angle: .side, isDarkMode: false, assetExists: exists)
        XCTAssertEqual(sideFallback.requestedState, .portOpen)
        XCTAssertEqual(sideFallback.displayedState, .sentryArmed)
        XCTAssertEqual(sideFallback.assetName, "zeekr7x-side-sentry")
        XCTAssertTrue(sideFallback.overlays.showsSentryAccents)
        XCTAssertFalse(sideFallback.overlays.showsSentryFloorRingFallback)

        // 6. Sentry floor ring fallback activates on non-sentry transparent Light cutout
        state.isChargePortOpen = false
        state.isPluggedIn = true
        let connectedSentryLight = VehicleStateMachine.stageSnapshot(for: state, angle: .rear34, isDarkMode: false, assetExists: exists)
        XCTAssertEqual(connectedSentryLight.displayedState, .connected)
        XCTAssertEqual(connectedSentryLight.overlays.portAuraMode, .connectedIdle)
        XCTAssertTrue(connectedSentryLight.overlays.showsSentryFloorRingFallback)
        XCTAssertFalse(connectedSentryLight.overlays.showsSentryAccents)

        // 7. Sentry accents NEVER show on rear34
        state.isPluggedIn = false
        let rearSentry = VehicleStateMachine.stageSnapshot(for: state, angle: .rear34, isDarkMode: true, assetExists: exists)
        XCTAssertEqual(rearSentry.displayedState, .sentryArmed)
        XCTAssertFalse(rearSentry.overlays.showsSentryAccents)
    }

    func testVehicleStateMachineActionTransitionsAndGuards() {
        // 1. Arming Sentry while unlocked is rejected
        var unlocked = VehicleState.defaultMock
        unlocked.isLocked = false
        unlocked.isSentryArmed = false
        XCTAssertFalse(VehicleStateMachine.canArmSentry(in: unlocked))
        let rejectedSentry = VehicleStateMachine.transition(
            from: unlocked,
            currentAngle: .side,
            event: .userAction(.setSentry(armed: true))
        )
        XCTAssertFalse(rejectedSentry.accepted)
        XCTAssertEqual(rejectedSentry.rejectionMessage, "Lock Zeekr 7X first to arm Sentry Mode")
        XCTAssertFalse(rejectedSentry.nextState.isSentryArmed)
        XCTAssertEqual(rejectedSentry.nextCameraAngle, .side)

        // 2. Arming Sentry while locked succeeds and focuses .front34
        var locked = unlocked
        locked.isLocked = true
        XCTAssertTrue(VehicleStateMachine.canArmSentry(in: locked))
        let armedSentry = VehicleStateMachine.transition(
            from: locked,
            currentAngle: .rear34,
            event: .userAction(.setSentry(armed: true))
        )
        XCTAssertTrue(armedSentry.accepted)
        XCTAssertTrue(armedSentry.nextState.isSentryArmed)
        XCTAssertEqual(armedSentry.nextCameraAngle, .front34)

        // 3. Starting charging sets pluggedIn + portOpen, clears live telemetry, focuses .rear34
        var idle = VehicleState.defaultMock
        idle.isCharging = false
        idle.isPluggedIn = false
        idle.isChargePortOpen = false
        idle.reportedChargePowerKW = 11.0
        idle.reportedChargeVoltageV = 400.0
        idle.reportedMinutesToFull = 35
        let startCharge = VehicleStateMachine.transition(
            from: idle,
            currentAngle: .front34,
            event: .userAction(.setCharging(active: true)),
            allowSimulatedPlugIn: true
        )
        XCTAssertTrue(startCharge.accepted)
        XCTAssertTrue(startCharge.nextState.isCharging)
        XCTAssertTrue(startCharge.nextState.isPluggedIn)
        XCTAssertTrue(startCharge.nextState.isChargePortOpen)
        XCTAssertNil(startCharge.nextState.reportedChargePowerKW)
        XCTAssertNil(startCharge.nextState.reportedChargeVoltageV)
        XCTAssertNil(startCharge.nextState.reportedMinutesToFull)
        XCTAssertEqual(startCharge.nextCameraAngle, .rear34)

        // 4. Toggling charge port blocked when cable connected
        XCTAssertFalse(VehicleStateMachine.canToggleChargePort(in: startCharge.nextState))
        let blockedPort = VehicleStateMachine.transition(
            from: startCharge.nextState,
            currentAngle: .rear34,
            event: .userAction(.setChargePort(open: false))
        )
        XCTAssertFalse(blockedPort.accepted)
        XCTAssertEqual(blockedPort.rejectionMessage, "Unplug charging cable first")

        // 5. canRestartCharging respects target limit
        var pluggedPaused = idle
        pluggedPaused.isPluggedIn = true
        pluggedPaused.isCharging = false
        pluggedPaused.stateOfChargePercent = 65
        pluggedPaused.chargeLimitPercent = 80
        XCTAssertTrue(VehicleStateMachine.canRestartCharging(in: pluggedPaused))
        pluggedPaused.stateOfChargePercent = 80
        XCTAssertFalse(VehicleStateMachine.canRestartCharging(in: pluggedPaused))

        // 6. Telemetry transitions: initial sync vs unchanged telemetry preserving manual angle
        var chargingState = idle
        chargingState.isCharging = true
        let initialSync = VehicleStateMachine.transition(
            from: idle,
            currentAngle: .front34,
            event: .telemetryReceived(chargingState),
            hasSyncedBefore: false
        )
        XCTAssertEqual(initialSync.nextCameraAngle, .rear34)

        let unrelatedTelemetry = VehicleStateMachine.transition(
            from: chargingState,
            currentAngle: .side,
            event: .telemetryReceived(chargingState),
            hasSyncedBefore: true
        )
        XCTAssertEqual(unrelatedTelemetry.nextCameraAngle, .side)
    }

    func testVehicleStateMachineStatusBadgesAndAtmosphere() {
        var state = VehicleState.defaultMock

        // Unplugged, port closed
        state.isCharging = false
        state.isPluggedIn = false
        state.isChargePortOpen = false
        XCTAssertEqual(
            VehicleStateMachine.chargingHeaderBadge(for: state),
            VehicleStatusBadge(title: "Unplugged", tone: .neutral, isHighlighted: false)
        )
        XCTAssertEqual(
            VehicleStateMachine.locationBadge(for: state),
            VehicleStatusBadge(title: "Parked", tone: .pine, isHighlighted: false)
        )

        // Unplugged, port open
        state.isChargePortOpen = true
        XCTAssertEqual(
            VehicleStateMachine.chargingHeaderBadge(for: state),
            VehicleStatusBadge(title: "Port Open", tone: .neutral, isHighlighted: true)
        )
        XCTAssertEqual(
            VehicleStateMachine.locationBadge(for: state),
            VehicleStatusBadge(title: "Parked", tone: .pine, isHighlighted: false)
        )

        // Plugged in paused below limit
        state.isPluggedIn = true
        state.stateOfChargePercent = 60
        state.chargeLimitPercent = 80
        XCTAssertEqual(
            VehicleStateMachine.chargingHeaderBadge(for: state),
            VehicleStatusBadge(title: "Plugged In", tone: .heatAmber, isHighlighted: true)
        )
        XCTAssertEqual(
            VehicleStateMachine.locationBadge(for: state),
            VehicleStatusBadge(title: "Plugged In", tone: .heatAmber, isHighlighted: true)
        )

        // Completed / target reached
        state.stateOfChargePercent = 80
        XCTAssertEqual(
            VehicleStateMachine.chargingHeaderBadge(for: state),
            VehicleStatusBadge(title: "Target Reached", tone: .pine, isHighlighted: true)
        )
        XCTAssertEqual(
            VehicleStateMachine.locationBadge(for: state),
            VehicleStatusBadge(title: "Target Reached", tone: .pine, isHighlighted: true)
        )

        // Actively charging
        state.isCharging = true
        XCTAssertEqual(
            VehicleStateMachine.chargingHeaderBadge(for: state),
            VehicleStatusBadge(title: "Charging", tone: .chargingBlue, isHighlighted: true)
        )
        XCTAssertEqual(
            VehicleStateMachine.locationBadge(for: state),
            VehicleStatusBadge(title: "Charging", tone: .chargingBlue, isHighlighted: true)
        )

        // Winter atmosphere stays .winter even at 10°C in December
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let december = calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 12))!
        state.exteriorTempC = 10.0
        state.hasConfirmedLocation = true
        state.location = VehicleLocation(locality: "Stockholm", latitude: 59.3293, longitude: 18.0686)
        XCTAssertEqual(
            VehicleStateMachine.atmosphereSeason(for: state, date: december, calendar: calendar),
            .winter
        )
    }

    func testNordicSeasonResolutionRespectsCalendarAndTemperature() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        func date(month: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: month, day: 15, hour: 12))!
        }

        // Core winter (Dec, Jan, Feb): always winter even at 10°C mild weather or 20°C indoor garage
        for month in [12, 1, 2] {
            for temp in [-5.0, 10.0, 20.0] {
                XCTAssertEqual(
                    NordicSeason.resolve(exteriorTempC: temp, date: date(month: month), latitude: 59.3293, calendar: calendar),
                    .winter,
                    "Expected .winter in month \(month) at \(temp)°C (Stockholm)"
                )
            }
        }

        // Transitional March & November
        XCTAssertEqual(NordicSeason.resolve(exteriorTempC: 2.0, date: date(month: 3), calendar: calendar), .winter)
        XCTAssertEqual(NordicSeason.resolve(exteriorTempC: 10.0, date: date(month: 3), calendar: calendar), .spring)
        XCTAssertEqual(NordicSeason.resolve(exteriorTempC: 20.0, date: date(month: 3), calendar: calendar), .spring)

        XCTAssertEqual(NordicSeason.resolve(exteriorTempC: 2.0, date: date(month: 11), calendar: calendar), .winter)
        XCTAssertEqual(NordicSeason.resolve(exteriorTempC: 10.0, date: date(month: 11), calendar: calendar), .autumn)
        XCTAssertEqual(NordicSeason.resolve(exteriorTempC: 20.0, date: date(month: 11), calendar: calendar), .autumn)

        // Core summer (Jun, Jul, Aug): summer unless freezing <= 1°C
        for month in [6, 7, 8] {
            XCTAssertEqual(NordicSeason.resolve(exteriorTempC: 10.0, date: date(month: month), calendar: calendar), .summer)
            XCTAssertEqual(NordicSeason.resolve(exteriorTempC: 24.0, date: date(month: month), calendar: calendar), .summer)
            XCTAssertEqual(NordicSeason.resolve(exteriorTempC: 1.0, date: date(month: month), calendar: calendar), .winter)
        }

        // Shoulder months May & September: promote to summer only at >= 21°C
        XCTAssertEqual(NordicSeason.resolve(exteriorTempC: 12.0, date: date(month: 5), calendar: calendar), .spring)
        XCTAssertEqual(NordicSeason.resolve(exteriorTempC: 21.0, date: date(month: 5), calendar: calendar), .summer)
        XCTAssertEqual(NordicSeason.resolve(exteriorTempC: 12.0, date: date(month: 9), calendar: calendar), .autumn)
        XCTAssertEqual(NordicSeason.resolve(exteriorTempC: 21.0, date: date(month: 9), calendar: calendar), .summer)

        // Southern Hemisphere (Sydney, latitude: -33.8688)
        XCTAssertEqual(
            NordicSeason.resolve(exteriorTempC: 22.0, date: date(month: 12), latitude: -33.8688, calendar: calendar),
            .summer
        )
        XCTAssertEqual(
            NordicSeason.resolve(exteriorTempC: 15.0, date: date(month: 7), latitude: -33.8688, calendar: calendar),
            .winter
        )
    }

    func testStudioAssetResolutionAcrossChargingAndSentryStates() {
        let bundledAssets: Set<String> = [
            "zeekr7x-hero", "zeekr7x-hero-dark",
            "zeekr7x-hero-port-open", "zeekr7x-hero-port-open-dark",
            "zeekr7x-hero-connected", "zeekr7x-hero-connected-dark",
            "zeekr7x-hero-charging", "zeekr7x-hero-charging-dark",
            "zeekr7x-hero-sentry", "zeekr7x-hero-sentry-dark",
            "zeekr7x-hero-windows-vented", "zeekr7x-hero-windows-vented-dark",
            "zeekr7x-hero-frunk-open", "zeekr7x-hero-frunk-open-dark",
            "zeekr7x-hero-tailgate-open", "zeekr7x-hero-tailgate-open-dark",
            "zeekr7x-side", "zeekr7x-side-dark",
            "zeekr7x-side-port-open", "zeekr7x-side-port-open-dark",
            "zeekr7x-side-connected", "zeekr7x-side-connected-dark",
            "zeekr7x-side-charging", "zeekr7x-side-charging-dark",
            "zeekr7x-side-sentry", "zeekr7x-side-sentry-dark",
            "zeekr7x-side-windows-vented", "zeekr7x-side-windows-vented-dark",
            "zeekr7x-side-frunk-open", "zeekr7x-side-frunk-open-dark",
            "zeekr7x-side-tailgate-open", "zeekr7x-side-tailgate-open-dark",
            "zeekr7x-rear34", "zeekr7x-rear34-dark",
            "zeekr7x-rear34-port-open", "zeekr7x-rear34-port-open-dark",
            "zeekr7x-rear34-connected", "zeekr7x-rear34-connected-dark",
            "zeekr7x-rear34-charging", "zeekr7x-rear34-charging-dark",
            "zeekr7x-rear34-sentry", "zeekr7x-rear34-sentry-dark",
            "zeekr7x-rear34-windows-vented", "zeekr7x-rear34-windows-vented-dark",
            "zeekr7x-rear34-frunk-open", "zeekr7x-rear34-frunk-open-dark",
            "zeekr7x-rear34-tailgate-open", "zeekr7x-rear34-tailgate-open-dark",
            "zeekr7x-rear34-sunshade-closed", "zeekr7x-rear34-sunshade-closed-dark"
        ]
        let exists: (String) -> Bool = { bundledAssets.contains($0) }

        var state = VehicleState.defaultMock
        state.isFrunkOpen = false
        state.isTailgateOpen = false
        state.isWindowsVented = false
        state.isPanoramicSunshadeClosed = false

        // Port Open Only (Unplugged) — consistent across all 3 angles in Dark & Light
        state.isChargePortOpen = true
        state.isPluggedIn = false
        state.isCharging = false
        state.isSentryArmed = false
        XCTAssertEqual(VehicleCameraAngle.front34.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-hero-port-open-dark")
        XCTAssertEqual(VehicleCameraAngle.front34.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-hero-port-open")
        XCTAssertEqual(VehicleCameraAngle.side.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-side-port-open-dark")
        XCTAssertEqual(VehicleCameraAngle.side.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-side-port-open")
        XCTAssertEqual(VehicleCameraAngle.rear34.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-rear34-port-open-dark")
        XCTAssertEqual(VehicleCameraAngle.rear34.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-rear34-port-open")

        // Cable Connected Idle (takes priority over port-open and sentry)
        state.isPluggedIn = true
        state.isSentryArmed = true
        XCTAssertEqual(VehicleCameraAngle.front34.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-hero-connected-dark")
        XCTAssertEqual(VehicleCameraAngle.front34.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-hero-connected")
        XCTAssertEqual(VehicleCameraAngle.side.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-side-connected-dark")
        XCTAssertEqual(VehicleCameraAngle.side.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-side-connected")
        XCTAssertEqual(VehicleCameraAngle.rear34.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-rear34-connected-dark")
        XCTAssertEqual(VehicleCameraAngle.rear34.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-rear34-connected")

        // Active Charging (takes priority over connected & sentry)
        state.isCharging = true
        XCTAssertEqual(VehicleCameraAngle.front34.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-hero-charging-dark")
        XCTAssertEqual(VehicleCameraAngle.front34.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-hero-charging")
        XCTAssertEqual(VehicleCameraAngle.side.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-side-charging-dark")
        XCTAssertEqual(VehicleCameraAngle.side.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-side-charging")
        XCTAssertEqual(VehicleCameraAngle.rear34.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-rear34-charging-dark")
        XCTAssertEqual(VehicleCameraAngle.rear34.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-rear34-charging")

        // Sentry Armed (when closed & unplugged) — consistent across all 3 angles in Dark & Light
        state.isCharging = false
        state.isPluggedIn = false
        state.isChargePortOpen = false
        state.isSentryArmed = true
        XCTAssertEqual(VehicleCameraAngle.front34.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-hero-sentry-dark")
        XCTAssertEqual(VehicleCameraAngle.front34.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-hero-sentry")
        XCTAssertEqual(VehicleCameraAngle.side.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-side-sentry-dark")
        XCTAssertEqual(VehicleCameraAngle.side.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-side-sentry")
        XCTAssertEqual(VehicleCameraAngle.rear34.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-rear34-sentry-dark")
        XCTAssertEqual(VehicleCameraAngle.rear34.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-rear34-sentry")

        // Windows Vented
        state.isSentryArmed = false
        state.isWindowsVented = true
        XCTAssertEqual(VehicleCameraAngle.front34.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-hero-windows-vented-dark")
        XCTAssertEqual(VehicleCameraAngle.front34.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-hero-windows-vented")
        XCTAssertEqual(VehicleCameraAngle.side.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-side-windows-vented-dark")
        XCTAssertEqual(VehicleCameraAngle.side.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-side-windows-vented")
        XCTAssertEqual(VehicleCameraAngle.rear34.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-rear34-windows-vented-dark")
        XCTAssertEqual(VehicleCameraAngle.rear34.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-rear34-windows-vented")

        // Sunshade Closed (rear34 only)
        state.isWindowsVented = false
        state.isPanoramicSunshadeClosed = true
        XCTAssertEqual(VehicleCameraAngle.rear34.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-rear34-sunshade-closed-dark")
        XCTAssertEqual(VehicleCameraAngle.rear34.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-rear34-sunshade-closed")

        // Frunk Open (takes priority over charging on front34/side, tailgate takes priority on rear34)
        state.isPanoramicSunshadeClosed = false
        state.isFrunkOpen = true
        state.isCharging = true
        XCTAssertEqual(VehicleCameraAngle.front34.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-hero-frunk-open-dark")
        XCTAssertEqual(VehicleCameraAngle.front34.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-hero-frunk-open")
        XCTAssertEqual(VehicleCameraAngle.side.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-side-frunk-open-dark")
        XCTAssertEqual(VehicleCameraAngle.side.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-side-frunk-open")
        XCTAssertEqual(VehicleCameraAngle.rear34.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-rear34-frunk-open-dark")
        XCTAssertEqual(VehicleCameraAngle.rear34.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-rear34-frunk-open")

        // Tailgate Open
        state.isFrunkOpen = false
        state.isTailgateOpen = true
        XCTAssertEqual(VehicleCameraAngle.front34.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-hero-tailgate-open-dark")
        XCTAssertEqual(VehicleCameraAngle.front34.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-hero-tailgate-open")
        XCTAssertEqual(VehicleCameraAngle.side.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-side-tailgate-open-dark")
        XCTAssertEqual(VehicleCameraAngle.side.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-side-tailgate-open")
        XCTAssertEqual(VehicleCameraAngle.rear34.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-rear34-tailgate-open-dark")
        XCTAssertEqual(VehicleCameraAngle.rear34.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-rear34-tailgate-open")
    }

    func testAllStudioAndCabinAssetsExistInAppBundle() {
        var expectedAssets: [String] = []
        for angle in VehicleCameraAngle.allCases {
            for visualState in VehicleVisualState.priorityOrder(for: angle) {
                let base = VehicleVisualState.assetBaseName(for: angle, visualState: visualState)
                expectedAssets.append(base)
                expectedAssets.append("\(base)-dark")
            }
        }
        XCTAssertEqual(expectedAssets.count, 50)
        expectedAssets.append("zeekr7x-cabin-overhead-light")
        expectedAssets.append("zeekr7x-cabin-overhead-dark")

        for name in expectedAssets {
            XCTAssertTrue(NordicAssetImage.exists(named: name), "Expected bundled asset missing: \(name)")
        }

        XCTAssertFalse(NordicAssetImage.exists(named: "zeekr7x-interior-cabin"), "Unused asset should be removed")
        XCTAssertFalse(NordicAssetImage.exists(named: "zeekr7x-interior-cockpit"), "Unused asset should be removed")
    }

    func testPanoramicSunshadeTelemetryAndCommands() {
        // curtainPos is percent open: 100 = open, 0..5 = closed, >100 = N/A sentinel
        let openByPos = Data(#"""
        {"data":{"additionalVehicleStatus":{"climateStatus":{"curtainOpenStatus":2,"curtainPos":100,"sunCurtainRearOpenStatus":1,"sunCurtainRearPos":101}}}}
        """#.utf8)
        let openState = ZeekrEUTSPClient.parseEUTSPPayloads(statusData: openByPos)
        XCTAssertFalse(openState.isPanoramicSunshadeClosed)

        let closedByPos = Data(#"""
        {"data":{"additionalVehicleStatus":{"climateStatus":{"curtainOpenStatus":1,"curtainPos":0}}}}
        """#.utf8)
        let closedState = ZeekrEUTSPClient.parseEUTSPPayloads(statusData: closedByPos)
        XCTAssertTrue(closedState.isPanoramicSunshadeClosed)

        // Sentinel curtainPos (>100) falls back to curtainOpenStatus (1 = closed, 2 = open)
        let sentinelClosedStatus = Data(#"""
        {"data":{"additionalVehicleStatus":{"climateStatus":{"curtainOpenStatus":1,"curtainPos":101}}}}
        """#.utf8)
        let fallbackClosed = ZeekrEUTSPClient.parseEUTSPPayloads(statusData: sentinelClosedStatus)
        XCTAssertTrue(fallbackClosed.isPanoramicSunshadeClosed)

        let sentinelOpenStatus = Data(#"""
        {"data":{"additionalVehicleStatus":{"climateStatus":{"curtainOpenStatus":2,"curtainPos":101}}}}
        """#.utf8)
        let fallbackOpen = ZeekrEUTSPClient.parseEUTSPPayloads(statusData: sentinelOpenStatus)
        XCTAssertFalse(fallbackOpen.isPanoramicSunshadeClosed)

        // Missing/sentinel curtainPos and non-1/2 curtainOpenStatus fall back to legacy booleans
        let legacyClosed = Data(#"""
        {"data":{"additionalVehicleStatus":{"climateStatus":{"curtainPos":255,"curtainOpenStatus":0,"sunCurtainRearClosed":true}}}}
        """#.utf8)
        let fallbackLegacy = ZeekrEUTSPClient.parseEUTSPPayloads(statusData: legacyClosed)
        XCTAssertTrue(fallbackLegacy.isPanoramicSunshadeClosed)

        // Command payload check: stop = close, start = open
        let closeCmd = ZeekrCommandPayload.from(.setPanoramicSunshade(closed: true))
        XCTAssertEqual(closeCmd.serviceId, "RWS")
        XCTAssertEqual(closeCmd.command, "stop")
        XCTAssertEqual(closeCmd.serviceParameters, [ZeekrServiceParameter(key: "target", value: "sunshade")])

        let openCmd = ZeekrCommandPayload.from(.setPanoramicSunshade(closed: false))
        XCTAssertEqual(openCmd.serviceId, "RWS")
        XCTAssertEqual(openCmd.command, "start")
        XCTAssertEqual(openCmd.serviceParameters, [ZeekrServiceParameter(key: "target", value: "sunshade")])
    }

    func testWindowsVentAndClosePayloadsAndTelemetryParsing() throws {
        let ventCmd = ZeekrCommandPayload.from(.setWindowsVented(true))
        XCTAssertEqual(ventCmd.serviceId, "RWS")
        XCTAssertEqual(ventCmd.command, "start")
        XCTAssertEqual(ventCmd.serviceParameters, [ZeekrServiceParameter(key: "target", value: "ventilate")])

        let closeCmd = ZeekrCommandPayload.from(.setWindowsVented(false))
        XCTAssertEqual(closeCmd.serviceId, "RWS")
        XCTAssertEqual(closeCmd.command, "stop")
        XCTAssertEqual(closeCmd.serviceParameters, [ZeekrServiceParameter(key: "target", value: "window")])

        let rwsEndpoint = ZeekrEUTSPClient.endpoint(for: "RWS", vin: "TESTVIN123")
        XCTAssertEqual(rwsEndpoint, .remoteCommand(vin: "TESTVIN123", serviceId: "RWS"))
        XCTAssertEqual(rwsEndpoint.path, "/ms-remote-control/v1.0/remoteControl/control")

        let ventedStatusJSON = Data(#"""
        {
          "data": {
            "additionalVehicleStatus": {
              "climateStatus": {
                "winPosDriver": "15",
                "winPosPassenger": "0",
                "winPosDriverRear": "0",
                "winPosPassengerRear": "0"
              }
            }
          }
        }
        """#.utf8)
        let ventedState = ZeekrEUTSPClient.parseEUTSPPayloads(statusData: ventedStatusJSON)
        XCTAssertTrue(ventedState.isWindowsVented)

        let closedStatusJSON = Data(#"""
        {
          "data": {
            "additionalVehicleStatus": {
              "climateStatus": {
                "winPosDriver": "0",
                "winPosPassenger": "0",
                "winPosDriverRear": "0",
                "winPosPassengerRear": "0"
              }
            }
          }
        }
        """#.utf8)
        let closedState = ZeekrEUTSPClient.parseEUTSPPayloads(statusData: closedStatusJSON)
        XCTAssertFalse(closedState.isWindowsVented)
    }

    func testOpenZeekrAlignedClosureChargePortAndSentryPayloads() throws {
        // Frunk (System A)
        let frunkOpen = ZeekrCommandPayload.from(.setFrunk(open: true))
        XCTAssertEqual(frunkOpen.serviceId, "RDU")
        XCTAssertEqual(frunkOpen.command, "start")
        XCTAssertEqual(frunkOpen.serviceParameters, [ZeekrServiceParameter(key: "target", value: "hood")])

        // Tailgate (System B ECARX telematics: RDU_2/start open, RDL_2/start close with target=trunk)
        let tailgateOpen = ZeekrCommandPayload.from(.setTailgate(open: true))
        XCTAssertEqual(tailgateOpen.serviceId, "RDU_2")
        XCTAssertEqual(tailgateOpen.command, "start")
        XCTAssertEqual(tailgateOpen.serviceParameters, [ZeekrServiceParameter(key: "target", value: "trunk")])

        let tailgateClose = ZeekrCommandPayload.from(.setTailgate(open: false))
        XCTAssertEqual(tailgateClose.serviceId, "RDL_2")
        XCTAssertEqual(tailgateClose.command, "start")
        XCTAssertEqual(tailgateClose.serviceParameters, [ZeekrServiceParameter(key: "target", value: "trunk")])

        // Charge Port (System A)
        let portOpen = ZeekrCommandPayload.from(.setChargePort(open: true))
        XCTAssertEqual(portOpen.serviceId, "RDO")
        XCTAssertEqual(portOpen.command, "start")
        XCTAssertEqual(portOpen.serviceParameters, [ZeekrServiceParameter(key: "target", value: "front-charge-lid")])

        let portClose = ZeekrCommandPayload.from(.setChargePort(open: false))
        XCTAssertEqual(portClose.serviceId, "RDC")
        XCTAssertEqual(portClose.command, "stop")
        XCTAssertEqual(portClose.serviceParameters, [ZeekrServiceParameter(key: "target", value: "front-charge-lid")])

        // Sentry (System A, lowercase "rsm" key)
        let sentryOn = ZeekrCommandPayload.from(.setSentry(armed: true))
        XCTAssertEqual(sentryOn.serviceId, "RSM")
        XCTAssertEqual(sentryOn.command, "start")
        XCTAssertEqual(sentryOn.serviceParameters, [ZeekrServiceParameter(key: "rsm", value: "6")])

        let sentryOff = ZeekrCommandPayload.from(.setSentry(armed: false))
        XCTAssertEqual(sentryOff.serviceId, "RSM")
        XCTAssertEqual(sentryOff.command, "stop")
        XCTAssertEqual(sentryOff.serviceParameters, [ZeekrServiceParameter(key: "rsm", value: "6")])
    }

    func testAppHeartbeatAndTailgateSystemASigning() async throws {
        let vin = "L6T79T2E5SN000001"
        let secrets = ZeekrSigningSecrets(
            appId: "test-app-id",
            hmacAccessKey: "test-access-key",
            hmacSecretKey: "test-hmac-secret",
            prodSecret: "test-prod-secret",
            vinKey: "0123456789ABCDEF",
            vinIV: "FEDCBA9876543210"
        )
        let session = ZeekrSession(
            accessToken: "bearer-token",
            refreshToken: "refresh-token",
            userId: "12345",
            expiresAt: Date().addingTimeInterval(3600)
        )
        let client = ZeekrEUTSPClient(
            configuration: .productionEU,
            secrets: secrets,
            session: session
        )

        let heartbeatEndpoint = ZeekrEUTSPEndpoint.appHeartbeat(vin: vin)
        XCTAssertEqual(heartbeatEndpoint.httpMethod, "POST")
        XCTAssertEqual(heartbeatEndpoint.path, "/ms-app-online-manager/api/v1.0/app/hb")
        XCTAssertEqual(heartbeatEndpoint.vinForHeader, vin)
        let heartbeatBody = Data(#"{"deviceId":"test-device","deviceType":1,"hbType":3,"ts":1765280000000}"#.utf8)
        let heartbeatRequest = try await client.buildSignedRequest(endpoint: heartbeatEndpoint, bodyData: heartbeatBody)
        XCTAssertEqual(heartbeatRequest.httpMethod, "POST")
        XCTAssertEqual(heartbeatRequest.url?.path, "/ms-app-online-manager/api/v1.0/app/hb")
        XCTAssertFalse((heartbeatRequest.value(forHTTPHeaderField: "X-SIGNATURE") ?? "").isEmpty)
        XCTAssertFalse((heartbeatRequest.value(forHTTPHeaderField: "X-VIN") ?? "").isEmpty)
        XCTAssertNotEqual(heartbeatRequest.value(forHTTPHeaderField: "X-VIN"), vin)

        let tailgateEndpoint = ZeekrTSPWireCodec.endpoint(for: "RDU_2", vin: vin)
        XCTAssertEqual(tailgateEndpoint, .ecarxTelematicsControl(vin: vin, serviceId: "RDU_2"))
        XCTAssertEqual(tailgateEndpoint.httpMethod, "PUT")
        XCTAssertEqual(tailgateEndpoint.path, "/remote-control/vehicle/telematics/\(vin)")
        XCTAssertEqual(tailgateEndpoint.vinForHeader, vin)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let encodedTailgate = try ZeekrTSPWireCodec.encodeCommandBody(
            .setTailgate(open: true),
            vin: vin,
            encoder: encoder,
            userId: "12345",
            now: Date(timeIntervalSince1970: 1_765_280_000)
        )
        XCTAssertEqual(encodedTailgate.endpoint, .ecarxTelematicsControl(vin: vin, serviceId: "RDU_2"))
        let tailgateJSON = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: encodedTailgate.bodyData) as? [String: Any]
        )
        XCTAssertEqual(tailgateJSON["serviceId"] as? String, "RDU_2")
        XCTAssertEqual(tailgateJSON["command"] as? String, "start")
        XCTAssertEqual(tailgateJSON["creator"] as? String, "tc")
        XCTAssertEqual(tailgateJSON["userId"] as? String, "12345")
        XCTAssertEqual(tailgateJSON["timestamp"] as? String, "1765280000000")
        let scheduling = try XCTUnwrap(tailgateJSON["operationScheduling"] as? [String: Any])
        XCTAssertTrue(scheduling.isEmpty)
        let serviceParams = try XCTUnwrap(tailgateJSON["serviceParameters"] as? [[String: String]])
        XCTAssertEqual(serviceParams, [["key": "target", "value": "trunk"]])

        let tailgateRequest = try await client.buildSignedRequest(
            endpoint: encodedTailgate.endpoint,
            bodyData: encodedTailgate.bodyData
        )
        XCTAssertEqual(tailgateRequest.httpMethod, "PUT")
        XCTAssertEqual(tailgateRequest.url?.path, "/remote-control/vehicle/telematics/\(vin)")
        XCTAssertFalse((tailgateRequest.value(forHTTPHeaderField: "X-SIGNATURE") ?? "").isEmpty)
        XCTAssertFalse((tailgateRequest.value(forHTTPHeaderField: "X-VIN") ?? "").isEmpty)
        XCTAssertNotEqual(tailgateRequest.value(forHTTPHeaderField: "X-VIN"), vin)
    }

    func testTailgateSystemBAndFallbackDispatch() async throws {
        let vin = "L6T79T2E5SN000001"
        let secrets = ZeekrSigningSecrets(
            appId: "test-app-id",
            hmacAccessKey: "test-access-key",
            hmacSecretKey: "test-hmac-secret",
            prodSecret: "test-prod-secret",
            vinKey: "0123456789ABCDEF",
            vinIV: "FEDCBA9876543210"
        )
        let session = ZeekrSession(
            accessToken: "bearer-token",
            refreshToken: "refresh-token",
            userId: "998877",
            expiresAt: Date().addingTimeInterval(3600)
        )

        func readBody(_ request: URLRequest) -> String {
            if let body = request.httpBody {
                return String(data: body, encoding: .utf8) ?? ""
            }
            if let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var data = Data()
                let bufferSize = 1024
                let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
                defer { buffer.deallocate() }
                while stream.hasBytesAvailable {
                    let read = stream.read(buffer, maxLength: bufferSize)
                    if read <= 0 { break }
                    data.append(buffer, count: read)
                }
                return String(data: data, encoding: .utf8) ?? ""
            }
            return ""
        }

        // 1. System B success (code 1000, success: true) — single command request, no System A fallback, diagnostic redaction
        do {
            let testID = UUID().uuidString
            let recorded = LockedValue<[(method: String, path: String, body: String)]>([])
            let diagnostics = LockedValue<[APIDiagnosticEntry]>([])
            let urlSession = MockURLProtocol.makeSession(testID: testID) { request in
                let path = request.url?.path ?? ""
                if path.contains("/app/hb") {
                    return MockURLProtocol.jsonResponse(for: request, body: #"{"code":"000000","data":{}}"#)
                }
                let body = readBody(request)
                recorded.withLock { $0.append((request.httpMethod ?? "", path, body)) }
                return MockURLProtocol.jsonResponse(for: request, body: #"{"code":1000,"success":true,"data":{"commandId":"cmd-b-1"}}"#)
            }
            defer { MockURLProtocol.removeHandler(for: testID) }

            let client = ZeekrEUTSPClient(
                configuration: .productionEU,
                secrets: secrets,
                session: session,
                isLiveNetworkEnabled: true,
                urlSession: urlSession,
                onDiagnostic: { entry in
                    diagnostics.withLock { $0.append(entry) }
                }
            )
            let (_, receipt) = try await client.sendCommand(.setTailgate(open: true), vin: vin)
            XCTAssertEqual(receipt.commandId, "cmd-b-1")
            let calls = recorded.withLock { $0 }
            XCTAssertEqual(calls.count, 1)
            XCTAssertEqual(calls[0].method, "PUT")
            XCTAssertEqual(calls[0].path, "/remote-control/vehicle/telematics/\(vin)")
            XCTAssertTrue(calls[0].body.contains(#""serviceId":"RDU_2""#))
            XCTAssertTrue(calls[0].body.contains(#""command":"start""#))

            let telematicsDiag = diagnostics.withLock {
                $0.first { $0.path.contains("/remote-control/vehicle/telematics/") }
            }
            let diag = try XCTUnwrap(telematicsDiag)
            XCTAssertFalse(diag.path.contains(vin))
            XCTAssertTrue(diag.path.contains("/remote-control/vehicle/telematics/<vin>"))
            XCTAssertFalse(diag.responsePreview.contains("998877"))
        }

        // 2. System B HTTP 404 (00A01) -> System A fallback for OPEN (RDU / start / target=trunk)
        do {
            let testID = UUID().uuidString
            let recorded = LockedValue<[(method: String, path: String, body: String)]>([])
            let urlSession = MockURLProtocol.makeSession(testID: testID) { request in
                let path = request.url?.path ?? ""
                if path.contains("/app/hb") {
                    return MockURLProtocol.jsonResponse(for: request, body: #"{"code":"000000","data":{}}"#)
                }
                let body = readBody(request)
                recorded.withLock { $0.append((request.httpMethod ?? "", path, body)) }
                if path.contains("/telematics/") {
                    return MockURLProtocol.jsonResponse(
                        for: request,
                        statusCode: 404,
                        body: #"{"code":"00A01","success":false,"message":"not found"}"#
                    )
                }
                return MockURLProtocol.jsonResponse(for: request, body: #"{"code":"000000","success":true,"data":{"commandId":"cmd-a-open"}}"#)
            }
            defer { MockURLProtocol.removeHandler(for: testID) }

            let client = ZeekrEUTSPClient(
                configuration: .productionEU,
                secrets: secrets,
                session: session,
                isLiveNetworkEnabled: true,
                urlSession: urlSession
            )
            let (_, receipt) = try await client.sendCommand(.setTailgate(open: true), vin: vin)
            XCTAssertEqual(receipt.commandId, "cmd-a-open")
            let calls = recorded.withLock { $0 }
            XCTAssertEqual(calls.count, 2)
            XCTAssertEqual(calls[0].method, "PUT")
            XCTAssertEqual(calls[1].method, "POST")
            XCTAssertEqual(calls[1].path, "/ms-remote-control/v1.0/remoteControl/control")
            XCTAssertTrue(calls[1].body.contains(#""serviceId":"RDU""#))
            XCTAssertTrue(calls[1].body.contains(#""command":"start""#))
            XCTAssertFalse(calls[1].body.contains(#""command":"stop""#))
            XCTAssertTrue(calls[1].body.contains(#""value":"trunk""#))
        }

        // 3. System B HTTP 200 rejected (037000) -> System A fallback for OPEN (RDU / start / target=trunk)
        do {
            let testID = UUID().uuidString
            let recorded = LockedValue<[(method: String, path: String, body: String)]>([])
            let urlSession = MockURLProtocol.makeSession(testID: testID) { request in
                let path = request.url?.path ?? ""
                if path.contains("/app/hb") {
                    return MockURLProtocol.jsonResponse(for: request, body: #"{"code":"000000","data":{}}"#)
                }
                let body = readBody(request)
                recorded.withLock { $0.append((request.httpMethod ?? "", path, body)) }
                if path.contains("/telematics/") {
                    return MockURLProtocol.jsonResponse(
                        for: request,
                        body: #"{"code":"037000","success":false,"message":"parameter is incorrect"}"#
                    )
                }
                return MockURLProtocol.jsonResponse(for: request, body: #"{"code":"000000","success":true,"data":{"commandId":"cmd-a-open-2"}}"#)
            }
            defer { MockURLProtocol.removeHandler(for: testID) }

            let client = ZeekrEUTSPClient(
                configuration: .productionEU,
                secrets: secrets,
                session: session,
                isLiveNetworkEnabled: true,
                urlSession: urlSession
            )
            let (_, receipt) = try await client.sendCommand(.setTailgate(open: true), vin: vin)
            XCTAssertEqual(receipt.commandId, "cmd-a-open-2")
            let calls = recorded.withLock { $0 }
            XCTAssertEqual(calls.count, 2)
            XCTAssertEqual(calls[0].method, "PUT")
            XCTAssertEqual(calls[1].method, "POST")
            XCTAssertEqual(calls[1].path, "/ms-remote-control/v1.0/remoteControl/control")
            XCTAssertTrue(calls[1].body.contains(#""serviceId":"RDU""#))
            XCTAssertTrue(calls[1].body.contains(#""command":"start""#))
        }

        // 4. System B HTTP 404 -> System A fallback for CLOSE (RDL_2 / start / target=trunk)
        do {
            let testID = UUID().uuidString
            let recorded = LockedValue<[(method: String, path: String, body: String)]>([])
            let urlSession = MockURLProtocol.makeSession(testID: testID) { request in
                let path = request.url?.path ?? ""
                if path.contains("/app/hb") {
                    return MockURLProtocol.jsonResponse(for: request, body: #"{"code":"000000","data":{}}"#)
                }
                let body = readBody(request)
                recorded.withLock { $0.append((request.httpMethod ?? "", path, body)) }
                if path.contains("/telematics/") {
                    return MockURLProtocol.jsonResponse(for: request, statusCode: 404, body: #"{"code":"00A01","success":false}"#)
                }
                return MockURLProtocol.jsonResponse(for: request, body: #"{"code":"000000","success":true,"data":{"commandId":"cmd-a-close"}}"#)
            }
            defer { MockURLProtocol.removeHandler(for: testID) }

            let client = ZeekrEUTSPClient(
                configuration: .productionEU,
                secrets: secrets,
                session: session,
                isLiveNetworkEnabled: true,
                urlSession: urlSession
            )
            let (_, receipt) = try await client.sendCommand(.setTailgate(open: false), vin: vin)
            XCTAssertEqual(receipt.commandId, "cmd-a-close")
            let calls = recorded.withLock { $0 }
            XCTAssertEqual(calls.count, 2)
            XCTAssertEqual(calls[0].method, "PUT")
            XCTAssertTrue(calls[0].body.contains(#""serviceId":"RDL_2""#))
            XCTAssertEqual(calls[1].method, "POST")
            XCTAssertEqual(calls[1].path, "/ms-remote-control/v1.0/remoteControl/control")
            XCTAssertTrue(calls[1].body.contains(#""serviceId":"RDL_2""#))
            XCTAssertTrue(calls[1].body.contains(#""command":"start""#))
            XCTAssertTrue(calls[1].body.contains(#""value":"trunk""#))
        }

        // 5. No fallback on plain HTTP 401 (sessionExpired) or 079025 signature error
        for (statusCode, responseBody, expectCode) in [
            (401, #"{"code":"079012","message":"token expired"}"#, "sessionExpired"),
            (200, #"{"code":"079025","success":false,"message":"bad signature"}"#, "079025")
        ] {
            let testID = UUID().uuidString
            let recorded = LockedValue<[(method: String, path: String)]>([])
            let urlSession = MockURLProtocol.makeSession(testID: testID) { request in
                let path = request.url?.path ?? ""
                if path.contains("/app/hb") {
                    return MockURLProtocol.jsonResponse(for: request, body: #"{"code":"000000","data":{}}"#)
                }
                recorded.withLock { $0.append((request.httpMethod ?? "", path)) }
                return MockURLProtocol.jsonResponse(for: request, statusCode: statusCode, body: responseBody)
            }
            defer { MockURLProtocol.removeHandler(for: testID) }

            let client = ZeekrEUTSPClient(
                configuration: .productionEU,
                secrets: secrets,
                session: session,
                isLiveNetworkEnabled: true,
                urlSession: urlSession
            )
            do {
                _ = try await client.sendCommand(.setTailgate(open: true), vin: vin)
                XCTFail("Expected error for \(expectCode)")
            } catch ZeekrAPIError.sessionExpired where expectCode == "sessionExpired" {
                // Expected
            } catch ZeekrAPIError.commandRejected(let code, _) where code == expectCode {
                // Expected
            } catch {
                XCTFail("Unexpected error for \(expectCode): \(error)")
            }
            let calls = recorded.withLock { $0 }
            XCTAssertEqual(calls.count, 1, "Must not fall back to System A for \(expectCode)")
        }
    }

    @MainActor
    func testVehicleStoreSentryRequiresLockedVehicle() async throws {
        var unlockedState = VehicleState.defaultMock
        unlockedState.isLocked = false
        unlockedState.isSentryArmed = false

        let mockClient = MockZeekrAPIClient(initialState: unlockedState, simulatedLatencyNanoseconds: 0)
        let store = VehicleStore(apiClient: mockClient, initialState: unlockedState)

        store.toggleSentry()
        XCTAssertFalse(store.state.isSentryArmed)
        XCTAssertEqual(store.activeToast?.message, "Lock Zeekr 7X first to arm Sentry Mode")

        store.toggleLock()
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(store.state.isLocked)

        store.toggleSentry()
        XCTAssertTrue(store.state.isSentryArmed)
    }

    func testBatteryPreconditioningZANPayloadAndTelemetryParsing() throws {
        let preheatOn = ZeekrCommandPayload.from(.setBatteryPreconditioning(true))
        XCTAssertEqual(preheatOn.serviceId, "ZAN")
        XCTAssertEqual(preheatOn.command, "start")
        XCTAssertTrue(preheatOn.serviceParameters.isEmpty)

        let preheatOff = ZeekrCommandPayload.from(.setBatteryPreconditioning(false))
        XCTAssertEqual(preheatOff.serviceId, "ZAN")
        XCTAssertEqual(preheatOff.command, "stop")
        XCTAssertTrue(preheatOff.serviceParameters.isEmpty)

        let zanEndpoint = ZeekrEUTSPClient.endpoint(for: "ZAN", vin: "TESTVIN123")
        XCTAssertEqual(zanEndpoint, .remoteCommand(vin: "TESTVIN123", serviceId: "ZAN"))
        XCTAssertEqual(zanEndpoint.path, "/ms-remote-control/v1.0/remoteControl/control")

        let rcsEndpoint = ZeekrEUTSPClient.endpoint(for: "RCS", vin: "TESTVIN123")
        XCTAssertEqual(rcsEndpoint, .chargingControl(vin: "TESTVIN123"))
        XCTAssertEqual(rcsEndpoint.path, "/ms-charge-manage/api/v1.0/charge/control")

        let statusJSON = Data(#"""
        {
          "code": "000000",
          "data": {
            "vehicleStatus": {
              "additionalVehicleStatus": {
                "electricVehicleStatus": {
                  "chargeLevel": "72",
                  "hvBatteryPreHeatingActive": true
                },
                "climateStatus": {
                  "exteriorTemp": "3.5"
                }
              }
            }
          }
        }
        """#.utf8)

        let parsed = ZeekrEUTSPClient.parseEUTSPPayloads(statusData: statusJSON)
        XCTAssertTrue(parsed.isBatteryPreconditioningActive)
        XCTAssertEqual(parsed.exteriorTempC, 3.5, accuracy: 0.01)

        let chargerStateFiveOmittedFlagJSON = Data(#"""
        {
          "code": "000000",
          "data": {
            "vehicleStatus": {
              "additionalVehicleStatus": {
                "electricVehicleStatus": {
                  "chargeLevel": "72",
                  "chargerState": "5"
                }
              }
            }
          }
        }
        """#.utf8)
        let parsedChargerStateFiveOmitted = ZeekrEUTSPClient.parseEUTSPPayloads(statusData: chargerStateFiveOmittedFlagJSON)
        XCTAssertTrue(parsedChargerStateFiveOmitted.isBatteryPreconditioningActive)

        let chargerStateFiveFalseFlagJSON = Data(#"""
        {
          "code": "000000",
          "data": {
            "vehicleStatus": {
              "additionalVehicleStatus": {
                "electricVehicleStatus": {
                  "chargeLevel": "72",
                  "hvBatteryPreHeatingActive": false,
                  "chargerState": "5"
                }
              }
            }
          }
        }
        """#.utf8)
        let parsedChargerStateFiveFalse = ZeekrEUTSPClient.parseEUTSPPayloads(statusData: chargerStateFiveFalseFlagJSON)
        XCTAssertTrue(parsedChargerStateFiveFalse.isBatteryPreconditioningActive)

        let chargerStateZeroFalseFlagJSON = Data(#"""
        {
          "code": "000000",
          "data": {
            "vehicleStatus": {
              "additionalVehicleStatus": {
                "electricVehicleStatus": {
                  "chargeLevel": "72",
                  "hvBatteryPreHeatingActive": false,
                  "chargerState": "0"
                }
              }
            }
          }
        }
        """#.utf8)
        let parsedChargerStateZeroFalse = ZeekrEUTSPClient.parseEUTSPPayloads(statusData: chargerStateZeroFalseFlagJSON)
        XCTAssertFalse(parsedChargerStateZeroFalse.isBatteryPreconditioningActive)
    }

    func testAutoSentryPolicyTrustedZonesAndFailClosed() {
        let home = TrustedZone(name: "Home", latitude: 59.3293, longitude: 18.0686, radiusMeters: 150)
        let settings = AutomationSettings(autoSentryEnabled: true, trustedZones: [home])

        var atHome = VehicleState.defaultMock
        atHome.isLocked = true
        atHome.isSentryArmed = false
        atHome.location = VehicleLocation(locality: "Stockholm", latitude: 59.3295, longitude: 18.0688)
        XCTAssertEqual(
            VehicleAutomationPolicy.evaluateAutoSentry(
                state: atHome,
                settings: settings,
                previousEpisode: nil,
                hasFreshTelemetry: true
            ),
            .skipInsideTrustedZone(name: "Home")
        )

        var away = atHome
        away.location = VehicleLocation(locality: "City", latitude: 59.3500, longitude: 18.1000)
        XCTAssertEqual(
            VehicleAutomationPolicy.evaluateAutoSentry(
                state: away,
                settings: settings,
                previousEpisode: nil,
                hasFreshTelemetry: true
            ),
            .arm
        )

        // Fail closed when telemetry is stale or coordinates are invalid (0,0)
        XCTAssertEqual(
            VehicleAutomationPolicy.evaluateAutoSentry(
                state: away,
                settings: settings,
                previousEpisode: nil,
                hasFreshTelemetry: false
            ),
            .skipLocationUnavailable
        )
        var zeroLoc = away
        zeroLoc.location = VehicleLocation(locality: "Unknown", latitude: 0, longitude: 0)
        XCTAssertEqual(
            VehicleAutomationPolicy.evaluateAutoSentry(
                state: zeroLoc,
                settings: settings,
                previousEpisode: nil,
                hasFreshTelemetry: true
            ),
            .skipLocationUnavailable
        )

        // Same lock episode should not re-arm; moving > 200 m counts as a new episode
        let episode = SentryLockEpisode(latitude: away.location.latitude, longitude: away.location.longitude)
        XCTAssertEqual(
            VehicleAutomationPolicy.evaluateAutoSentry(
                state: away,
                settings: settings,
                previousEpisode: episode,
                hasFreshTelemetry: true
            ),
            .skipAlreadyHandled
        )
        var moved = away
        moved.location = VehicleLocation(locality: "Mall", latitude: 59.3600, longitude: 18.1000)
        XCTAssertEqual(
            VehicleAutomationPolicy.evaluateAutoSentry(
                state: moved,
                settings: settings,
                previousEpisode: episode,
                hasFreshTelemetry: true
            ),
            .arm
        )
    }

    func testAutoBatteryPreconditioningPolicyThreshold() {
        let settings = AutomationSettings(autoBatteryPreconditioningEnabled: true, batteryPreconditioningThresholdC: 5.0)
        var coldState = VehicleState.defaultMock
        coldState.exteriorTempC = 4.9
        coldState.isBatteryPreconditioningActive = false
        XCTAssertTrue(VehicleAutomationPolicy.shouldAutoPreconditionBattery(state: coldState, settings: settings, hasFreshTelemetry: true))

        coldState.exteriorTempC = 5.0
        XCTAssertFalse(VehicleAutomationPolicy.shouldAutoPreconditionBattery(state: coldState, settings: settings, hasFreshTelemetry: true))

        coldState.exteriorTempC = 1.0
        coldState.isBatteryPreconditioningActive = true
        XCTAssertFalse(VehicleAutomationPolicy.shouldAutoPreconditionBattery(state: coldState, settings: settings, hasFreshTelemetry: true))
    }

    @MainActor
    func testVehicleStoreClimateColdAutoPreconditionAndAutoSentryOnLock() async throws {
        var initial = VehicleState.defaultMock
        initial.isClimateActive = false
        initial.isBatteryPreconditioningActive = false
        initial.exteriorTempC = 2.0
        initial.isLocked = false
        initial.isSentryArmed = false
        initial.location = VehicleLocation(locality: "City Center", latitude: 59.3500, longitude: 18.1000)

        let mockClient = MockZeekrAPIClient(initialState: initial, simulatedLatencyNanoseconds: 0)
        let store = VehicleStore(apiClient: mockClient, initialState: initial)

        // 1. Adjusting temperature while climate is off updates target locally without enabling climate
        store.setAutomationNotificationsEnabled(false)
        store.setCabinTemperature(celsius: 24.0)
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(store.state.driverTempC, 24.0, accuracy: 0.01)
        XCTAssertFalse(store.state.isClimateActive)
        XCTAssertFalse(store.state.isBatteryPreconditioningActive)

        // 2. Turning climate on below 5°C uses the chosen target temp and auto-enables battery preconditioning
        store.toggleClimate()
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(store.state.isClimateActive)
        XCTAssertEqual(store.state.driverTempC, 24.0, accuracy: 0.01)
        XCTAssertTrue(store.state.isBatteryPreconditioningActive)

        // 2. Locking outside trusted zones auto-arms Sentry
        store.setAutoSentryEnabled(true)
        store.toggleLock()
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(store.state.isLocked)
        XCTAssertTrue(store.state.isSentryArmed)

        // 3. Unlocking then locking inside Home does NOT arm Sentry
        store.addTrustedZone(name: "Home", latitude: 59.3500, longitude: 18.1000, radiusMeters: 150)
        store.toggleSentry() // disarm manually
        store.toggleLock()   // unlock
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertFalse(store.state.isLocked)

        store.toggleLock()   // lock again at Home
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(store.state.isLocked)
        XCTAssertFalse(store.state.isSentryArmed)
    }

    func testTirePressureUnitToggleAndFormatting() {
        XCTAssertEqual(TirePressureUnit.bar.toggled, .psi)
        XCTAssertEqual(TirePressureUnit.psi.toggled, .bar)
        XCTAssertEqual(TirePressureUnit.bar.formattedValue(fromBar: 2.9), "2.9 bar")
        XCTAssertEqual(TirePressureUnit.psi.formattedValue(fromBar: 2.9), "42.1 psi")
        XCTAssertEqual(TirePressureUnit.psi.formattedValue(fromBar: 2.5), "36.3 psi")
    }

    func testVehicleLocationResolverAddressFormatting() {
        XCTAssertEqual(
            VehicleLocationResolver.formatAddressParts(
                thoroughfare: "Kungsgatan",
                subThoroughfare: "12",
                subLocality: "Norrmalm",
                locality: "Stockholm",
                administrativeArea: "Stockholm",
                country: "Sweden"
            ),
            "Kungsgatan 12, Norrmalm, Stockholm"
        )
        XCTAssertEqual(
            VehicleLocationResolver.formatAddressParts(
                thoroughfare: nil,
                subThoroughfare: nil,
                subLocality: "Stockholm",
                locality: "Stockholm",
                administrativeArea: "Stockholm",
                country: "Sweden"
            ),
            "Stockholm"
        )
        XCTAssertEqual(
            VehicleLocationResolver.formatAddressParts(
                thoroughfare: nil,
                subThoroughfare: nil,
                subLocality: nil,
                locality: nil,
                administrativeArea: "Skåne",
                country: "Sweden"
            ),
            "Skåne, Sweden"
        )
        XCTAssertNil(
            VehicleLocationResolver.formatAddressParts(
                thoroughfare: " ",
                subThoroughfare: nil,
                subLocality: nil,
                locality: nil,
                administrativeArea: nil,
                country: nil
            )
        )
    }

    @MainActor
    func testTrustedZoneAddressCodableAndStoreUpdate() throws {
        // Legacy JSON without `address` must decode with nil address
        let legacyJSON = Data("""
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "name": "Home",
          "latitude": 59.3293,
          "longitude": 18.0686,
          "radiusMeters": 150
        }
        """.utf8)
        let decodedLegacy = try JSONDecoder().decode(TrustedZone.self, from: legacyJSON)
        XCTAssertEqual(decodedLegacy.name, "Home")
        XCTAssertNil(decodedLegacy.address)

        // Round-trip with address
        let withAddress = TrustedZone(
            name: "Office",
            latitude: 59.3326,
            longitude: 18.0649,
            radiusMeters: 200,
            address: "Kungsgatan 10, Stockholm"
        )
        let encoded = try JSONEncoder().encode(withAddress)
        let decodedWithAddress = try JSONDecoder().decode(TrustedZone.self, from: encoded)
        XCTAssertEqual(decodedWithAddress.address, "Kungsgatan 10, Stockholm")

        // Store add + update
        let store = VehicleStore(apiClient: MockZeekrAPIClient(), initialState: .defaultMock)
        store.addTrustedZone(
            name: "Home",
            latitude: 59.3293,
            longitude: 18.0686,
            radiusMeters: 150,
            address: "Drottninggatan 1, Stockholm"
        )
        XCTAssertEqual(store.automationSettings.trustedZones.count, 1)
        let added = try XCTUnwrap(store.automationSettings.trustedZones.first)
        XCTAssertEqual(added.address, "Drottninggatan 1, Stockholm")

        store.updateTrustedZone(
            id: added.id,
            name: "Gym",
            latitude: 59.3400,
            longitude: 18.0700,
            radiusMeters: 250,
            address: "Sveavägen 50, Stockholm"
        )
        XCTAssertEqual(store.automationSettings.trustedZones.count, 1)
        let updated = try XCTUnwrap(store.automationSettings.trustedZones.first)
        XCTAssertEqual(updated.id, added.id)
        XCTAssertEqual(updated.name, "Gym")
        XCTAssertEqual(updated.latitude, 59.3400, accuracy: 0.0001)
        XCTAssertEqual(updated.longitude, 18.0700, accuracy: 0.0001)
        XCTAssertEqual(updated.radiusMeters, 250)
        XCTAssertEqual(updated.address, "Sveavägen 50, Stockholm")
    }

    func testParsedTelemetryLocationConfirmationAndFreshnessForAutoSentry() {
        let home = TrustedZone(name: "Home", latitude: 59.3293, longitude: 18.0686, radiusMeters: 150)
        let settings = AutomationSettings(autoSentryEnabled: true, trustedZones: [home])

        var baseAway = VehicleState.defaultMock
        baseAway.isLocked = true
        baseAway.isSentryArmed = false
        baseAway.location = VehicleLocation(locality: "City Center", latitude: 59.3500, longitude: 18.1000)

        // Missing GPS retains baseState display location, but marks hasConfirmedLocation = false
        let missingGPSData = Data("""
        {
          "code": "000000",
          "data": {
            "vehicleStatus": {
              "additionalVehicleStatus": {
                "drivingSafetyStatus": { "centralLockingStatus": "1" }
              }
            }
          }
        }
        """.utf8)
        let missingGPSState = ZeekrEUTSPClient.parseEUTSPPayloads(
            statusData: missingGPSData,
            baseState: baseAway,
            isFreshTelemetry: true
        )
        XCTAssertFalse(missingGPSState.hasConfirmedLocation)
        XCTAssertEqual(
            VehicleAutomationPolicy.evaluateAutoSentry(
                state: missingGPSState,
                settings: settings,
                previousEpisode: nil,
                hasFreshTelemetry: missingGPSState.isFreshTelemetry
            ),
            .skipLocationUnavailable
        )

        // (0, 0) GPS is rejected and leaves hasConfirmedLocation = false
        let zeroGPSData = Data("""
        {
          "code": "000000",
          "data": {
            "vehicleStatus": {
              "basicVehicleStatus": {
                "position": { "latitude": 0.0, "longitude": 0.0 }
              },
              "additionalVehicleStatus": {
                "drivingSafetyStatus": { "centralLockingStatus": "1" }
              }
            }
          }
        }
        """.utf8)
        let zeroGPSState = ZeekrEUTSPClient.parseEUTSPPayloads(
            statusData: zeroGPSData,
            baseState: baseAway,
            isFreshTelemetry: true
        )
        XCTAssertFalse(zeroGPSState.hasConfirmedLocation)
        XCTAssertEqual(
            VehicleAutomationPolicy.evaluateAutoSentry(
                state: zeroGPSState,
                settings: settings,
                previousEpisode: nil,
                hasFreshTelemetry: zeroGPSState.isFreshTelemetry
            ),
            .skipLocationUnavailable
        )

        // Valid GPS with isFreshTelemetry == false still fails closed
        let validGPSData = Data("""
        {
          "code": "000000",
          "data": {
            "vehicleStatus": {
              "basicVehicleStatus": {
                "position": { "latitude": 59.3600, "longitude": 18.1100 }
              },
              "additionalVehicleStatus": {
                "drivingSafetyStatus": { "centralLockingStatus": "1" }
              }
            }
          }
        }
        """.utf8)
        let staleValidGPS = ZeekrEUTSPClient.parseEUTSPPayloads(
            statusData: validGPSData,
            baseState: baseAway,
            isFreshTelemetry: false
        )
        XCTAssertTrue(staleValidGPS.hasConfirmedLocation)
        XCTAssertFalse(staleValidGPS.isFreshTelemetry)
        XCTAssertEqual(
            VehicleAutomationPolicy.evaluateAutoSentry(
                state: staleValidGPS,
                settings: settings,
                previousEpisode: nil,
                hasFreshTelemetry: staleValidGPS.isFreshTelemetry
            ),
            .skipLocationUnavailable
        )
    }

    func testSentryLockEpisodeOdometerTransitionAndLegacyDecoding() throws {
        let legacyJSON = Data("""
        {
          "latitude": 59.3500,
          "longitude": 18.1000,
          "handledAt": 0
        }
        """.utf8)
        let decodedLegacy = try JSONDecoder().decode(SentryLockEpisode.self, from: legacyJSON)
        XCTAssertNil(decodedLegacy.odometerKm)

        let settings = AutomationSettings(autoSentryEnabled: true, trustedZones: [])
        var parked = VehicleState.defaultMock
        parked.isLocked = true
        parked.isSentryArmed = false
        parked.odometerKm = 1234
        parked.location = VehicleLocation(locality: "City", latitude: 59.3500, longitude: 18.1000)

        let previousEpisode = SentryLockEpisode(
            latitude: 59.3500,
            longitude: 18.1000,
            odometerKm: 1234
        )
        XCTAssertEqual(
            VehicleAutomationPolicy.evaluateAutoSentry(
                state: parked,
                settings: settings,
                previousEpisode: previousEpisode,
                hasFreshTelemetry: true
            ),
            .skipAlreadyHandled
        )

        // Same coordinates after a drive (odometer increased) counts as a new episode
        parked.odometerKm = 1246
        XCTAssertEqual(
            VehicleAutomationPolicy.evaluateAutoSentry(
                state: parked,
                settings: settings,
                previousEpisode: previousEpisode,
                hasFreshTelemetry: true
            ),
            .arm
        )
    }

    @MainActor
    func testPendingOffStateCabinTargetSurvivesTelemetryRefresh() async throws {
        var initial = VehicleState.defaultMock
        initial.isClimateActive = false
        initial.driverTempC = 21.5
        initial.passengerTempC = 21.5
        initial.rearTempC = 21.0
        initial.exteriorTempC = 15.0

        let mockClient = StubAutomationAPIClient(initialState: initial)
        let store = VehicleStore(apiClient: mockClient, initialState: initial)
        store.setAutomationNotificationsEnabled(false)

        // User selects 24.0°C while climate is off, then locks/refreshes where car still reports 21.5°C
        store.setCabinTemperature(celsius: 24.0)
        store.toggleLock()
        store.refreshStatus(silent: true)
        try await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertEqual(store.state.driverTempC, 24.0, accuracy: 0.01)

        // Starting climate must send the preserved 24.0°C target
        store.toggleClimate()
        try await Task.sleep(nanoseconds: 50_000_000)

        let commands = await mockClient.recordedCommands()
        XCTAssertTrue(commands.contains(.setTargetTemperature(celsius: 24.0)))
        XCTAssertTrue(store.state.isClimateActive)
        XCTAssertEqual(store.state.driverTempC, 24.0, accuracy: 0.01)
    }

    @MainActor
    func testBatteryPreconditioningChainsOnlyAfterClimateSuccess() async throws {
        var initial = VehicleState.defaultMock
        initial.isClimateActive = false
        initial.isBatteryPreconditioningActive = false
        initial.exteriorTempC = 1.0

        let mockClient = StubAutomationAPIClient(initialState: initial)
        await mockClient.setShouldFailCommand { command in
            if case .setTargetTemperature = command { return true }
            return false
        }
        let store = VehicleStore(apiClient: mockClient, initialState: initial)
        store.setAutomationNotificationsEnabled(false)

        // Failed climate command must NOT trigger battery preconditioning
        store.toggleClimate()
        try await Task.sleep(nanoseconds: 50_000_000)

        var commands = await mockClient.recordedCommands()
        XCTAssertFalse(commands.contains(.setBatteryPreconditioning(true)))
        XCTAssertFalse(store.state.isClimateActive)
        XCTAssertFalse(store.state.isBatteryPreconditioningActive)

        // Succeeding climate command chains battery preconditioning
        await mockClient.setShouldFailCommand(nil)
        store.toggleClimate()
        try await Task.sleep(nanoseconds: 50_000_000)

        commands = await mockClient.recordedCommands()
        XCTAssertTrue(commands.contains(.setBatteryPreconditioning(true)))
        XCTAssertTrue(store.state.isClimateActive)
        XCTAssertTrue(store.state.isBatteryPreconditioningActive)
    }

    @MainActor
    func testAutoSentryRetriesAfterFailedArmCommand() async throws {
        var initial = VehicleState.defaultMock
        initial.isLocked = true
        initial.isSentryArmed = false
        initial.location = VehicleLocation(locality: "City Center", latitude: 59.3500, longitude: 18.1000)

        let mockClient = StubAutomationAPIClient(initialState: initial)
        await mockClient.setShouldFailCommand { command in
            command == .setSentry(armed: true)
        }
        let store = VehicleStore(apiClient: mockClient, initialState: initial)
        store.setAutomationNotificationsEnabled(false)
        store.setAutoSentryEnabled(true)
        try await Task.sleep(nanoseconds: 50_000_000)

        // First attempt failed -> Sentry stays disarmed and episode is NOT consumed
        XCTAssertFalse(store.state.isSentryArmed)
        let firstCount = await mockClient.recordedCommands().filter { $0 == .setSentry(armed: true) }.count
        XCTAssertEqual(firstCount, 1)

        // Next telemetry pass retries and succeeds
        await mockClient.setShouldFailCommand(nil)
        store.refreshStatus(silent: true)
        try await Task.sleep(nanoseconds: 50_000_000)

        let secondCount = await mockClient.recordedCommands().filter { $0 == .setSentry(armed: true) }.count
        XCTAssertEqual(secondCount, 2)
        XCTAssertTrue(store.state.isSentryArmed)
    }

    // MARK: - Wave 1 & Wave 2 Security, Parsing, Orchestration & Concurrency Tests

    func testRSAPasswordEncryptionFailsClosedOnInvalidKey() {
        XCTAssertNil(ZeekrCrypto.encryptPasswordRSA("secret-pw", publicKeyPEMOrBase64: ""))
        XCTAssertNil(ZeekrCrypto.encryptPasswordRSA("secret-pw", publicKeyPEMOrBase64: "not-a-valid-pem"))
    }

    func testStructuralJSONRedactionAuthAndTelemetry() {
        let json: [String: Any] = [
            "accessToken": "tok-123",
            "refreshToken": "ref-456",
            "password": "my-password",
            "email": "driver@example.com",
            "vin": "L6T79T2E5SN000001",
            "plateNo": "ABC123",
            "latitude": 59.3293,
            "longitude": 18.0686,
            "soc": 78,
            "data": [
                "code": "auth-grant-secret",
                "status": "OK"
            ]
        ]
        let payload = try! JSONSerialization.data(withJSONObject: json)
        let redacted = ZeekrEUTSPClient.sanitizedResponsePreview(from: payload, isAuthEndpoint: true)
        let decoded = try! JSONSerialization.jsonObject(with: Data(redacted.utf8)) as! [String: Any]

        XCTAssertEqual(decoded["accessToken"] as? String, "<redacted>")
        XCTAssertEqual(decoded["refreshToken"] as? String, "<redacted>")
        XCTAssertEqual(decoded["password"] as? String, "<redacted>")
        XCTAssertEqual(decoded["email"] as? String, "<redacted>")
        XCTAssertEqual(decoded["vin"] as? String, "<redacted>")
        XCTAssertEqual(decoded["plateNo"] as? String, "<redacted>")
        XCTAssertEqual(decoded["latitude"] as? String, "<redacted>")
        XCTAssertEqual(decoded["longitude"] as? String, "<redacted>")
        XCTAssertEqual(decoded["soc"] as? Int, 78)
        let nested = decoded["data"] as? [String: Any]
        XCTAssertEqual(nested?["code"] as? String, "<redacted>")
        XCTAssertEqual(nested?["status"] as? String, "OK")

        let bareAuthData = Data(#"{"data":"opaque-auth-code-xyz","status":"ok"}"#.utf8)
        let bareRedacted = ZeekrEUTSPClient.sanitizedResponsePreview(from: bareAuthData, isAuthEndpoint: true)
        let bareDecoded = try! JSONSerialization.jsonObject(with: Data(bareRedacted.utf8)) as! [String: Any]
        XCTAssertEqual(bareDecoded["data"] as? String, "<redacted>")
        XCTAssertEqual(bareDecoded["status"] as? String, "ok")
    }

    func testConnectionProfileDemoModeRoundTrip() throws {
        let profile = ZeekrConnectionProfile(
            mode: .demo,
            email: "demo@example.com",
            vin: "LVYZEEKR7X26EU001"
        )
        let data = try JSONEncoder().encode(profile)
        let decoded = try JSONDecoder().decode(ZeekrConnectionProfile.self, from: data)
        XCTAssertEqual(decoded.mode, .demo)
        XCTAssertEqual(decoded.email, "demo@example.com")

        // Legacy payloads missing "mode" default to .liveEU
        let legacyData = Data(#"{"email":"legacy@example.com"}"#.utf8)
        let legacyDecoded = try JSONDecoder().decode(ZeekrConnectionProfile.self, from: legacyData)
        XCTAssertEqual(legacyDecoded.mode, .liveEU)
    }

    func testResolveHTTPSURLRejectsInjectionAndHTTP() {
        XCTAssertNil(ZeekrConnectionProfile.resolveHTTPSURL(from: "http://example.com"))
        XCTAssertNil(ZeekrConnectionProfile.resolveHTTPSURL(from: "user:pass@example.com"))
        XCTAssertNil(ZeekrConnectionProfile.resolveHTTPSURL(from: "example.com/path"))
        XCTAssertNil(ZeekrConnectionProfile.resolveHTTPSURL(from: "example.com?q=1"))
        XCTAssertNil(ZeekrConnectionProfile.resolveHTTPSURL(from: "example.com#frag"))
        XCTAssertEqual(
            ZeekrConnectionProfile.resolveHTTPSURL(from: "eu-snc-tsp-api-gw.zeekrlife.com")?.absoluteString,
            "https://eu-snc-tsp-api-gw.zeekrlife.com"
        )
        XCTAssertEqual(
            ZeekrConnectionProfile.resolveHTTPSURL(from: "https://gateway-pub-azure.zeekr.eu")?.absoluteString,
            "https://gateway-pub-azure.zeekr.eu"
        )
    }

    func testParseIntRejectsOverflowAndBooleans() {
        XCTAssertNil(ZeekrTSPWireCodec.parseInt(Double.infinity))
        XCTAssertNil(ZeekrTSPWireCodec.parseInt(1e30))
        XCTAssertNil(ZeekrTSPWireCodec.parseInt(true))
        XCTAssertNil(ZeekrTSPWireCodec.parseInt(NSNumber(value: true)))
        XCTAssertNil(ZeekrTSPWireCodec.parseInt(42.6))
        XCTAssertEqual(ZeekrTSPWireCodec.parseInt(42.0), 42)
        XCTAssertEqual(ZeekrTSPWireCodec.parseInt("17"), 17)
    }

    func testValidateJSONEnvelopeRejectsHTMLAndErrorCodes() async throws {
        let client = ZeekrEUTSPClient(configuration: .productionEU, secrets: nil)

        do {
            try await client.validateJSONEnvelope(from: Data("<html>502 Bad Gateway</html>".utf8))
            XCTFail("Expected decodingFailed for HTML payload")
        } catch let error as ZeekrAPIError {
            guard case .decodingFailed = error else {
                return XCTFail("Unexpected ZeekrAPIError: \(error)")
            }
        }

        do {
            try await client.validateJSONEnvelope(from: Data())
            XCTFail("Expected decodingFailed for empty data")
        } catch let error as ZeekrAPIError {
            guard case .decodingFailed = error else {
                return XCTFail("Unexpected ZeekrAPIError: \(error)")
            }
        }

        do {
            try await client.validateJSONEnvelope(from: Data(#"{"code":"500","message":"fail"}"#.utf8))
            XCTFail("Expected commandRejected for error code 500")
        } catch let error as ZeekrAPIError {
            XCTAssertEqual(error, .commandRejected(code: "500", reason: "fail"))
        }

        try await client.validateJSONEnvelope(from: Data(#"{"code":"000000","data":{}}"#.utf8))
    }

    func testApplyTravelPlanUnder12HourLocale() {
        // Compute a fixed 14:35 UTC timestamp in ms
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = TimeZone.current
        comps.year = 2026
        comps.month = 6
        comps.day = 15
        comps.hour = 14
        comps.minute = 35
        let targetDate = comps.date!
        let scheduledMs = String(Int64(targetDate.timeIntervalSince1970 * 1000.0))

        var state = VehicleState.emptyLiveBaseline
        let dict: [String: Any] = [
            "command": "start",
            "btActive": true,
            "ac": true,
            "scheduledTime": scheduledMs
        ]
        ZeekrEUTSPClient.applyTravelPlan(from: dict, to: &state)
        XCTAssertTrue(state.travelPlan.isEnabled)
        XCTAssertTrue(state.travelPlan.batteryPreconditioning)
        XCTAssertTrue(state.travelPlan.acPreconditioning)
        XCTAssertEqual(state.travelPlan.departureTime, "14:35")
        XCTAssertEqual(state.travelPlan.scheduledTimeMs, scheduledMs)
    }

    func testTripOrchestratorPriorityAndZeroOptionGating() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = Date(timeIntervalSince1970: 1_765_000_000) // Saturday Dec 6 2025

        // Zero-option trip should never arm on car
        let zeroOptionTrip = FutureTripSchedule(
            departureDate: now.addingTimeInterval(3600),
            isEnabled: true,
            batteryPreconditioning: false,
            acPreconditioning: false,
            steeringWheelHeating: false
        )
        XCTAssertFalse(
            TripOrchestrator.isTripArmedOnCar(zeroOptionTrip, in: [zeroOptionTrip], masterEnabled: true, now: now, calendar: calendar)
        )

        // When nothing is armed and hadArmedPlan is false, buildCarTravelPlan avoids spurious OFF
        let idleResult = TripOrchestrator.buildCarTravelPlan(
            from: [zeroOptionTrip],
            masterEnabled: true,
            hadArmedPlan: false,
            currentTravelPlan: TravelSchedulePlan(isEnabled: false),
            now: now,
            calendar: calendar
        )
        XCTAssertNil(idleResult.plan)
        XCTAssertEqual(idleResult.signature, "OFF")

        // Same weekday tie-breaking picks soonest occurrence & sorts slots numerically
        let sameDaySoon = FutureTripSchedule(
            departureDate: now.addingTimeInterval(3600),
            isEnabled: true,
            batteryPreconditioning: true,
            acPreconditioning: true,
            steeringWheelHeating: false
        )
        let sameDayLater = FutureTripSchedule(
            departureDate: now.addingTimeInterval(7200),
            isEnabled: true,
            batteryPreconditioning: true,
            acPreconditioning: false,
            steeringWheelHeating: false
        )
        let otherDay = FutureTripSchedule(
            departureDate: now.addingTimeInterval(48 * 3600),
            isEnabled: true,
            batteryPreconditioning: true,
            acPreconditioning: false,
            steeringWheelHeating: false
        )
        let trips = [sameDayLater, otherDay, sameDaySoon]
        XCTAssertTrue(TripOrchestrator.isTripArmedOnCar(sameDaySoon, in: trips, masterEnabled: true, now: now, calendar: calendar))
        XCTAssertFalse(TripOrchestrator.isTripArmedOnCar(sameDayLater, in: trips, masterEnabled: true, now: now, calendar: calendar))

        let built = TripOrchestrator.buildCarTravelPlan(
            from: trips,
            masterEnabled: true,
            hadArmedPlan: false,
            currentTravelPlan: TravelSchedulePlan(isEnabled: false),
            now: now,
            calendar: calendar
        )
        let builtPlan = built.plan
        XCTAssertNotNil(builtPlan)
        let days = builtPlan?.scheduleList.compactMap { Int($0.day) } ?? []
        XCTAssertEqual(days, days.sorted())
    }

    @MainActor
    func testFailedTripSyncDoesNotPersistSignature() async throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let stubKeychain = StubKeychainStore()
        try stubKeychain.saveProfile(ZeekrConnectionProfile(mode: .liveEU, vin: "L6T79T2E5SN123456"))
        let stubClient = StubAutomationAPIClient(initialState: .defaultMock)
        await stubClient.setShouldFailCommand { command in
            if case .setTravelPlan = command { return true }
            return false
        }

        let store = VehicleStore(
            apiClient: stubClient,
            initialState: .defaultMock,
            userDefaults: defaults,
            keychain: stubKeychain
        )
        store.addFutureTrip(
            departureDate: Date().addingTimeInterval(3600),
            batteryPreconditioning: true,
            acPreconditioning: true,
            steeringWheelHeating: false,
            repeatWeekly: false
        )
        try await Task.sleep(for: .milliseconds(80))

        // Failed .setTravelPlan must NOT persist signature
        XCTAssertNil(defaults.string(forKey: "zeekr7x.lastSyncedCarTripSignature"))
        let firstAttempts = await stubClient.recordedCommands().filter {
            if case .setTravelPlan = $0 { return true }
            return false
        }.count
        XCTAssertEqual(firstAttempts, 1)

        // Allow .setTravelPlan to succeed and re-sync
        await stubClient.setShouldFailCommand(nil)
        await store.runBackgroundTripSync()

        XCTAssertNotNil(defaults.string(forKey: "zeekr7x.lastSyncedCarTripSignature"))
        let totalAttempts = await stubClient.recordedCommands().filter {
            if case .setTravelPlan = $0 { return true }
            return false
        }.count
        XCTAssertEqual(totalAttempts, 2)
    }

    @MainActor
    func testBackgroundTripSyncDoesNotClobberStateWithDefaultMock() async {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let stubKeychain = StubKeychainStore()
        var customState = VehicleState.emptyLiveBaseline
        customState.stateOfChargePercent = 41
        let stubClient = StubAutomationAPIClient(initialState: customState)

        let store = VehicleStore(
            apiClient: stubClient,
            initialState: customState,
            userDefaults: defaults,
            keychain: stubKeychain
        )
        await store.runBackgroundTripSync()

        XCTAssertEqual(store.state.stateOfChargePercent, 41)
        XCTAssertNotEqual(store.state.stateOfChargePercent, VehicleState.defaultMock.stateOfChargePercent)
    }

    @MainActor
    func testOverlappingMultiDomainDispatchRollback() async throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var baseline = VehicleState.defaultMock
        baseline.isLocked = true
        baseline.isClimateActive = false

        let stubClient = StubAutomationAPIClient(initialState: baseline)
        await stubClient.setDelayNanoseconds(40_000_000)
        await stubClient.setShouldFailCommand { command in
            if case .setLocked = command { return true }
            return false
        }

        let store = VehicleStore(
            apiClient: stubClient,
            initialState: baseline,
            userDefaults: defaults,
            keychain: StubKeychainStore()
        )

        // Dispatch lock (will fail & roll back) and climate (succeeds) overlapping
        store.toggleLock()
        try await Task.sleep(for: .milliseconds(10))
        store.toggleClimate()

        try await Task.sleep(for: .milliseconds(120))

        XCTAssertTrue(store.state.isLocked, "Failed unlock must roll back to locked")
        XCTAssertTrue(store.state.isClimateActive, "Concurrent climate success must not be clobbered by lock rollback")
    }

    func testTirePressureStatusAndCompletedChargingETA() {
        XCTAssertEqual(TirePressureStatus.from(bar: 0.0), .unavailable)
        XCTAssertEqual(TirePressureStatus.from(bar: 1.8), .low)
        XCTAssertEqual(TirePressureStatus.from(bar: 2.5), .nominal)
        XCTAssertEqual(TirePressureStatus.from(bar: 3.3), .high)

        var completedState = VehicleState.defaultMock
        completedState.isCharging = true
        completedState.stateOfChargePercent = 80
        completedState.chargeLimitPercent = 80
        XCTAssertEqual(completedState.estimatedMinutesToLimit, 0)

        var reportedPowerState = VehicleState.defaultMock
        reportedPowerState.isCharging = true
        reportedPowerState.chargeMode = .ac22kW
        reportedPowerState.reportedChargePowerKW = 11.0
        reportedPowerState.stateOfChargePercent = 50
        reportedPowerState.chargeLimitPercent = 80
        // 30% of 94 kWh = 28.2 kWh at 11.0 kW => ~154 min (vs ~77 min at nominal 22 kW)
        XCTAssertEqual(reportedPowerState.estimatedMinutesToLimit, 154)
    }

    func testAutomationAndTripCodableForwardCompatibilityAndEpisodeTTL() throws {
        let emptyJSON = Data("{}".utf8)
        let settings = try JSONDecoder().decode(AutomationSettings.self, from: emptyJSON)
        XCTAssertFalse(settings.autoSentryEnabled)
        XCTAssertEqual(settings.batteryPreconditioningThresholdC, 5.0)
        XCTAssertTrue(settings.trustedZones.isEmpty)

        let hugeZoneData = Data(#"{"name":"Test","latitude":59.3,"longitude":18.0,"radiusMeters":9999}"#.utf8)
        let clampedHigh = try JSONDecoder().decode(TrustedZone.self, from: hugeZoneData)
        XCTAssertEqual(clampedHigh.radiusMeters, 500)

        let tinyZoneData = Data(#"{"name":"Test","latitude":59.3,"longitude":18.0,"radiusMeters":5}"#.utf8)
        let clampedLow = try JSONDecoder().decode(TrustedZone.self, from: tinyZoneData)
        XCTAssertEqual(clampedLow.radiusMeters, 50)

        _ = try JSONDecoder().decode(ChargingSchedulePlan.self, from: emptyJSON)
        _ = try JSONDecoder().decode(FutureTripSchedule.self, from: emptyJSON)

        let now = Date()
        var state = VehicleState.defaultMock
        state.isLocked = true
        state.odometerKm = 1234
        state.location = VehicleLocation(locality: "Stockholm", latitude: 59.33, longitude: 18.07)

        let staleEpisode = SentryLockEpisode(
            latitude: 59.33,
            longitude: 18.07,
            odometerKm: 1234,
            handledAt: now.addingTimeInterval(-(VehicleAutomationPolicy.episodeTTLSeconds + 60))
        )
        XCTAssertTrue(
            VehicleAutomationPolicy.isNewLockEpisode(state: state, previous: staleEpisode, now: now),
            "Episodes older than 12 hours should re-evaluate as a new episode"
        )
    }

    // MARK: - PR Review Follow-Up Tests

    func testMissingLockTelemetryFailsClosedForAutoSentry() {
        let settings = AutomationSettings(autoSentryEnabled: true, trustedZones: [])
        let missingLockJSON = Data("""
        {
          "code": "000000",
          "data": {
            "vehicleStatus": {
              "basicVehicleStatus": {
                "position": { "latitude": 59.3600, "longitude": 18.1100 }
              }
            }
          }
        }
        """.utf8)
        let parsed = ZeekrEUTSPClient.parseEUTSPPayloads(
            statusData: missingLockJSON,
            baseState: .emptyLiveBaseline,
            isFreshTelemetry: true
        )
        XCTAssertTrue(parsed.hasConfirmedLocation)
        XCTAssertFalse(parsed.hasConfirmedLockStatus)
        XCTAssertEqual(
            VehicleAutomationPolicy.evaluateAutoSentry(
                state: parsed,
                settings: settings,
                previousEpisode: nil,
                hasFreshTelemetry: parsed.isFreshTelemetry
            ),
            .skipLockStatusUnavailable
        )
    }

    func testMalformedAndUnserializableNonAuthJSONOmitsRawPayload() {
        let malformed = #"{"vin":"L6T79T2E5SN999999","accessToken":"secret-tok","latitude":59.32"#
        let sanitizedMalformed = ZeekrEUTSPClient.sanitizeJSONText(malformed, isAuthEndpoint: false)
        XCTAssertFalse(sanitizedMalformed.contains("L6T79T2E5SN999999"))
        XCTAssertFalse(sanitizedMalformed.contains("secret-tok"))
        XCTAssertFalse(sanitizedMalformed.contains("59.32"))
        XCTAssertTrue(sanitizedMalformed.contains("omitted non-JSON payload"))

        let previewMalformed = ZeekrEUTSPClient.sanitizedResponsePreview(
            from: Data(malformed.utf8),
            isAuthEndpoint: false
        )
        XCTAssertFalse(previewMalformed.contains("L6T79T2E5SN999999"))

        let rawFragment = #""L6T79T2E5SN999999""#
        let sanitizedFragment = ZeekrEUTSPClient.sanitizeJSONText(rawFragment, isAuthEndpoint: false)
        XCTAssertFalse(sanitizedFragment.contains("L6T79T2E5SN999999"))
        XCTAssertEqual(sanitizedFragment, "<omitted unserializable payload>")
    }

    func testTripOrchestratorPreservesExternalCarScheduleWhenQueueEmpty() {
        let activeExternal = TravelSchedulePlan(isEnabled: true, dayLabel: "Daily", departureTime: "07:30")

        let preserveResult = TripOrchestrator.buildCarTravelPlan(
            from: [],
            masterEnabled: true,
            hadArmedPlan: false,
            currentTravelPlan: activeExternal
        )
        XCTAssertNil(preserveResult.plan)
        XCTAssertEqual(preserveResult.signature, "OFF")

        let masterOffResult = TripOrchestrator.buildCarTravelPlan(
            from: [],
            masterEnabled: false,
            hadArmedPlan: false,
            currentTravelPlan: activeExternal
        )
        XCTAssertEqual(masterOffResult.plan?.isEnabled, false)

        let ownedResult = TripOrchestrator.buildCarTravelPlan(
            from: [],
            masterEnabled: true,
            hadArmedPlan: true,
            currentTravelPlan: activeExternal
        )
        XCTAssertEqual(ownedResult.plan?.isEnabled, false)
    }

    @MainActor
    func testAutoSentryDoesNotOverwriteConcurrentClimateCommand() async throws {
        var initial = VehicleState.defaultMock
        initial.isLocked = true
        initial.hasConfirmedLockStatus = true
        initial.isSentryArmed = false
        initial.isClimateActive = false
        initial.exteriorTempC = 15.0
        initial.location = VehicleLocation(locality: "City", latitude: 59.3500, longitude: 18.1000)

        let stubClient = StubAutomationAPIClient(initialState: initial)
        await stubClient.setCommandDelay { command in
            if case .setSentry(true) = command { return 80_000_000 }
            return 0
        }
        let store = VehicleStore(apiClient: stubClient, initialState: initial)
        store.setAutomationNotificationsEnabled(false)
        store.setAutoSentryEnabled(true)

        try await Task.sleep(for: .milliseconds(15))
        store.toggleClimate()
        try await Task.sleep(for: .milliseconds(140))

        XCTAssertTrue(store.state.isSentryArmed)
        XCTAssertTrue(store.state.isClimateActive, "Auto-Sentry completion must not overwrite a concurrent climate command")
    }

    @MainActor
    func testSentryLockEpisodeScopedPerVIN() async throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = StubKeychainStore()
        var profileA = ZeekrConnectionProfile(mode: .demo, vin: "VIN_ALPHA_001")
        try keychain.saveProfile(profileA)

        var initial = VehicleState.defaultMock
        initial.isLocked = true
        initial.hasConfirmedLockStatus = true
        initial.isSentryArmed = false
        initial.odometerKm = 1000
        initial.location = VehicleLocation(locality: "City", latitude: 59.3500, longitude: 18.1000)

        let stubClient = StubAutomationAPIClient(initialState: initial)
        let store = VehicleStore(
            apiClient: stubClient,
            initialState: initial,
            userDefaults: defaults,
            keychain: keychain
        )
        store.setAutomationNotificationsEnabled(false)
        store.setAutoSentryEnabled(true)
        try await Task.sleep(for: .milliseconds(60))

        let firstCount = await stubClient.recordedCommands().filter { $0 == .setSentry(armed: true) }.count
        XCTAssertEqual(firstCount, 1)
        XCTAssertNotNil(SentryLockEpisode.load(forVIN: "VIN_ALPHA_001", from: defaults))
        XCTAssertNil(SentryLockEpisode.load(forVIN: "VIN_BETA_002", from: defaults))

        // Switch active VIN to car B parked disarmed at the same coordinates with same odometer
        await stubClient.setState(initial)
        profileA.vin = "VIN_BETA_002"
        store.saveConnectionProfile(profileA)
        store.refreshStatus(silent: true)
        try await Task.sleep(for: .milliseconds(60))

        let secondCount = await stubClient.recordedCommands().filter { $0 == .setSentry(armed: true) }.count
        XCTAssertEqual(secondCount, 2, "Episode from VIN A must not suppress auto-Sentry on VIN B")
        XCTAssertNotNil(SentryLockEpisode.load(forVIN: "VIN_BETA_002", from: defaults))
    }

    @MainActor
    func testHandleScenePhaseActiveReloadsDiscoveredVINFromKeychain() throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = StubKeychainStore()
        try keychain.saveProfile(ZeekrConnectionProfile(mode: .liveEU, vin: ""))

        let store = VehicleStore(
            apiClient: StubAutomationAPIClient(initialState: .defaultMock),
            initialState: .defaultMock,
            userDefaults: defaults,
            keychain: keychain
        )
        XCTAssertEqual(store.activeVIN, "")

        // Simulate Shortcut discovering and persisting a real VIN in Keychain
        try keychain.saveProfile(ZeekrConnectionProfile(mode: .liveEU, vin: "L6T79T2E5SN123456"))
        store.handleScenePhaseActive()
        XCTAssertEqual(store.activeVIN, "L6T79T2E5SN123456")
    }

    @MainActor
    func testEnablingAutoSentryInLiveEUModeDoesNotArmFromOldCachedState() async throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = StubKeychainStore()
        try keychain.saveProfile(ZeekrConnectionProfile(mode: .liveEU, vin: "L6T79T2E5SN123456"))

        var cachedState = VehicleState.defaultMock
        cachedState.isLocked = true
        cachedState.hasConfirmedLockStatus = true
        cachedState.hasConfirmedLocation = true
        cachedState.isFreshTelemetry = true
        cachedState.isSentryArmed = false
        cachedState.location = VehicleLocation(locality: "Old Spot", latitude: 59.3500, longitude: 18.1000)

        let store = VehicleStore(
            apiClient: nil,
            initialState: cachedState,
            userDefaults: defaults,
            keychain: keychain
        )
        store.setAutomationNotificationsEnabled(false)
        store.setAutoSentryEnabled(true)
        try await Task.sleep(for: .milliseconds(50))

        XCTAssertFalse(store.state.isSentryArmed, "Live EU mode must not immediately arm from previously cached telemetry without a fresh live fetch")
    }

    @MainActor
    func testManualBatteryPreconditioningOffOverridesInFlightAutoStart() async throws {
        var initial = VehicleState.defaultMock
        initial.isClimateActive = false
        initial.isBatteryPreconditioningActive = false
        initial.exteriorTempC = 1.0
        initial.isFreshTelemetry = true

        let stubClient = StubAutomationAPIClient(initialState: initial)
        await stubClient.setCommandDelay { command in
            if command == .setBatteryPreconditioning(true) { return 80_000_000 }
            return 0
        }
        let store = VehicleStore(apiClient: stubClient, initialState: initial)
        store.setAutomationNotificationsEnabled(false)

        store.toggleClimate()
        try await Task.sleep(for: .milliseconds(25))
        store.toggleBatteryPreconditioning() // user explicitly turns off while auto-start is in flight
        try await Task.sleep(for: .milliseconds(140))

        XCTAssertFalse(store.state.isBatteryPreconditioningActive, "Stale auto-start response must not override a newer manual off command")
    }

    @MainActor
    func testAutoBatteryPreconditioningRequiresFreshTelemetry() async throws {
        let settings = AutomationSettings(autoBatteryPreconditioningEnabled: true, batteryPreconditioningThresholdC: 5.0)
        var staleColdState = VehicleState.defaultMock
        staleColdState.isClimateActive = false
        staleColdState.isBatteryPreconditioningActive = false
        staleColdState.exteriorTempC = 1.0
        staleColdState.isFreshTelemetry = false

        XCTAssertFalse(
            VehicleAutomationPolicy.shouldAutoPreconditionBattery(
                state: staleColdState,
                settings: settings,
                hasFreshTelemetry: true
            )
        )

        let stubClient = StubAutomationAPIClient(initialState: staleColdState)
        let store = VehicleStore(apiClient: stubClient, initialState: staleColdState)
        store.setAutomationNotificationsEnabled(false)

        store.toggleClimate()
        try await Task.sleep(for: .milliseconds(60))

        let commands = await stubClient.recordedCommands()
        XCTAssertFalse(commands.contains(.setBatteryPreconditioning(true)))
        XCTAssertFalse(store.state.isBatteryPreconditioningActive)
    }

    @MainActor
    func testExplicitConfirmationActionsDoNotReverseAlreadyChangedState() async throws {
        var initial = VehicleState.defaultMock
        initial.isLocked = false
        initial.isTailgateOpen = true
        initial.isFrunkOpen = true
        initial.isSentryArmed = false
        initial.isCharging = false

        let stubClient = StubAutomationAPIClient(initialState: initial)
        let store = VehicleStore(apiClient: stubClient, initialState: initial)

        store.setLocked(false)
        store.setTailgate(open: true)
        store.setFrunk(open: true)
        store.setSentry(armed: false)
        store.setCharging(active: false)
        try await Task.sleep(for: .milliseconds(50))

        let commands = await stubClient.recordedCommands()
        XCTAssertTrue(commands.isEmpty, "Explicit confirmation actions must be no-ops when telemetry already reflects the target state")
        XCTAssertFalse(store.state.isLocked)
        XCTAssertTrue(store.state.isTailgateOpen)
        XCTAssertTrue(store.state.isFrunkOpen)
        XCTAssertFalse(store.state.isSentryArmed)
        XCTAssertFalse(store.state.isCharging)
    }

    // MARK: - PR Review Round 2 Tests

    @MainActor
    func testDeletingFirstTripWhileStartInFlightStillSendsOffAfterStart() async throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let stubClient = StubAutomationAPIClient(initialState: .defaultMock)
        await stubClient.setCommandDelay { command in
            if case .setTravelPlan(let plan) = command, plan.isEnabled {
                return 80_000_000
            }
            return 0
        }

        let store = VehicleStore(
            apiClient: stubClient,
            initialState: .defaultMock,
            userDefaults: defaults,
            keychain: StubKeychainStore()
        )

        store.addFutureTrip(
            departureDate: Date().addingTimeInterval(3600),
            batteryPreconditioning: true,
            acPreconditioning: true,
            steeringWheelHeating: false,
            repeatWeekly: false
        )
        let addedID = try XCTUnwrap(store.futureTrips.first?.id)
        try await Task.sleep(for: .milliseconds(20))

        // Delete the trip while the initial enabled travel-plan command is still in flight
        store.deleteFutureTrip(id: addedID)
        try await Task.sleep(for: .milliseconds(160))

        let travelFlags: [Bool] = await stubClient.recordedCommands().compactMap {
            if case .setTravelPlan(let plan) = $0 { return plan.isEnabled }
            return nil
        }
        XCTAssertEqual(travelFlags, [true, false], "Deleting a pending trip must send OFF after the in-flight start")
        let vehicleState = await stubClient.currentState()
        XCTAssertFalse(vehicleState.travelPlan.isEnabled)
        XCTAssertEqual(defaults.string(forKey: "zeekr7x.lastSyncedCarTripSignature"), "OFF")
    }

    @MainActor
    func testManualBatteryOffSerializedAfterInFlightAutoStartOnVehicle() async throws {
        var initial = VehicleState.defaultMock
        initial.isClimateActive = false
        initial.isBatteryPreconditioningActive = false
        initial.exteriorTempC = 1.0
        initial.isFreshTelemetry = true
        initial.hasConfirmedExteriorTemp = true

        let stubClient = StubAutomationAPIClient(initialState: initial)
        await stubClient.setCommandDelay { command in
            if command == .setBatteryPreconditioning(true) { return 80_000_000 }
            return 0
        }
        let store = VehicleStore(apiClient: stubClient, initialState: initial)
        store.setAutomationNotificationsEnabled(false)

        store.toggleClimate()
        try await Task.sleep(for: .milliseconds(25))
        store.toggleBatteryPreconditioning()
        try await Task.sleep(for: .milliseconds(160))

        let batteryCommands = await stubClient.recordedCommands().filter {
            if case .setBatteryPreconditioning = $0 { return true }
            return false
        }
        XCTAssertEqual(
            batteryCommands,
            [.setBatteryPreconditioning(true), .setBatteryPreconditioning(false)],
            "Manual Off must be serialized after the in-flight auto-Start on the vehicle"
        )
        let vehicleState = await stubClient.currentState()
        XCTAssertFalse(vehicleState.isBatteryPreconditioningActive)
        XCTAssertFalse(store.state.isBatteryPreconditioningActive)
    }

    @MainActor
    func testManualSentryDisarmRecordsEpisodeAndDoesNotImmediatelyReArm() async throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = StubKeychainStore()
        try keychain.saveProfile(ZeekrConnectionProfile(mode: .demo, vin: "VIN_DISARM_TEST"))

        var initial = VehicleState.defaultMock
        initial.isLocked = true
        initial.hasConfirmedLockStatus = true
        initial.isSentryArmed = true
        initial.hasConfirmedLocation = true
        initial.isFreshTelemetry = true
        initial.location = VehicleLocation(locality: "City", latitude: 59.3500, longitude: 18.1000)

        let stubClient = StubAutomationAPIClient(initialState: initial)
        let store = VehicleStore(
            apiClient: stubClient,
            initialState: initial,
            userDefaults: defaults,
            keychain: keychain
        )
        store.setAutomationNotificationsEnabled(false)
        store.setAutoSentryEnabled(true)
        try await Task.sleep(for: .milliseconds(40))

        // Externally armed Sentry with no prior episode is manually disarmed
        store.setSentry(armed: false)
        try await Task.sleep(for: .milliseconds(40))
        store.refreshStatus(silent: true)
        try await Task.sleep(for: .milliseconds(40))

        XCTAssertFalse(store.state.isSentryArmed)
        XCTAssertNotNil(SentryLockEpisode.load(forVIN: "VIN_DISARM_TEST", from: defaults))
        let armCommands = await stubClient.recordedCommands().filter { $0 == .setSentry(armed: true) }
        XCTAssertTrue(armCommands.isEmpty, "Manual Sentry disarm must record the episode so Auto-Sentry does not immediately re-arm")
    }

    func testMissingExteriorTempFailsClosedForAutoBatteryPreconditioning() {
        let settings = AutomationSettings(
            autoBatteryPreconditioningEnabled: true,
            batteryPreconditioningThresholdC: 15.0
        )

        let missingTempJSON = Data("""
        {
          "code": "000000",
          "data": {
            "vehicleStatus": {
              "additionalVehicleStatus": {
                "climateStatus": { "interiorTemp": 18.0 }
              }
            }
          }
        }
        """.utf8)
        let missingTempState = ZeekrEUTSPClient.parseEUTSPPayloads(
            statusData: missingTempJSON,
            baseState: .emptyLiveBaseline,
            isFreshTelemetry: true
        )
        XCTAssertTrue(missingTempState.isFreshTelemetry)
        XCTAssertFalse(missingTempState.hasConfirmedExteriorTemp)
        XCTAssertFalse(
            VehicleAutomationPolicy.shouldAutoPreconditionBattery(
                state: missingTempState,
                settings: settings,
                hasFreshTelemetry: true
            )
        )

        let confirmedTempJSON = Data("""
        {
          "code": "000000",
          "data": {
            "vehicleStatus": {
              "additionalVehicleStatus": {
                "climateStatus": { "exteriorTemp": 4.0 }
              }
            }
          }
        }
        """.utf8)
        let confirmedTempState = ZeekrEUTSPClient.parseEUTSPPayloads(
            statusData: confirmedTempJSON,
            baseState: .emptyLiveBaseline,
            isFreshTelemetry: true
        )
        XCTAssertTrue(confirmedTempState.hasConfirmedExteriorTemp)
        XCTAssertTrue(
            VehicleAutomationPolicy.shouldAutoPreconditionBattery(
                state: confirmedTempState,
                settings: settings,
                hasFreshTelemetry: true
            )
        )
    }

    func testAuthenticatePropagatesCancellationAndPreservesSharedWaiter() async throws {
        let testKey = try Self.makeEphemeralRSAPublicKeyBase64()
        let secrets = ZeekrSigningSecrets(
            appId: "app",
            hmacAccessKey: "ak",
            hmacSecretKey: "sk",
            prodSecret: "ps",
            passwordPublicKey: testKey,
            vinKey: "0123456789ABCDEF",
            vinIV: "FEDCBA9876543210"
        )
        let credentials = ZeekrCredentials(email: "test@example.com", password: "secret", countryCode: "SE")

        // 1. Single caller cancellation cancels auth and never installs a session
        let singleID = UUID().uuidString
        let singleSession = MockURLProtocol.makeSession(testID: singleID) { request in
            try await Task.sleep(for: .seconds(5))
            return MockURLProtocol.jsonResponse(for: request, body: #"{"code":"000000","data":{}}"#)
        }
        defer { MockURLProtocol.removeHandler(for: singleID) }

        let singleClient = ZeekrEUTSPClient(
            configuration: .productionEU,
            secrets: secrets,
            isLiveNetworkEnabled: true,
            urlSession: singleSession
        )
        let singleTask = Task {
            try await singleClient.authenticate(credentials: credentials)
        }
        try await Task.sleep(for: .milliseconds(30))
        let cancelStart = ContinuousClock.now
        singleTask.cancel()
        do {
            _ = try await singleTask.value
            XCTFail("Expected CancellationError")
        } catch is CancellationError {
            // Expected
        }
        let cancelDuration = cancelStart.duration(to: .now)
        XCTAssertLessThan(cancelDuration, .seconds(1), "Cancellation must return immediately without awaiting slow auth")
        let storedSession = await singleClient.activeSession()
        XCTAssertNil(storedSession)

        // 2. Two shared waiters: cancelling waiter A must not cancel waiter B
        let sharedID = UUID().uuidString
        let sharedSession = MockURLProtocol.makeSession(testID: sharedID) { request in
            try await Task.sleep(for: .milliseconds(120))
            return MockURLProtocol.jsonResponse(for: request, body: #"{"code":"500","message":"server-check"}"#)
        }
        defer { MockURLProtocol.removeHandler(for: sharedID) }

        let sharedClient = ZeekrEUTSPClient(
            configuration: .productionEU,
            secrets: secrets,
            isLiveNetworkEnabled: true,
            urlSession: sharedSession
        )
        let waiterA = Task { try await sharedClient.authenticate(credentials: credentials) }
        try await Task.sleep(for: .milliseconds(15))
        let waiterB = Task { try await sharedClient.authenticate(credentials: credentials) }
        try await Task.sleep(for: .milliseconds(15))
        waiterA.cancel()

        do {
            _ = try await waiterA.value
            XCTFail("Waiter A should throw CancellationError")
        } catch is CancellationError {
            // Expected
        }

        do {
            _ = try await waiterB.value
            XCTFail("Waiter B should receive the backend error, not succeed")
        } catch is CancellationError {
            XCTFail("Cancelling waiter A must not cancel shared waiter B")
        } catch let apiError as ZeekrAPIError {
            XCTAssertEqual(apiError, .commandRejected(code: "500", reason: "server-check"))
        }
    }

    func testHeartbeatHTTP200WithCode079001MarksEndpointUnsupported() async throws {
        let testID = UUID().uuidString
        let heartbeatCounter = LockedValue(0)
        let urlSession = MockURLProtocol.makeSession(testID: testID) { request in
            let path = request.url?.path ?? ""
            if path.contains("heartbeat") || path.contains("online") || path.contains("terminal") {
                heartbeatCounter.withLock { $0 += 1 }
                return MockURLProtocol.jsonResponse(for: request, body: #"{"code":"079001","message":"unsupported"}"#)
            }
            return MockURLProtocol.jsonResponse(for: request, body: #"{"code":"000000","data":{}}"#)
        }
        defer { MockURLProtocol.removeHandler(for: testID) }

        let secrets = ZeekrSigningSecrets(
            appId: "app",
            hmacAccessKey: "ak",
            hmacSecretKey: "sk",
            prodSecret: "ps",
            vinKey: "0123456789ABCDEF",
            vinIV: "FEDCBA9876543210"
        )
        let session = ZeekrSession(
            accessToken: "tok",
            refreshToken: "ref",
            userId: "uid",
            expiresAt: Date().addingTimeInterval(3600)
        )
        let client = ZeekrEUTSPClient(
            configuration: .productionEU,
            secrets: secrets,
            session: session,
            isLiveNetworkEnabled: true,
            urlSession: urlSession
        )

        _ = try await client.sendCommand(.setLocked(true), vin: "L6T79T2E5SN123456")
        _ = try await client.sendCommand(.setLocked(true), vin: "L6T79T2E5SN123456")

        let finalCount = heartbeatCounter.withLock { $0 }
        XCTAssertEqual(finalCount, 1, "HTTP 200 heartbeat with code 079001 must disable subsequent heartbeat attempts")
    }

    @MainActor
    func testSupersededTravelPlanDoesNotOverwriteNewerSignature() async throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let stubClient = StubAutomationAPIClient(initialState: .defaultMock)
        await stubClient.setCommandDelay { command in
            if case .setTravelPlan(let plan) = command, plan.departureTime == "08:00" {
                return 80_000_000
            }
            return 0
        }

        let store = VehicleStore(
            apiClient: stubClient,
            initialState: .defaultMock,
            userDefaults: defaults,
            keychain: StubKeychainStore()
        )

        let planA = TravelSchedulePlan(isEnabled: true, dayLabel: "Today", departureTime: "08:00")
        let planB = TravelSchedulePlan(isEnabled: false, dayLabel: "Today", departureTime: "09:00")
        store.setTravelPlan(planA, syncedSignature: "SIG_A")
        try await Task.sleep(for: .milliseconds(15))
        store.setTravelPlan(planB, syncedSignature: "OFF")
        try await Task.sleep(for: .milliseconds(150))

        XCTAssertEqual(defaults.string(forKey: "zeekr7x.lastSyncedCarTripSignature"), "OFF")
    }

    @MainActor
    func testWarmAllClimateChainReconcilesIndependentlyDespiteConcurrentSeatCommands() async throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let statusFetchCounter = LockedValue(0)
        let batteryStartFlag = LockedValue(false)

        let testID = UUID().uuidString
        let urlSession = MockURLProtocol.makeSession(testID: testID) { request in
            let path = request.url?.path ?? ""
            if path.contains("/vehicle/status/latest") {
                let count = statusFetchCounter.withLock { value -> Int in
                    value += 1
                    return value
                }
                let climateOn = (count >= 2) ? "true" : "false"
                let statusJSON = """
                {
                  "code": "000000",
                  "data": {
                    "vehicleStatus": {
                      "additionalVehicleStatus": {
                        "climateStatus": {
                          "preClimateActive": \(climateOn),
                          "drvSetTemp": 22.0,
                          "exteriorTemp": 1.0
                        },
                        "electricVehicleStatus": {
                          "hvBatteryPreHeatingActive": false
                        }
                      }
                    }
                  }
                }
                """
                return MockURLProtocol.jsonResponse(for: request, body: statusJSON)
            }
            if path.contains("/remoteControl/control") || path.contains("/telematics/") {
                var bodyString = ""
                if let body = request.httpBody {
                    bodyString = String(data: body, encoding: .utf8) ?? ""
                } else if let stream = request.httpBodyStream {
                    stream.open()
                    defer { stream.close() }
                    var data = Data()
                    let bufferSize = 1024
                    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
                    defer { buffer.deallocate() }
                    while stream.hasBytesAvailable {
                        let read = stream.read(buffer, maxLength: bufferSize)
                        if read <= 0 { break }
                        data.append(buffer, count: read)
                    }
                    bodyString = String(data: data, encoding: .utf8) ?? ""
                }
                if bodyString.contains("ZAN") {
                    batteryStartFlag.withLock { $0 = true }
                } else if bodyString.contains("\"AC\"") {
                    // Delay climate start so seat/steering commands finish first and advance commandSequence
                    try await Task.sleep(for: .milliseconds(50))
                }
            }
            return MockURLProtocol.jsonResponse(for: request, body: #"{"code":"000000","data":{}}"#)
        }
        defer { MockURLProtocol.removeHandler(for: testID) }

        let keychain = StubKeychainStore()
        try keychain.saveProfile(
            ZeekrConnectionProfile(
                mode: .liveEU,
                email: "driver@example.com",
                password: "secret",
                vin: "L6T79T2E5SN123456",
                appId: "app",
                hmacAccessKey: "ak",
                hmacSecretKey: "sk",
                prodSecret: "ps",
                vinKey: "0123456789ABCDEF",
                vinIV: "FEDCBA9876543210"
            )
        )
        try keychain.saveSession(
            ZeekrSession(
                accessToken: "tok",
                refreshToken: "ref",
                userId: "uid",
                expiresAt: Date().addingTimeInterval(3600)
            )
        )

        var initial = VehicleState.defaultMock
        initial.isClimateActive = false
        initial.driverTempC = 22.0
        initial.isBatteryPreconditioningActive = false
        initial.exteriorTempC = 1.0
        initial.isFreshTelemetry = true
        initial.hasConfirmedExteriorTemp = true

        let store = VehicleStore(
            apiClient: nil,
            initialState: initial,
            userDefaults: defaults,
            keychain: keychain
        )
        store.configureLiveURLSessionForTesting(urlSession)
        store.reconciliationDelaysNanosecondsOverride = [10_000_000, 10_000_000]
        store.setAutomationNotificationsEnabled(false)

        // Seed lastSyncedAt via a fresh status refresh (reports climate off, exterior 1°C)
        await store.refreshStatusAsync(forceFresh: true)
        store.activateWarmAll()
        try await Task.sleep(for: .milliseconds(350))

        let didSendBatteryStart = batteryStartFlag.withLock { $0 }
        let totalStatusFetches = statusFetchCounter.withLock { $0 }
        XCTAssertTrue(didSendBatteryStart, "Expected automatic battery preconditioning (ZAN) to be sent after climate start")
        XCTAssertGreaterThanOrEqual(totalStatusFetches, 2, "Expected independent climate reconciliation to poll vehicle status")
        XCTAssertTrue(store.state.isClimateActive)
        XCTAssertFalse(
            store.state.isBatteryPreconditioningActive,
            "Climate chain reconciliation must run even when Warm All seat commands advance global commandSequence"
        )
    }

    @MainActor
    func testSetChargingClearsStaleTelemetryAndRestoresOnRollback() async throws {
        var initial = VehicleState.defaultMock
        initial.isPluggedIn = true
        initial.isChargePortOpen = true
        initial.isCharging = false
        initial.reportedChargePowerKW = 22.0
        initial.reportedChargeVoltageV = 400.0
        initial.reportedMinutesToFull = 95

        let stubClient = StubAutomationAPIClient(initialState: initial)
        await stubClient.setDelayNanoseconds(60_000_000)
        await stubClient.setShouldFailCommand { command in
            if case .setCharging(true) = command { return true }
            return false
        }

        let store = VehicleStore(apiClient: stubClient, initialState: initial)
        store.setCharging(active: true)

        XCTAssertTrue(store.state.isCharging)
        XCTAssertNil(store.state.reportedChargePowerKW)
        XCTAssertNil(store.state.reportedChargeVoltageV)
        XCTAssertNil(store.state.reportedMinutesToFull)
        XCTAssertEqual(store.state.liveChargePowerLabel, "--")
        XCTAssertEqual(store.state.liveChargeVoltageLabel, "--")
        XCTAssertEqual(store.state.estimatedTimeToLimitLabel, "--")

        try await Task.sleep(for: .milliseconds(120))

        XCTAssertFalse(store.state.isCharging)
        XCTAssertEqual(store.state.reportedChargePowerKW, 22.0)
        XCTAssertEqual(store.state.reportedChargeVoltageV, 400.0)
        XCTAssertEqual(store.state.reportedMinutesToFull, 95)
    }

    func testGroundShadowGeometryIsNormalizedForAllCameraAngles() {
        for angle in VehicleCameraAngle.allCases {
            let shadow = VehicleAngleGeometry.forAngle(angle).groundShadow
            XCTAssertFalse(shadow.ambientEllipses.isEmpty, "\(angle) must define ambient shadow ellipse")
            XCTAssertFalse(shadow.underbodyEllipses.isEmpty, "\(angle) must define underbody shadow ellipse")
            XCTAssertFalse(shadow.tireContacts.isEmpty, "\(angle) must define tire contact shadows")

            let allEllipses = shadow.ambientEllipses + shadow.underbodyEllipses + shadow.tireContacts
            for ellipse in allEllipses {
                XCTAssertTrue((0.0...1.0).contains(ellipse.center.x), "\(angle) center.x out of bounds")
                XCTAssertTrue((0.0...1.0).contains(ellipse.center.y), "\(angle) center.y out of bounds")
                XCTAssertGreaterThan(ellipse.size.width, 0.0, "\(angle) width must be positive")
                XCTAssertGreaterThan(ellipse.size.height, 0.0, "\(angle) height must be positive")
                XCTAssertTrue((0.0...1.0).contains(ellipse.opacity) && ellipse.opacity > 0.0, "\(angle) opacity must be in (0, 1]")
            }
        }
    }

    private static func makeEphemeralRSAPublicKeyBase64() throws -> String {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048
        ]
        var error: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, &error),
              let publicKey = SecKeyCopyPublicKey(privateKey),
              let rawData = SecKeyCopyExternalRepresentation(publicKey, &error) as Data?
        else {
            throw XCTSkip("Could not create ephemeral RSA key")
        }
        return rawData.base64EncodedString()
    }
}

private final class LockedValue<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: T

    init(_ initial: T) {
        self.storage = initial
    }

    func withLock<R>(_ operation: (inout T) -> R) -> R {
        lock.withLock { operation(&storage) }
    }
}

private final class StubKeychainStore: ZeekrKeychainStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var profile = ZeekrConnectionProfile()
    private var session: ZeekrSession?
    private let deviceId = "test-device-id"

    func loadProfile() -> ZeekrConnectionProfile { lock.withLock { profile } }
    func loadProfileResult() -> Result<ZeekrConnectionProfile?, ZeekrKeychainError> { .success(lock.withLock { profile }) }
    func saveProfile(_ profile: ZeekrConnectionProfile) throws { lock.withLock { self.profile = profile } }
    func loadSession() -> ZeekrSession? { lock.withLock { session } }
    func saveSession(_ session: ZeekrSession) throws { lock.withLock { self.session = session } }
    func clearSession() { lock.withLock { session = nil } }
    func loadOrCreateDeviceId() -> String { deviceId }
}

private actor StubAutomationAPIClient: ZeekrAPIClientProtocol {
    private var state: VehicleState
    private var commands: [VehicleCommand] = []
    private var shouldFailCommand: (@Sendable (VehicleCommand) -> Bool)?
    private var delayNanoseconds: UInt64 = 0
    private var commandDelayProvider: (@Sendable (VehicleCommand) -> UInt64)?

    init(initialState: VehicleState) {
        self.state = initialState
    }

    func setState(_ newState: VehicleState) {
        state = newState
    }

    func currentState() -> VehicleState {
        state
    }

    func setDelayNanoseconds(_ ns: UInt64) {
        delayNanoseconds = ns
    }

    func setCommandDelay(_ provider: (@Sendable (VehicleCommand) -> UInt64)?) {
        commandDelayProvider = provider
    }

    func setShouldFailCommand(_ predicate: (@Sendable (VehicleCommand) -> Bool)?) {
        shouldFailCommand = predicate
    }

    func recordedCommands() -> [VehicleCommand] {
        commands
    }

    func authenticate(credentials: ZeekrCredentials) async throws -> ZeekrSession {
        ZeekrSession(accessToken: "stub", refreshToken: "stub", userId: "stub", expiresAt: Date().addingTimeInterval(3600))
    }

    func refreshSession(_ session: ZeekrSession) async throws -> ZeekrSession {
        session
    }

    func fetchVehicleList() async throws -> [DiscoveredVehicle] {
        [DiscoveredVehicle(vin: "LVYZEEKR7X26EU001", modelName: "Zeekr 7X", plateNumber: "ZKR 77X", series: "7X")]
    }

    func fetchVehicleStatus(vin: String) async throws -> VehicleState {
        state
    }

    func sendCommand(_ command: VehicleCommand, vin: String) async throws -> (state: VehicleState, receipt: CommandReceipt) {
        commands.append(command)
        let effectiveDelay = commandDelayProvider?(command) ?? delayNanoseconds
        if effectiveDelay > 0 {
            try await Task.sleep(nanoseconds: effectiveDelay)
        }
        if shouldFailCommand?(command) == true {
            throw ZeekrAPIError.commandRejected(code: "500", reason: "Stubbed command failure")
        }
        switch command {
        case .setLocked(let locked):
            state.isLocked = locked
            state.hasConfirmedLockStatus = true
        case .setTargetTemperature(let celsius):
            state.isClimateActive = true
            state.driverTempC = celsius
            state.passengerTempC = celsius
            state.rearTempC = celsius
        case .setClimate(let active):
            state.isClimateActive = active
        case .setBatteryPreconditioning(let active):
            state.isBatteryPreconditioningActive = active
        case .setSentry(let armed):
            state.isSentryArmed = armed
        case .setTravelPlan(let plan):
            state.travelPlan = plan
        default:
            break
        }
        return (state: state, receipt: CommandReceipt(message: "OK"))
    }
}

private final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) async throws -> (HTTPURLResponse, Data)

    private static let lock = NSLock()
    private static var handlers: [String: Handler] = [:]
    private static let headerName = "X-Zeekr-Test-ID"

    private var activeTask: Task<Void, Never>?

    static func makeSession(testID: String, handler: @escaping Handler) -> URLSession {
        lock.lock()
        handlers[testID] = handler
        lock.unlock()

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        config.httpAdditionalHeaders = [headerName: testID]
        return URLSession(configuration: config)
    }

    static func removeHandler(for testID: String) {
        lock.lock()
        handlers.removeValue(forKey: testID)
        lock.unlock()
    }

    static func jsonResponse(for request: URLRequest, statusCode: Int = 200, body: String) -> (HTTPURLResponse, Data) {
        let url = request.url ?? URL(string: "https://example.com")!
        let response = HTTPURLResponse(
            url: url,
            statusCode: statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        return (response, Data(body.utf8))
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let testID = request.value(forHTTPHeaderField: Self.headerName) ?? ""
        Self.lock.lock()
        let handler = Self.handlers[testID]
        Self.lock.unlock()

        guard let handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }

        let capturedRequest = request
        activeTask = Task {
            do {
                let (response, data) = try await handler(capturedRequest)
                guard !Task.isCancelled else { return }
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                guard !Task.isCancelled else { return }
                client?.urlProtocol(self, didFailWithError: error)
            }
        }
    }

    override func stopLoading() {
        activeTask?.cancel()
        activeTask = nil
    }
}
