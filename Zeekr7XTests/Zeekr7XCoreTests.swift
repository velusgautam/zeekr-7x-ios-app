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

        state.isCharging = true
        state.chargeMode = .ac22kW
        XCTAssertEqual(state.liveChargePowerLabel, "22.0 kW")
        XCTAssertEqual(state.liveChargeVoltageLabel, "400 V 3P")
        XCTAssertEqual(state.estimatedMinutesToLimit, 5)

        state.chargeMode = .dc420kW
        XCTAssertEqual(state.liveChargePowerLabel, "362 kW")
        XCTAssertEqual(state.liveChargeVoltageLabel, "812 V DC")
        XCTAssertEqual(state.estimatedMinutesToLimit, 2)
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

    func testDeterministicHMACRequestSignature() {
        let secrets = ZeekrSigningSecrets(
            appId: "zeekr-eu-ios-test",
            hmacAccessKey: "test-access-key",
            hmacSecretKey: "test-secret-key-never-commit"
        )
        let signer = ZeekrRequestSigner(
            secrets: secrets,
            signatureVersion: ZeekrEUConfiguration.productionEU.apiSignatureVersion
        )

        let body = Data(#"{"serviceId":"RDL","command":"lock"}"#.utf8)
        let headersA = signer.sign(
            method: "PUT",
            path: "/remote-control/vehicle/telematics/L6T79T2E5SN000001",
            query: "",
            body: body,
            timestampMs: 1_765_280_000_000,
            nonce: "fixed-nonce-001",
            accessToken: "sample-bearer"
        )
        let headersB = signer.sign(
            method: "PUT",
            path: "/remote-control/vehicle/telematics/L6T79T2E5SN000001",
            query: "",
            body: body,
            timestampMs: 1_765_280_000_000,
            nonce: "fixed-nonce-001",
            accessToken: "sample-bearer"
        )

        XCTAssertEqual(headersA["X-SIGNATURE"], headersB["X-SIGNATURE"])
        XCTAssertFalse((headersA["X-SIGNATURE"] ?? "").isEmpty)
        XCTAssertEqual(headersA["X-APP-ID"], "zeekr-eu-ios-test")
        XCTAssertEqual(headersA["X-TIMESTAMP"], "1765280000000")
        XCTAssertEqual(headersA["X-OPERATOR-CODE"], "ZEEKR_EU")
        XCTAssertEqual(headersA["Authorization"], "Bearer sample-bearer")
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

        // 2. Cable Connected · Charging Stopped (actual CX1E-EU payload from zeekr_capabilities.json)
        let pausedStatus = Data(#"""
        {"data":{"additionalVehicleStatus":{"electricVehicleStatus":{"chargeLevel":"84.0","isCharging":false,"isPluggedIn":false,"statusOfChargerConnection":"1","chargeLidAcStatus":"2","chargeLidDcAcStatus":"1","dcDcConnectStatus":"0","chargeSts":"3","chargerState":"4","chargeIAct":"0.0","chargeUAct":"0.0"}}}}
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
}
