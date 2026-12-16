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

    func testStudioAssetResolutionAcrossChargingAndSentryStates() {
        let bundledAssets: Set<String> = [
            "zeekr7x-hero", "zeekr7x-hero-dark",
            "zeekr7x-hero-port-open", "zeekr7x-hero-port-open-dark",
            "zeekr7x-hero-connected", "zeekr7x-hero-connected-dark",
            "zeekr7x-hero-charging", "zeekr7x-hero-charging-dark",
            "zeekr7x-hero-sentry", "zeekr7x-hero-sentry-dark",
            "zeekr7x-side", "zeekr7x-side-dark",
            "zeekr7x-side-sentry-dark",
            "zeekr7x-rear34", "zeekr7x-rear34-dark",
            "zeekr7x-rear34-sentry-dark",
            "zeekr7x-rear34-port-open", "zeekr7x-rear34-port-open-dark",
            "zeekr7x-rear34-connected", "zeekr7x-rear34-connected-dark",
            "zeekr7x-rear34-charging", "zeekr7x-rear34-charging-dark"
        ]
        let exists: (String) -> Bool = { bundledAssets.contains($0) }

        var state = VehicleState.defaultMock
        state.isFrunkOpen = false
        state.isTailgateOpen = false
        state.isWindowsVented = false
        state.isPanoramicSunshadeClosed = false

        // Port Open Only (Unplugged)
        state.isChargePortOpen = true
        state.isPluggedIn = false
        state.isCharging = false
        state.isSentryArmed = false
        XCTAssertEqual(VehicleCameraAngle.front34.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-hero-port-open-dark")
        XCTAssertEqual(VehicleCameraAngle.front34.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-hero-port-open")
        XCTAssertEqual(VehicleCameraAngle.rear34.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-rear34-port-open-dark")
        XCTAssertEqual(VehicleCameraAngle.rear34.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-rear34-port-open")

        // Cable Connected Idle (takes priority over port-open and sentry)
        state.isPluggedIn = true
        state.isSentryArmed = true
        XCTAssertEqual(VehicleCameraAngle.front34.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-hero-connected-dark")
        XCTAssertEqual(VehicleCameraAngle.front34.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-hero-connected")
        XCTAssertEqual(VehicleCameraAngle.rear34.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-rear34-connected-dark")
        XCTAssertEqual(VehicleCameraAngle.rear34.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-rear34-connected")

        // Active Charging (takes priority over connected & sentry)
        state.isCharging = true
        XCTAssertEqual(VehicleCameraAngle.front34.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-hero-charging-dark")
        XCTAssertEqual(VehicleCameraAngle.front34.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-hero-charging")
        XCTAssertEqual(VehicleCameraAngle.rear34.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-rear34-charging-dark")
        XCTAssertEqual(VehicleCameraAngle.rear34.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-rear34-charging")

        // Sentry Armed (when closed & unplugged)
        state.isCharging = false
        state.isPluggedIn = false
        state.isChargePortOpen = false
        state.isSentryArmed = true
        XCTAssertEqual(VehicleCameraAngle.front34.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-hero-sentry-dark")
        XCTAssertEqual(VehicleCameraAngle.front34.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-hero-sentry")
        XCTAssertEqual(VehicleCameraAngle.side.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-side-sentry-dark")
        XCTAssertEqual(VehicleCameraAngle.side.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-side")
        XCTAssertEqual(VehicleCameraAngle.rear34.resolvedStudioAssetName(for: state, isDarkMode: true, assetExists: exists).name, "zeekr7x-rear34-sentry-dark")
        XCTAssertEqual(VehicleCameraAngle.rear34.resolvedStudioAssetName(for: state, isDarkMode: false, assetExists: exists).name, "zeekr7x-rear34")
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

    func testOpenZeekrAlignedClosureChargePortAndSentryPayloads() throws {
        // Frunk (System A)
        let frunkOpen = ZeekrCommandPayload.from(.setFrunk(open: true))
        XCTAssertEqual(frunkOpen.serviceId, "RDU")
        XCTAssertEqual(frunkOpen.command, "start")
        XCTAssertEqual(frunkOpen.serviceParameters, [ZeekrServiceParameter(key: "target", value: "hood")])
        XCTAssertFalse(ZeekrEUTSPClient.usesEcarxSystemB(serviceId: frunkOpen.serviceId))

        // Tailgate (System A: RDU/stop open, RDL/start close with target=trunk)
        let tailgateOpen = ZeekrCommandPayload.from(.setTailgate(open: true))
        XCTAssertEqual(tailgateOpen.serviceId, "RDU")
        XCTAssertEqual(tailgateOpen.command, "stop")
        XCTAssertEqual(tailgateOpen.serviceParameters, [ZeekrServiceParameter(key: "target", value: "trunk")])
        XCTAssertFalse(ZeekrEUTSPClient.usesEcarxSystemB(serviceId: tailgateOpen.serviceId))

        let tailgateClose = ZeekrCommandPayload.from(.setTailgate(open: false))
        XCTAssertEqual(tailgateClose.serviceId, "RDL")
        XCTAssertEqual(tailgateClose.command, "start")
        XCTAssertEqual(tailgateClose.serviceParameters, [ZeekrServiceParameter(key: "target", value: "trunk")])
        XCTAssertFalse(ZeekrEUTSPClient.usesEcarxSystemB(serviceId: tailgateClose.serviceId))

        // Charge Port (System A)
        let portOpen = ZeekrCommandPayload.from(.setChargePort(open: true))
        XCTAssertEqual(portOpen.serviceId, "RDO")
        XCTAssertEqual(portOpen.command, "start")
        XCTAssertEqual(portOpen.serviceParameters, [ZeekrServiceParameter(key: "target", value: "front-charge-lid")])
        XCTAssertFalse(ZeekrEUTSPClient.usesEcarxSystemB(serviceId: portOpen.serviceId))

        let portClose = ZeekrCommandPayload.from(.setChargePort(open: false))
        XCTAssertEqual(portClose.serviceId, "RDC")
        XCTAssertEqual(portClose.command, "stop")
        XCTAssertEqual(portClose.serviceParameters, [ZeekrServiceParameter(key: "target", value: "front-charge-lid")])
        XCTAssertFalse(ZeekrEUTSPClient.usesEcarxSystemB(serviceId: portClose.serviceId))

        // Sentry (System A, lowercase "rsm" key)
        let sentryOn = ZeekrCommandPayload.from(.setSentry(armed: true))
        XCTAssertEqual(sentryOn.serviceId, "RSM")
        XCTAssertEqual(sentryOn.command, "start")
        XCTAssertEqual(sentryOn.serviceParameters, [ZeekrServiceParameter(key: "rsm", value: "6")])
        XCTAssertFalse(ZeekrEUTSPClient.usesEcarxSystemB(serviceId: sentryOn.serviceId))

        let sentryOff = ZeekrCommandPayload.from(.setSentry(armed: false))
        XCTAssertEqual(sentryOff.serviceId, "RSM")
        XCTAssertEqual(sentryOff.command, "stop")
        XCTAssertEqual(sentryOff.serviceParameters, [ZeekrServiceParameter(key: "rsm", value: "6")])
    }

    func testSystemBEcarxControlEndpointAndSigning() async throws {
        let vin = "L6T79T2E5SN000001"
        let endpoint = ZeekrEUTSPEndpoint.ecarxControl(vin: vin)
        XCTAssertEqual(endpoint.httpMethod, "PUT")
        XCTAssertEqual(endpoint.path, "/remote-control/vehicle/telematics/\(vin)")
        XCTAssertEqual(endpoint.vinForHeader, vin)
        XCTAssertTrue(endpoint.requiresAuthentication)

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
        let body = Data(#"{"command":"start","creator":"tc","operationScheduling":{},"serviceId":"RDU_2","serviceParameters":[{"key":"target","value":"trunk"}],"timestamp":"1765280000000","userId":"12345"}"#.utf8)
        let request = try await client.buildSignedRequest(endpoint: endpoint, bodyData: body)

        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(request.url?.path, "/remote-control/vehicle/telematics/\(vin)")
        XCTAssertFalse((request.value(forHTTPHeaderField: "X-SIGNATURE") ?? "").isEmpty)
        XCTAssertFalse((request.value(forHTTPHeaderField: "X-VIN") ?? "").isEmpty)
        XCTAssertNotEqual(request.value(forHTTPHeaderField: "X-VIN"), vin)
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

        let tailgateEndpoint = ZeekrEUTSPEndpoint.remoteCommand(vin: vin, serviceId: "RDU_2")
        XCTAssertEqual(tailgateEndpoint.httpMethod, "POST")
        XCTAssertEqual(tailgateEndpoint.path, "/ms-remote-control/v1.0/remoteControl/control")
        XCTAssertEqual(tailgateEndpoint.vinForHeader, vin)
        let tailgateBody = Data(#"{"command":"start","serviceId":"RDU_2","setting":{"serviceParameters":[{"key":"target","value":"trunk"}]}}"#.utf8)
        let tailgateRequest = try await client.buildSignedRequest(endpoint: tailgateEndpoint, bodyData: tailgateBody)
        XCTAssertEqual(tailgateRequest.httpMethod, "POST")
        XCTAssertEqual(tailgateRequest.url?.path, "/ms-remote-control/v1.0/remoteControl/control")
        XCTAssertFalse((tailgateRequest.value(forHTTPHeaderField: "X-SIGNATURE") ?? "").isEmpty)
        XCTAssertFalse((tailgateRequest.value(forHTTPHeaderField: "X-VIN") ?? "").isEmpty)
        XCTAssertNotEqual(tailgateRequest.value(forHTTPHeaderField: "X-VIN"), vin)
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
        XCTAssertEqual(zanEndpoint, .chargingControl(vin: "TESTVIN123"))
        XCTAssertEqual(zanEndpoint.path, "/ms-charge-manage/api/v1.0/charge/control")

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
}
