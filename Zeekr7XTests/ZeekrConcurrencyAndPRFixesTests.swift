import SwiftUI
import XCTest
#if canImport(WeatherKit)
import WeatherKit
#endif
@testable import Zeekr7X

final class ZeekrConcurrencyAndPRFixesTests: XCTestCase {

    // MARK: - PR-9: Gregorian Winter Resolution Under Non-Gregorian Calendars

    func testNordicSeasonUsesGregorianMonthsUnderIslamicCalendar() {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = TimeZone(secondsFromGMT: 0)!
        let julyDate = gregorian.date(from: DateComponents(year: 2026, month: 7, day: 15))!
        let decemberDate = gregorian.date(from: DateComponents(year: 2026, month: 12, day: 20))!

        var islamic = Calendar(identifier: .islamicCivil)
        islamic.timeZone = TimeZone(secondsFromGMT: 0)!

        XCTAssertEqual(
            NordicSeason.resolve(exteriorTempC: 22.0, date: julyDate, latitude: 59.33, calendar: islamic),
            .summer
        )
        XCTAssertEqual(
            NordicSeason.resolve(exteriorTempC: 10.0, date: decemberDate, latitude: 59.33, calendar: islamic),
            .winter
        )
    }

    // MARK: - P0: updateLocation Preserves Previously Geocoded Locality Outside Stockholm

    func testUpdateLocationPreservesLocalityOutsideStockholm() throws {
        var base = VehicleState.emptyLiveBaseline
        base.location = VehicleLocation(locality: "Gothenburg, Sweden", latitude: 57.7089, longitude: 11.9746)
        base.hasConfirmedLocation = true

        let statusJSON: [String: Any] = [
            "data": [
                "vehicleStatus": [
                    "basicVehicleStatus": [
                        "position": [
                            "latitude": 57.7090,
                            "longitude": 11.9747
                        ]
                    ]
                ]
            ]
        ]
        let statusData = try JSONSerialization.data(withJSONObject: statusJSON)
        let parsed = ZeekrTSPWireCodec.parseEUTSPPayloads(statusData: statusData, baseState: base, isFreshTelemetry: true)

        XCTAssertTrue(parsed.hasConfirmedLocation)
        XCTAssertEqual(parsed.location.locality, "Gothenburg, Sweden")
    }

    // MARK: - VehicleStateMachine Invariant Fixes

    func testUnlockAutomaticallyDisarmsSentry() {
        var state = VehicleState.defaultMock
        state.isLocked = true
        state.isSentryArmed = true

        let result = VehicleStateMachine.transition(from: state, currentAngle: .front34, event: .userAction(.setLocked(false)))
        XCTAssertTrue(result.accepted)
        XCTAssertFalse(result.nextState.isLocked)
        XCTAssertFalse(result.nextState.isSentryArmed)
    }

    func testStartChargingRejectedWhenUnpluggedInLiveModeAndAllowedInDemo() {
        var unplugged = VehicleState.defaultMock
        unplugged.isPluggedIn = false
        unplugged.isCharging = false

        let liveResult = VehicleStateMachine.transition(
            from: unplugged,
            currentAngle: .front34,
            event: .userAction(.setCharging(active: true)),
            allowSimulatedPlugIn: false
        )
        XCTAssertFalse(liveResult.accepted)
        XCTAssertFalse(liveResult.nextState.isCharging)

        let demoResult = VehicleStateMachine.transition(
            from: unplugged,
            currentAngle: .front34,
            event: .userAction(.setCharging(active: true)),
            allowSimulatedPlugIn: true
        )
        XCTAssertTrue(demoResult.accepted)
        XCTAssertTrue(demoResult.nextState.isCharging)
    }

    // MARK: - Scheduling Fixes & Greg A.2 Car Drift Detection

    func testFutureTripScheduleFormattedDateRespectsInjectedCalendarAndWeeklyGraceWindow() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = utc.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 10, minute: 0))!
        let fiveDaysLater = utc.date(from: DateComponents(year: 2026, month: 6, day: 6, hour: 23, minute: 30))!
        let trip = FutureTripSchedule(departureDate: fiveDaysLater, repeatWeekly: false)

        // With UTC calendar it should be Jun 6 (not shifted to Jun 7 in +02:00 zones)
        let utcLabel = trip.formattedDateLabel(relativeTo: now, calendar: utc)
        XCTAssertTrue(utcLabel.contains("6"), "Expected UTC day 6 in label, got: \(utcLabel)")

        // Weekly trip 5 minutes past departure keeps grace window on occurrence
        let fiveMinAgo = now.addingTimeInterval(-5 * 60)
        let weekly = FutureTripSchedule(departureDate: fiveMinAgo, repeatWeekly: true)
        XCTAssertEqual(weekly.nextOccurrence(relativeTo: now, calendar: utc), fiveMinAgo)
    }

    func testTripOrchestratorCarPlanDriftDetection() {
        let desired = TravelSchedulePlan(
            isEnabled: true,
            dayLabel: "Mon",
            departureTime: "07:30",
            batteryPreconditioning: true,
            acPreconditioning: true,
            steeringWheelHeating: false,
            scheduleList: [TravelScheduleSlot(day: "1", startTime: "07:30", timerActivation: "1")]
        )
        var matchingCar = desired
        XCTAssertTrue(TripOrchestrator.carPlanMatchesDesired(carPlan: matchingCar, desiredPlan: desired))

        matchingCar.isEnabled = false
        XCTAssertFalse(TripOrchestrator.carPlanMatchesDesired(carPlan: matchingCar, desiredPlan: desired))

        var shiftedTimeCar = desired
        shiftedTimeCar.scheduleList = [TravelScheduleSlot(day: "1", startTime: "08:00", timerActivation: "1")]
        XCTAssertFalse(TripOrchestrator.carPlanMatchesDesired(carPlan: shiftedTimeCar, desiredPlan: desired))
    }

    // MARK: - PR-1: Reject Stale Refresh After Switching Vehicles

    @MainActor
    func testRefreshStatusDiscardsStaleSnapshotAfterVehicleSwitch() async throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let gate = AsyncRefreshGate()
        let transport = AsyncTestTransport(refreshGate: gate)
        var stateA = VehicleState.defaultMock
        stateA.stateOfChargePercent = 33
        await transport.setState(stateA, forVIN: "L6T79T2E5SN000001")

        let keychain = SimpleTestKeychain()
        try keychain.saveProfile(ZeekrConnectionProfile(mode: .demo, vin: "L6T79T2E5SN000001"))

        let store = VehicleStore(apiClient: transport, userDefaults: defaults, keychain: keychain)
        store.refreshStatus(silent: true, forceFresh: true)
        await gate.waitUntilStarted()

        // Switch active vehicle before A's refresh completes.
        store.saveConnectionProfile(ZeekrConnectionProfile(mode: .demo, vin: "L6T79T2E5SN000002"))
        await gate.release()
        try await Task.sleep(for: .milliseconds(60))

        XCTAssertNotEqual(store.state.stateOfChargePercent, 33, "Stale refresh from vehicle A must not overwrite vehicle B")
    }

    // MARK: - PR-2: Abort Climate Chain on Vehicle Switch

    @MainActor
    func testClimateStartChainAbortsWhenVehicleSwitchesMidFlight() async throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var initial = VehicleState.defaultMock
        initial.isClimateActive = false
        initial.exteriorTempC = -4.0
        initial.hasConfirmedExteriorTemp = true
        initial.isBatteryPreconditioningActive = false

        let transport = AsyncTestTransport(executionMode: .asyncReconciled)
        await transport.setState(initial, forVIN: "L6T79T2E5SN000001")
        let gate = AsyncRefreshGate()
        await transport.setCommandGate(gate)

        let keychain = SimpleTestKeychain()
        try keychain.saveProfile(ZeekrConnectionProfile(mode: .liveEU, vin: "L6T79T2E5SN000001"))

        let store = VehicleStore(apiClient: transport, initialState: initial, userDefaults: defaults, keychain: keychain)
        store.reconciliationDelaysNanosecondsOverride = [10_000_000]
        store.setAutoBatteryPreconditioningEnabled(true)
        store.toggleClimate()
        await gate.waitUntilStarted()

        // Switch to another vehicle while climate start is awaiting response.
        store.saveConnectionProfile(ZeekrConnectionProfile(mode: .liveEU, vin: "L6T79T2E5SN000002"))
        await gate.release()
        try await Task.sleep(for: .milliseconds(80))

        let sent = await transport.recordedCommands
        let batterySentToCarB = sent.contains { item in
            if case .setBatteryPreconditioning(true) = item.command, item.vin == "L6T79T2E5SN000002" {
                return true
            }
            return false
        }
        XCTAssertFalse(batterySentToCarB, "Climate chain must never send battery preconditioning to newly selected vehicle")
    }

    // MARK: - PR-3: Auto-Sentry & Manual Disarm Serialized on .sentry Domain

    @MainActor
    func testAutoSentryAndManualDisarmSerializeInFIFOOrder() async throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var initial = VehicleState.defaultMock
        initial.isLocked = true
        initial.hasConfirmedLockStatus = true
        initial.isSentryArmed = false
        initial.hasConfirmedLocation = true
        initial.isFreshTelemetry = true
        initial.location = VehicleLocation(locality: "Stockholm", latitude: 59.35, longitude: 18.10)

        let transport = AsyncTestTransport(executionMode: .synchronousState)
        await transport.setState(initial, forVIN: "L6T79T2E5SN000001")
        let gate = AsyncRefreshGate()
        await transport.setCommandGate(gate)

        let keychain = SimpleTestKeychain()
        try keychain.saveProfile(ZeekrConnectionProfile(mode: .demo, vin: "L6T79T2E5SN000001"))

        let store = VehicleStore(apiClient: transport, initialState: initial, userDefaults: defaults, keychain: keychain)
        store.setAutoSentryEnabled(true) // triggers serialized auto-arm
        await gate.waitUntilStarted()

        // Manual disarm queued immediately while auto-arm is in flight.
        store.setSentry(armed: false)
        await gate.release()
        try await Task.sleep(for: .milliseconds(100))

        let sentryOps = await transport.recordedCommands.compactMap { item -> Bool? in
            if case .setSentry(let armed) = item.command { return armed }
            return nil
        }
        XCTAssertEqual(sentryOps, [true, false], "Manual disarm must strictly execute after auto-arm")
        XCTAssertFalse(store.state.isSentryArmed)
    }

    // MARK: - PR-5: Sentry Disarm Reconciliation Survives Unrelated Command

    @MainActor
    func testManualSentryDisarmRecordsEpisodeEvenAfterUnrelatedCommand() async throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var initial = VehicleState.defaultMock
        initial.isLocked = true
        initial.hasConfirmedLockStatus = true
        initial.isSentryArmed = true
        initial.hasConfirmedLocation = true
        initial.isFreshTelemetry = true
        initial.location = VehicleLocation(locality: "Gothenburg", latitude: 57.7089, longitude: 11.9746)

        var disarmed = initial
        disarmed.isSentryArmed = false

        let transport = AsyncTestTransport(executionMode: .asyncReconciled)
        await transport.setState(disarmed, forVIN: "L6T79T2E5SN000001")

        let keychain = SimpleTestKeychain()
        try keychain.saveProfile(ZeekrConnectionProfile(mode: .liveEU, vin: "L6T79T2E5SN000001"))

        let store = VehicleStore(apiClient: transport, initialState: initial, userDefaults: defaults, keychain: keychain)
        store.reconciliationDelaysNanosecondsOverride = [15_000_000]
        store.setAutoSentryEnabled(true)

        store.setSentry(armed: false)
        store.flashMatrixLEDs() // advances global commandSequence immediately
        try await Task.sleep(for: .milliseconds(120))

        let episode = SentryLockEpisode.load(forVIN: "L6T79T2E5SN000001", from: defaults)
        XCTAssertNotNil(episode, "Manual disarm must still record its lock episode despite unrelated Flash LEDs")
    }

    // MARK: - PR-8: AutoSentryCoordinator Serializes Concurrent Invocations Per VIN

    func testAutoSentryCoordinatorSerializesConcurrentChecksPerVIN() async throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var settings = AutomationSettings()
        settings.autoSentryEnabled = true
        settings.notificationsEnabled = true
        settings.save(to: defaults)

        let keychain = SimpleTestKeychain()
        try keychain.saveProfile(
            ZeekrConnectionProfile(
                mode: .liveEU,
                email: "a@b.com",
                password: "pw",
                vin: "L6T79T2E5SN000001",
                hmacAccessKey: "ak",
                hmacSecretKey: "sk",
                prodSecret: "ps",
                vinKey: "0123456789ABCDEF",
                vinIV: "FEDCBA9876543210"
            )
        )
        try keychain.saveSession(
            ZeekrSession(accessToken: "tok", refreshToken: "ref", userId: "u", expiresAt: Date().addingTimeInterval(3600))
        )

        var parked = VehicleState.defaultMock
        parked.isLocked = true
        parked.hasConfirmedLockStatus = true
        parked.isSentryArmed = false
        parked.hasConfirmedLocation = true
        parked.isFreshTelemetry = true
        parked.location = VehicleLocation(locality: "Remote Lot", latitude: 59.40, longitude: 18.20)

        let transport = AsyncTestTransport(executionMode: .asyncReconciled)
        await transport.setState(parked, forVIN: "L6T79T2E5SN000001")
        await transport.setAutoArmOnSentryCommand(true)
        let spyNotifier = SpyAutomationNotifier()
        let coordinator = AutoSentryCoordinator(
            cooldownSeconds: 0,
            lockRetryDelayNanoseconds: 0,
            armPollDelaysNanoseconds: [5_000_000]
        )

        async let first = coordinator.runWalkAwayCheck(
            keychain: keychain,
            defaults: defaults,
            notifier: spyNotifier,
            clientFactory: { _, _ in transport }
        )
        async let second = coordinator.runWalkAwayCheck(
            keychain: keychain,
            defaults: defaults,
            notifier: spyNotifier,
            clientFactory: { _, _ in transport }
        )
        let outcomes = try await [first, second]
        let armCount = await transport.recordedCommands.filter {
            if case .setSentry(armed: true) = $0.command { return true }
            return false
        }.count
        XCTAssertEqual(armCount, 1, "Concurrent Shortcut runs for the same VIN must only arm once")
        XCTAssertEqual(outcomes.filter { $0 == .armedAndConfirmed }.count, 1)
        let notifCount = await spyNotifier.messages.count
        XCTAssertEqual(notifCount, 1)
        let firstNotifBody = await spyNotifier.messages.first?.lines.joined(separator: "\n") ?? ""
        XCTAssertFalse(firstNotifBody.contains("Remote Lot"), "Exact street address/locality must not appear in lock-screen notification")
    }

    // MARK: - Greg B.1: Per-Endpoint Health Tracking

    @MainActor
    func testEndpointHealthTracks079001FailuresAndClearsOnSuccess() {
        let store = VehicleStore(apiClient: MockZeekrAPIClient(simulatedLatencyNanoseconds: 0))
        let path = "eu-snc-tsp-api-gw.zeekrlife.com/ms-vehicle-trail/v1.0/journalLog/trip/listForPage"
        store.appendDiagnostic(
            APIDiagnosticEntry(
                method: "GET",
                path: "\(path)?page=1",
                statusCode: 401,
                durationMs: 120,
                isSuccess: false,
                summary: "HTTP 401 (079001) — Endpoint not authorized for this account",
                responsePreview: "{}"
            )
        )
        XCTAssertEqual(store.endpointHealth[path]?.consecutiveFailures, 1)
        XCTAssertEqual(store.endpointHealth[path]?.lastTSPCode, "079001")

        store.appendDiagnostic(
            APIDiagnosticEntry(
                method: "GET",
                path: "\(path)?page=1",
                statusCode: 200,
                durationMs: 90,
                isSuccess: true,
                summary: "HTTP 200 OK",
                responsePreview: "{}"
            )
        )
        XCTAssertEqual(store.endpointHealth[path]?.consecutiveFailures, 0)
        XCTAssertNil(store.endpointHealth[path]?.lastTSPCode)
    }

    // MARK: - Test Parsing Helpers

    func testStrictParseIntRejectsFractionalStrings() {
        XCTAssertEqual(ZeekrTSPWireCodec.parseInt("42"), 42)
        XCTAssertEqual(ZeekrTSPWireCodec.parseInt("42.0"), 42)
        XCTAssertNil(ZeekrTSPWireCodec.parseInt("2.7"))
        XCTAssertNil(ZeekrTSPWireCodec.parseInt(true))
    }

    // MARK: - Shared Pure Presentation Modules

    func testChargingAndClimatePresentationHelpers() {
        XCTAssertEqual(ChargingPresentation.estimatedRealRangeKm(for: 80, currentSoc: 50, currentRangeKm: 250), 400)
        XCTAssertNil(ChargingPresentation.estimatedRealRangeKm(for: 80, currentSoc: 0, currentRangeKm: 250))
        XCTAssertEqual(ChargingPresentation.chargeZoneLabel(for: 80), "Daily Optimal Zone")
        XCTAssertEqual(ChargingPresentation.chargeZoneLabel(for: 90), "Extended Zone")
        XCTAssertEqual(ChargingPresentation.chargeZoneLabel(for: 100), "Full Trip Zone")

        XCTAssertEqual(ClimatePresentation.snapHalfDegree(21.74), 21.5)
        XCTAssertEqual(ClimatePresentation.snapHalfDegree(35.0), 28.0)
        XCTAssertEqual(ClimatePresentation.cycleHeatLevel(0), 1)
        XCTAssertEqual(ClimatePresentation.cycleHeatLevel(3), 0)
        XCTAssertEqual(ClimatePresentation.intentLabel(targetTempC: 22.0, interiorTempC: 19.0, isActive: true), "Heating cabin")
        XCTAssertEqual(ClimatePresentation.intentLabel(targetTempC: 19.0, interiorTempC: 22.0, isActive: true), "Cooling cabin")
        XCTAssertEqual(ClimatePresentation.intentLabel(targetTempC: 21.2, interiorTempC: 21.0, isActive: true), "Maintaining target")
        XCTAssertEqual(ClimatePresentation.intentLabel(targetTempC: 22.0, interiorTempC: 19.0, isActive: false), "Climate standby")
        var state = VehicleState.defaultMock
        state.steeringWheelHeatLevel = 2
        state.driverSeatComfort = .heating(level: 1)
        state.passengerSeatComfort = .off
        state.rearLeftSeatHeatLevel = 0
        state.rearRightSeatHeatLevel = 3
        XCTAssertEqual(ClimatePresentation.activeComfortZoneCount(for: state), 3)
    }

    func testWeatherAtmosphereMappingAndRefreshThrottling() {
        #if canImport(WeatherKit)
        XCTAssertEqual(VehicleWeatherMapper.atmosphereKind(for: .snow, isDaylight: true), .snow)
        XCTAssertEqual(VehicleWeatherMapper.atmosphereKind(for: .rain, isDaylight: true), .rain)
        XCTAssertEqual(VehicleWeatherMapper.atmosphereKind(for: .thunderstorms, isDaylight: false), .storm)
        XCTAssertEqual(VehicleWeatherMapper.atmosphereKind(for: .foggy, isDaylight: true), .fog)
        XCTAssertEqual(VehicleWeatherMapper.atmosphereKind(for: .windy, isDaylight: true), .wind)
        XCTAssertEqual(VehicleWeatherMapper.atmosphereKind(for: .cloudy, isDaylight: true), .cloudy)
        XCTAssertEqual(VehicleWeatherMapper.atmosphereKind(for: .clear, isDaylight: true), .clearDay)
        XCTAssertEqual(VehicleWeatherMapper.atmosphereKind(for: .clear, isDaylight: false), .clearNight)
        #endif

        let now = Date()
        XCTAssertTrue(
            VehicleWeatherMapper.shouldRefresh(
                lastFetchedAt: nil,
                lastLatitude: nil,
                lastLongitude: nil,
                currentLatitude: 59.3293,
                currentLongitude: 18.0686,
                now: now
            )
        )
        XCTAssertFalse(
            VehicleWeatherMapper.shouldRefresh(
                lastFetchedAt: now.addingTimeInterval(-300),
                lastLatitude: 59.3293,
                lastLongitude: 18.0686,
                currentLatitude: 59.3294,
                currentLongitude: 18.0687,
                now: now
            )
        )
        XCTAssertTrue(
            VehicleWeatherMapper.shouldRefresh(
                lastFetchedAt: now.addingTimeInterval(-16 * 60),
                lastLatitude: 59.3293,
                lastLongitude: 18.0686,
                currentLatitude: 59.3293,
                currentLongitude: 18.0686,
                now: now
            )
        )
        XCTAssertTrue(
            VehicleWeatherMapper.shouldRefresh(
                lastFetchedAt: now.addingTimeInterval(-60),
                lastLatitude: 59.3293,
                lastLongitude: 18.0686,
                currentLatitude: 59.3500,
                currentLongitude: 18.0686,
                now: now
            )
        )
        XCTAssertFalse(
            VehicleWeatherMapper.shouldRefresh(
                lastFetchedAt: nil,
                lastLatitude: nil,
                lastLongitude: nil,
                currentLatitude: 0,
                currentLongitude: 0,
                now: now
            )
        )
    }

    @MainActor
    func testVehicleStoreWeatherRefreshAndFallback() async {
        let legalURL = URL(string: "https://weatherkit.apple.com/legal-attribution.html")!
        let snapshot = VehicleWeatherSnapshot(
            conditionKind: .rain,
            conditionDescription: "Light Rain",
            symbolName: "cloud.rain.fill",
            temperatureC: 4.0,
            isDaylight: true,
            fetchedAt: Date(),
            latitude: 59.3293,
            longitude: 18.0686
        )
        let provider = MockWeatherProvider(result: .success((snapshot, WeatherAttributionInfo(legalPageURL: legalURL))))
        let mockClient = MockZeekrAPIClient(simulatedLatencyNanoseconds: 0)
        let store = VehicleStore(
            apiClient: mockClient,
            initialState: .defaultMock,
            weatherProvider: provider
        )

        store.refreshWeatherIfNeeded()
        for _ in 0..<20 where store.liveWeather == nil {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(store.liveWeather?.conditionKind, .rain)
        XCTAssertEqual(store.activeAtmosphereKind, .rain)
        XCTAssertEqual(store.weatherAttribution?.legalPageURL, legalURL)
        let callsAfterFirst = await provider.fetchCount
        XCTAssertEqual(callsAfterFirst, 1)

        // Second non-forced refresh within TTL must be throttled
        store.refreshWeatherIfNeeded(force: false)
        try? await Task.sleep(for: .milliseconds(30))
        let callsAfterSecond = await provider.fetchCount
        XCTAssertEqual(callsAfterSecond, 1)

        // Failing provider falls back cleanly without throwing
        let failingProvider = MockWeatherProvider(result: .failure(URLError(.notConnectedToInternet)))
        let fallbackStore = VehicleStore(
            apiClient: mockClient,
            initialState: .defaultMock,
            weatherProvider: failingProvider
        )
        fallbackStore.refreshWeatherIfNeeded()
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertNil(fallbackStore.liveWeather)
        let expectedFallback = VehicleWeatherMapper.fallbackAtmosphereKind(
            for: VehicleStateMachine.atmosphereSeason(for: fallbackStore.state)
        )
        XCTAssertEqual(fallbackStore.activeAtmosphereKind, expectedFallback)
    }

    // MARK: - Greg Stubing A.6 Scheduling, Window, DST, Grace & OFF Plan Tests

    func testSameWeekdayDedupeAndSevenDaySeparation() throws {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = try XCTUnwrap(utc.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 6, minute: 0)))
        let earlier = FutureTripSchedule(
            departureDate: now.addingTimeInterval(2 * 3600),
            batteryPreconditioning: true,
            repeatWeekly: false
        )
        let laterSameDay = FutureTripSchedule(
            departureDate: now.addingTimeInterval(5 * 3600),
            batteryPreconditioning: true,
            repeatWeekly: false
        )
        let nextWeekSameDay = FutureTripSchedule(
            departureDate: now.addingTimeInterval(7 * 24 * 3600),
            batteryPreconditioning: true,
            repeatWeekly: false
        )

        let (plan, _) = TripOrchestrator.buildCarTravelPlan(
            from: [laterSameDay, nextWeekSameDay, earlier],
            masterEnabled: true,
            hadArmedPlan: false,
            currentTravelPlan: TravelSchedulePlan(),
            now: now,
            calendar: utc
        )
        let built = try XCTUnwrap(plan)
        XCTAssertEqual(built.scheduleList.count, 1)
        XCTAssertEqual(built.scheduleList.first?.startTime, "08:00")
        XCTAssertTrue(TripOrchestrator.isTripArmedOnCar(earlier, in: [earlier, laterSameDay, nextWeekSameDay], masterEnabled: true, now: now, calendar: utc))
        XCTAssertFalse(TripOrchestrator.isTripArmedOnCar(laterSameDay, in: [earlier, laterSameDay, nextWeekSameDay], masterEnabled: true, now: now, calendar: utc))
        XCTAssertFalse(TripOrchestrator.isTripArmedOnCar(nextWeekSameDay, in: [earlier, laterSameDay, nextWeekSameDay], masterEnabled: true, now: now, calendar: utc))
    }

    func testExact156HourWindowAnd15MinuteGraceBoundaries() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = utc.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 12, minute: 0))!

        let at156h = FutureTripSchedule(departureDate: now.addingTimeInterval(156 * 3600), repeatWeekly: false)
        let past156h = FutureTripSchedule(departureDate: now.addingTimeInterval(156 * 3600 + 1), repeatWeekly: false)
        let at7d = FutureTripSchedule(departureDate: now.addingTimeInterval(7 * 24 * 3600), repeatWeekly: false)
        XCTAssertTrue(at156h.isWithinCarWindow(relativeTo: now, calendar: utc))
        XCTAssertFalse(past156h.isWithinCarWindow(relativeTo: now, calendar: utc))
        XCTAssertFalse(at7d.isWithinCarWindow(relativeTo: now, calendar: utc))

        let insideGrace = FutureTripSchedule(departureDate: now.addingTimeInterval(-(14 * 60 + 59)), repeatWeekly: false)
        let outsideGrace = FutureTripSchedule(departureDate: now.addingTimeInterval(-(15 * 60 + 1)), repeatWeekly: false)
        XCTAssertFalse(insideGrace.isExpired(relativeTo: now))
        XCTAssertTrue(outsideGrace.isExpired(relativeTo: now))

        let weeklyInside = FutureTripSchedule(departureDate: now.addingTimeInterval(-(14 * 60 + 59)), repeatWeekly: true)
        let weeklyOutside = FutureTripSchedule(departureDate: now.addingTimeInterval(-(15 * 60 + 1)), repeatWeekly: true)
        XCTAssertEqual(weeklyInside.nextOccurrence(relativeTo: now, calendar: utc), weeklyInside.departureDate)
        XCTAssertGreaterThan(weeklyOutside.nextOccurrence(relativeTo: now, calendar: utc), now.addingTimeInterval(6 * 24 * 3600))
    }

    func testDSTSpringForwardAndFallBackScheduling() throws {
        var stockholm = Calendar(identifier: .gregorian)
        stockholm.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Stockholm"))

        // Spring forward: 2026-03-29 02:00 CET -> 03:00 CEST
        let winterAnchor = try XCTUnwrap(stockholm.date(from: DateComponents(year: 2026, month: 3, day: 22, hour: 2, minute: 30)))
        let afterWinterGrace = winterAnchor.addingTimeInterval(20 * 60)
        let springWeekly = FutureTripSchedule(departureDate: winterAnchor, batteryPreconditioning: true, repeatWeekly: true)
        let expectedSpring = try XCTUnwrap(stockholm.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 3, minute: 30)))
        XCTAssertEqual(springWeekly.nextOccurrence(relativeTo: afterWinterGrace, calendar: stockholm), expectedSpring)
        let inWindowNow = try XCTUnwrap(stockholm.date(from: DateComponents(year: 2026, month: 3, day: 27, hour: 10, minute: 0)))
        let (springPlan, _) = TripOrchestrator.buildCarTravelPlan(
            from: [springWeekly],
            masterEnabled: true,
            hadArmedPlan: false,
            currentTravelPlan: TravelSchedulePlan(),
            now: inWindowNow,
            calendar: stockholm
        )
        let builtSpring = try XCTUnwrap(springPlan)
        XCTAssertEqual(builtSpring.departureTime, "03:30")
        XCTAssertEqual(builtSpring.scheduleList.first?.startTime, "03:30")

        // Fall back: 2026-10-25 03:00 CEST -> 02:00 CET
        let summerAnchor = try XCTUnwrap(stockholm.date(from: DateComponents(year: 2026, month: 10, day: 18, hour: 2, minute: 30)))
        let fallBackFirst = try XCTUnwrap(stockholm.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 2, minute: 30)))
        let fallWeekly = FutureTripSchedule(departureDate: summerAnchor, batteryPreconditioning: true, repeatWeekly: true)
        // 5 minutes past first 02:30 CEST stays within grace window.
        let at0235CEST = fallBackFirst.addingTimeInterval(5 * 60)
        let occInGrace = fallWeekly.nextOccurrence(relativeTo: at0235CEST, calendar: stockholm)
        XCTAssertTrue(stockholm.isDate(occInGrace, inSameDayAs: fallBackFirst))
        // 20 minutes past first 02:30 CEST (02:50 CEST) rolls to next week instead of firing again at 02:30 CET.
        let at0250CEST = fallBackFirst.addingTimeInterval(20 * 60)
        let occAfterGrace = fallWeekly.nextOccurrence(relativeTo: at0250CEST, calendar: stockholm)
        XCTAssertGreaterThan(occAfterGrace, at0250CEST.addingTimeInterval(6 * 24 * 3600))
    }

    func testTripOrchestratorEmitsExplicitOFFPlanWhenArmedOrMasterDisabled() throws {
        let activeTrip = FutureTripSchedule(departureDate: Date().addingTimeInterval(3600), batteryPreconditioning: true, repeatWeekly: false)
        var current = TravelSchedulePlan()
        current.isEnabled = true

        let (emptyOff, emptySig) = TripOrchestrator.buildCarTravelPlan(
            from: [],
            masterEnabled: true,
            hadArmedPlan: true,
            currentTravelPlan: current
        )
        XCTAssertEqual(emptyOff?.isEnabled, false)
        XCTAssertEqual(emptySig, "OFF")

        let (masterOff, masterSig) = TripOrchestrator.buildCarTravelPlan(
            from: [activeTrip],
            masterEnabled: false,
            hadArmedPlan: false,
            currentTravelPlan: current
        )
        XCTAssertEqual(masterOff?.isEnabled, false)
        XCTAssertEqual(masterSig, "OFF")
    }

    // MARK: - Self-Review Concurrency, Keychain & Endpoint Health Regressions

    @MainActor
    func testEndpointHealthClearsStaleTSPCodeOnUnrelatedFailure() {
        let store = VehicleStore(apiClient: AsyncTestTransport(executionMode: .asyncReconciled), initialState: .defaultMock)
        let path = "eu/journalLog/trip/listForPage"
        store.appendDiagnostic(
            APIDiagnosticEntry(method: "POST", path: path, statusCode: 401, durationMs: 20, isSuccess: false, tspCode: "079001", summary: "Refused (079001)", responsePreview: "")
        )
        XCTAssertEqual(store.endpointHealth[path]?.lastTSPCode, "079001")

        store.appendDiagnostic(
            APIDiagnosticEntry(method: "POST", path: path, statusCode: 500, durationMs: 30, isSuccess: false, tspCode: nil, summary: "HTTP 500 error", responsePreview: "")
        )
        XCTAssertNil(store.endpointHealth[path]?.lastTSPCode)
    }

    @MainActor
    func testDidFailInitialProfileLoadClearsAfterScenePhaseRecoverySoSignOutClearsPassword() throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = RecoveringTestKeychain(
            initialError: .unhandledStatus(errSecInteractionNotAllowed),
            recoveredProfile: ZeekrConnectionProfile(mode: .liveEU, email: "a@b.test", password: "secret", vin: "L6T79T2E5SN123456")
        )
        let store = VehicleStore(userDefaults: defaults, keychain: keychain)
        XCTAssertNotNil(store.lastConnectionError)

        keychain.recover()
        store.handleScenePhaseActive()
        XCTAssertEqual(store.connectionProfile.password, "secret")

        store.signOut()
        XCTAssertEqual(keychain.loadProfile().password, "")
    }

    @MainActor
    func testAutoSentryCoordinatorRefreshesSessionOn401AndRetries() async throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var settings = AutomationSettings()
        settings.autoSentryEnabled = true
        settings.notificationsEnabled = false
        settings.save(to: defaults)

        let keychain = SimpleTestKeychain()
        try keychain.saveProfile(
            ZeekrConnectionProfile(
                mode: .liveEU,
                email: "driver@example.com",
                password: "secret",
                vin: "L6T79T2E5SN123456",
                hmacAccessKey: "ak",
                hmacSecretKey: "sk"
            )
        )
        try keychain.saveSession(
            ZeekrSession(accessToken: "expired", refreshToken: "ref-1", userId: "u", expiresAt: Date().addingTimeInterval(3600))
        )

        var parked = VehicleState.defaultMock
        parked.isLocked = true
        parked.hasConfirmedLockStatus = true
        parked.isSentryArmed = false
        parked.hasConfirmedLocation = true
        parked.isFreshTelemetry = true
        parked.location = VehicleLocation(locality: "Gothenburg", latitude: 57.7089, longitude: 11.9746)

        let client = SessionExpiryStubClient(initialState: parked)
        let coordinator = AutoSentryCoordinator(cooldownSeconds: 60, lockRetryDelayNanoseconds: 0, armPollDelaysNanoseconds: [0])
        let outcome = try await coordinator.runWalkAwayCheck(
            keychain: keychain,
            defaults: defaults,
            notifier: SpyAutomationNotifier(),
            clientFactory: { _, _ in client }
        )

        let refreshCount = await client.refreshCallCount
        XCTAssertEqual(refreshCount, 1)
        XCTAssertEqual(outcome, .armedAndConfirmed)
    }

    func testHeartbeatPlain401DoesNotBlockCommand() async throws {
        let testID = UUID().uuidString
        let urlSession = MockURLSessionFactory.make(testID: testID) { request in
            let path = request.url?.path ?? ""
            if path.contains("heartbeat") || path.contains("online") || path.contains("terminal") {
                return MockURLSessionFactory.jsonResponse(for: request, statusCode: 401, body: #"{"message":"unauthorized"}"#)
            }
            return MockURLSessionFactory.jsonResponse(for: request, statusCode: 200, body: #"{"code":"000000","data":{}}"#)
        }
        defer { MockURLSessionFactory.remove(testID: testID) }

        let client = ZeekrEUTSPClient(
            configuration: .productionEU,
            secrets: ZeekrSigningSecrets(
                appId: "app",
                hmacAccessKey: "ak",
                hmacSecretKey: "sk",
                prodSecret: "ps",
                vinKey: "0123456789ABCDEF",
                vinIV: "FEDCBA9876543210"
            ),
            session: ZeekrSession(accessToken: "tok", refreshToken: "ref", userId: "u", expiresAt: Date().addingTimeInterval(3600)),
            isLiveNetworkEnabled: true,
            urlSession: urlSession
        )
        _ = try await client.sendCommand(.setLocked(true), vin: "L6T79T2E5SN123456")
    }

    func test079025DoesNotFallbackOrRetryLoop() async throws {
        let testID = UUID().uuidString
        let counter = LockedCounter()
        let urlSession = MockURLSessionFactory.make(testID: testID) { request in
            counter.increment()
            return MockURLSessionFactory.jsonResponse(
                for: request,
                statusCode: 401,
                body: #"{"code":"079025","message":"invalid signature"}"#
            )
        }
        defer { MockURLSessionFactory.remove(testID: testID) }

        let client = ZeekrEUTSPClient(
            configuration: .productionEU,
            secrets: ZeekrSigningSecrets(
                appId: "app",
                hmacAccessKey: "ak",
                hmacSecretKey: "sk",
                prodSecret: "ps",
                vinKey: "0123456789ABCDEF",
                vinIV: "FEDCBA9876543210"
            ),
            session: ZeekrSession(accessToken: "tok", refreshToken: "ref", userId: "u", expiresAt: Date().addingTimeInterval(3600)),
            isLiveNetworkEnabled: true,
            urlSession: urlSession
        )
        do {
            _ = try await client.fetchVehicleStatus(vin: "L6T79T2E5SN123456", forceFresh: true)
            XCTFail("Expected 079025 error")
        } catch ZeekrAPIError.commandRejected(let code, _) {
            XCTAssertEqual(code, "079025")
        }
        XCTAssertEqual(counter.value, 1, "079025 must not trigger cached fallback request")
    }

    @MainActor
    func testManualSentryDisarmResetsInFlightAutoArmFlagAndAllowsFutureAutoArm() async throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var initial = VehicleState.defaultMock
        initial.isLocked = true
        initial.hasConfirmedLockStatus = true
        initial.isSentryArmed = false
        initial.hasConfirmedLocation = true
        initial.isFreshTelemetry = true
        initial.location = VehicleLocation(locality: "Gothenburg", latitude: 57.7089, longitude: 11.9746)

        let gate = AsyncRefreshGate()
        let transport = AsyncTestTransport(executionMode: .asyncReconciled)
        await transport.setState(initial, forVIN: "L6T79T2E5SN123456")
        await transport.setCommandGate(gate)

        let keychain = SimpleTestKeychain()
        try keychain.saveProfile(ZeekrConnectionProfile(mode: .liveEU, vin: "L6T79T2E5SN123456"))

        let store = VehicleStore(apiClient: transport, initialState: initial, userDefaults: defaults, keychain: keychain)
        store.reconciliationDelaysNanosecondsOverride = [10_000_000]
        store.setAutomationNotificationsEnabled(false)
        store.setAutoSentryEnabled(true)
        await gate.waitUntilStarted()

        // Supersede in-flight auto-arm with a manual disarm.
        store.setSentry(armed: false)
        await gate.release()
        try await Task.sleep(for: .milliseconds(120))

        let sentryOps = await transport.recordedCommands.compactMap { item -> Bool? in
            if case .setSentry(let armed) = item.command { return armed }
            return nil
        }
        XCTAssertEqual(sentryOps, [true, false])
        XCTAssertFalse(store.state.isSentryArmed)
    }

    @MainActor
    func testClimateReconciliationDoesNotClobberOffStateWithPendingNotificationTemp() async throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var initial = VehicleState.defaultMock
        initial.isClimateActive = false
        initial.driverTempC = 22.0
        initial.exteriorTempC = 15.0
        initial.hasConfirmedExteriorTemp = true
        initial.isFreshTelemetry = true

        // Car reports climate OFF on reconciliation poll.
        let transport = AsyncTestTransport(executionMode: .asyncReconciled)
        await transport.setState(initial, forVIN: "L6T79T2E5SN123456")

        let keychain = SimpleTestKeychain()
        try keychain.saveProfile(ZeekrConnectionProfile(mode: .liveEU, vin: "L6T79T2E5SN123456"))

        let store = VehicleStore(apiClient: transport, initialState: initial, userDefaults: defaults, keychain: keychain)
        store.reconciliationDelaysNanosecondsOverride = [10_000_000]
        store.setAutomationNotificationsEnabled(false)

        store.toggleClimate()
        try await Task.sleep(for: .milliseconds(150))

        XCTAssertFalse(store.state.isClimateActive, "Reconciled OFF climate state must not be overwritten by pending notification temp")
    }

    @MainActor
    func testSaveConnectionProfileChangingCredentialsInvalidatesInFlightSignIn() async throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = SimpleTestKeychain()
        let initialProfile = ZeekrConnectionProfile(
            mode: .liveEU,
            email: "old@example.com",
            password: "old-password",
            vin: "L6T79T2E5SN123456",
            hmacAccessKey: "ak",
            hmacSecretKey: "sk"
        )
        try keychain.saveProfile(initialProfile)

        let transport = AsyncTestTransport(executionMode: .asyncReconciled)
        let store = VehicleStore(apiClient: transport, initialState: .emptyLiveBaseline, userDefaults: defaults, keychain: keychain)
        store.signInAndDiscoverVehicles()
        XCTAssertTrue(store.isAuthenticating)

        var updated = initialProfile
        updated.email = "new@example.com"
        updated.password = "new-password"
        store.saveConnectionProfile(updated)

        XCTAssertFalse(store.isAuthenticating, "Changing credentials with same VIN/mode must cancel and reset in-flight sign-in")
    }

    @MainActor
    func testAsyncSetTravelPlanConfirmsOnlyAfterTelemetryReadbackMatches() async throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let vin = "L6T79T2E5SN123456"
        let keychain = SimpleTestKeychain()
        try keychain.saveProfile(ZeekrConnectionProfile(mode: .liveEU, vin: vin))

        var unconfirmed = VehicleState.emptyLiveBaseline
        unconfirmed.travelPlan = TravelSchedulePlan(isEnabled: false)

        let transport = AsyncTestTransport(executionMode: .asyncReconciled)
        await transport.setState(unconfirmed, forVIN: vin)

        let store = VehicleStore(apiClient: transport, initialState: unconfirmed, userDefaults: defaults, keychain: keychain)
        store.reconciliationDelaysNanosecondsOverride = [10_000_000]

        store.addFutureTrip(
            departureDate: Date().addingTimeInterval(3600),
            batteryPreconditioning: true,
            acPreconditioning: false,
            steeringWheelHeating: false,
            repeatWeekly: false
        )
        try await Task.sleep(for: .milliseconds(80))

        XCTAssertNil(store.lastConfirmedCarTripSyncAt, "Gateway ACK alone must not mark travel plan confirmed on car")

        // Unconfirmed readback carrying the same travelPlan must not mark confirmed.
        var unconfirmedMatching = unconfirmed
        unconfirmedMatching.travelPlan = store.state.travelPlan
        unconfirmedMatching.hasConfirmedTravelPlan = false
        await transport.setState(unconfirmedMatching, forVIN: vin)
        await store.refreshStatusAsync(forceFresh: true)
        XCTAssertNil(store.lastConfirmedCarTripSyncAt, "Preserved/unconfirmed travel plan must not mark confirmed")

        // Now return confirmed matching travel plan from telemetry readback.
        var confirmed = unconfirmed
        confirmed.travelPlan = store.state.travelPlan
        confirmed.hasConfirmedTravelPlan = true
        await transport.setState(confirmed, forVIN: vin)
        await store.refreshStatusAsync(forceFresh: true)

        XCTAssertNotNil(store.lastConfirmedCarTripSyncAt, "Matching telemetry readback must record confirmation timestamp")
    }

    func testCarPlanMatchesDesiredAcceptsMultiSlotScheduleWithDifferentTopLevelDepartureTime() {
        let desired = TravelSchedulePlan(
            isEnabled: true,
            dayLabel: "Mon",
            departureTime: "07:00",
            batteryPreconditioning: true,
            acPreconditioning: true,
            steeringWheelHeating: false,
            scheduleList: [
                TravelScheduleSlot(day: "1", startTime: "07:00", timerActivation: "1"),
                TravelScheduleSlot(day: "3", startTime: "09:30", timerActivation: "1")
            ]
        )
        let carPlan = TravelSchedulePlan(
            isEnabled: true,
            dayLabel: "Wed",
            departureTime: "09:30",
            batteryPreconditioning: true,
            acPreconditioning: true,
            steeringWheelHeating: false,
            scheduleList: [
                TravelScheduleSlot(day: "03", startTime: "09:30:00", timerActivation: "1"),
                TravelScheduleSlot(day: "01", startTime: "07:00:00", timerActivation: "1")
            ]
        )
        XCTAssertTrue(TripOrchestrator.carPlanMatchesDesired(carPlan: carPlan, desiredPlan: desired))
    }

    func testFirstNormalizedPercentHandlesOverflowWithoutTrapping() throws {
        let payload = try XCTUnwrap(#"{"data":{"soc":1e30,"currentSoc":78.4}}"#.data(using: .utf8))
        let state = ZeekrTSPWireCodec.parseEUTSPPayloads(
            latestSocData: payload,
            baseState: .emptyLiveBaseline
        )
        XCTAssertEqual(state.stateOfChargePercent, 78)
    }

    @MainActor
    func testClearDiagnosticsContinuesRecordingNewEntriesFromLiveClient() async throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let testID = UUID().uuidString
        let urlSession = MockURLSessionFactory.make(testID: testID) { request in
            MockURLSessionFactory.jsonResponse(for: request, statusCode: 200, body: #"{"code":"000000","data":{}}"#)
        }
        defer { MockURLSessionFactory.remove(testID: testID) }

        let keychain = SimpleTestKeychain()
        try keychain.saveProfile(
            ZeekrConnectionProfile(
                mode: .liveEU,
                vin: "L6T79T2E5SN123456",
                hmacAccessKey: "ak",
                hmacSecretKey: "sk",
                prodSecret: "ps",
                vinKey: "0123456789ABCDEF",
                vinIV: "FEDCBA9876543210"
            )
        )
        try keychain.saveSession(
            ZeekrSession(accessToken: "tok", refreshToken: "ref", userId: "u", expiresAt: Date().addingTimeInterval(3600))
        )

        let store = VehicleStore(userDefaults: defaults, keychain: keychain)
        store.configureLiveURLSessionForTesting(urlSession)

        await store.refreshStatusAsync(forceFresh: false)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertFalse(store.diagnostics.isEmpty)

        store.clearDiagnostics()
        XCTAssertTrue(store.diagnostics.isEmpty)

        await store.refreshStatusAsync(forceFresh: false)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertFalse(store.diagnostics.isEmpty, "clearDiagnostics must not permanently silence future diagnostics")
    }

    func testHTTP401With079025ThrowsCommandRejectedNotSessionExpired() async throws {
        let testID = UUID().uuidString
        let urlSession = MockURLSessionFactory.make(testID: testID) { request in
            MockURLSessionFactory.jsonResponse(
                for: request,
                statusCode: 401,
                body: #"{"code":"079025","message":"sign verify failed"}"#
            )
        }
        defer { MockURLSessionFactory.remove(testID: testID) }

        let client = ZeekrEUTSPClient(
            configuration: .productionEU,
            secrets: ZeekrSigningSecrets(
                appId: "app",
                hmacAccessKey: "ak",
                hmacSecretKey: "sk",
                prodSecret: "ps",
                vinKey: "0123456789ABCDEF",
                vinIV: "FEDCBA9876543210"
            ),
            session: ZeekrSession(accessToken: "tok", refreshToken: "ref", userId: "u", expiresAt: Date().addingTimeInterval(3600)),
            isLiveNetworkEnabled: true,
            urlSession: urlSession
        )
        do {
            _ = try await client.fetchVehicleStatus(vin: "L6T79T2E5SN123456", forceFresh: false)
            XCTFail("Expected commandRejected(079025) instead of sessionExpired")
        } catch let error as ZeekrAPIError {
            if case .commandRejected(let code, _) = error {
                XCTAssertEqual(code, "079025")
            } else {
                XCTFail("Expected commandRejected(079025), got \(error)")
            }
        }
    }

    func testAutoSentryCoordinatorAbortsWhenAccountContextGenerationChangesDuringRefresh() async throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var settings = AutomationSettings()
        settings.autoSentryEnabled = true
        settings.notificationsEnabled = false
        settings.save(to: defaults)

        let keychain = SimpleTestKeychain()
        try keychain.saveProfile(
            ZeekrConnectionProfile(
                mode: .liveEU,
                email: "driver@example.com",
                password: "secret",
                vin: "L6T79T2E5SN123456",
                hmacAccessKey: "ak",
                hmacSecretKey: "sk"
            )
        )
        let expiredSession = ZeekrSession(accessToken: "expired", refreshToken: "ref-1", userId: "u", expiresAt: Date().addingTimeInterval(-60))
        try keychain.saveSession(expiredSession)

        let client = GenerationBumpingRefreshClient(defaults: defaults)
        let coordinator = AutoSentryCoordinator(cooldownSeconds: 60, lockRetryDelayNanoseconds: 0, armPollDelaysNanoseconds: [0])
        let outcome = try await coordinator.runWalkAwayCheck(
            keychain: keychain,
            defaults: defaults,
            notifier: SpyAutomationNotifier(),
            clientFactory: { _, _ in client }
        )

        XCTAssertEqual(outcome, .signedOut)
        XCTAssertEqual(keychain.loadSession(), expiredSession, "Sign-out during refresh must prevent overwriting session")
    }

    func testAutoSentryCoordinatorAbortsWhenSelectedVINChangesWhileQueued() async throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var settings = AutomationSettings()
        settings.autoSentryEnabled = true
        settings.notificationsEnabled = false
        settings.save(to: defaults)

        let vinA = "L6T79T2E5SN111111"
        let vinB = "L6T79T2E5SN222222"
        let keychain = SimpleTestKeychain()
        try keychain.saveProfile(
            ZeekrConnectionProfile(
                mode: .liveEU,
                email: "driver@example.com",
                password: "secret",
                vin: vinA,
                hmacAccessKey: "ak",
                hmacSecretKey: "sk"
            )
        )
        try keychain.saveSession(
            ZeekrSession(accessToken: "tok", refreshToken: "ref", userId: "u", expiresAt: Date().addingTimeInterval(3600))
        )

        var parked = VehicleState.defaultMock
        parked.isLocked = true
        parked.hasConfirmedLockStatus = true
        parked.isSentryArmed = false
        parked.hasConfirmedLocation = true
        parked.isFreshTelemetry = true
        parked.location = VehicleLocation(locality: "Gothenburg", latitude: 57.7089, longitude: 11.9746)

        let gate = AsyncRefreshGate()
        let transport = AsyncTestTransport(executionMode: .synchronousState, refreshGate: gate)
        await transport.setState(parked, forVIN: vinA)
        await transport.setState(parked, forVIN: vinB)

        let coordinator = AutoSentryCoordinator(cooldownSeconds: 60, lockRetryDelayNanoseconds: 0, armPollDelaysNanoseconds: [0])
        let firstTask = Task {
            try await coordinator.runWalkAwayCheck(
                keychain: keychain,
                defaults: defaults,
                notifier: SpyAutomationNotifier(),
                clientFactory: { _, _ in transport }
            )
        }
        await gate.waitUntilStarted()

        // Launch secondTask while keychain still points at vinA so it queues on vinA in Phase 2.
        let secondTask = Task {
            try await coordinator.runWalkAwayCheck(
                keychain: keychain,
                defaults: defaults,
                notifier: SpyAutomationNotifier(),
                clientFactory: { _, _ in transport }
            )
        }
        try await Task.sleep(for: .milliseconds(40))

        var switched = keychain.loadProfile()
        switched.vin = vinB
        try keychain.saveProfile(switched)

        await gate.release()
        _ = try await firstTask.value
        let secondOutcome = try await secondTask.value
        XCTAssertEqual(secondOutcome, .vehicleChanged)
        let commandsForB = await transport.recordedCommands.filter { $0.vin == vinB }
        XCTAssertTrue(commandsForB.isEmpty, "Task queued for vinA must not command vinB after VIN switch")
    }

    // MARK: - Duplicate Scheduled Trip Armed Notification Regressions

    @MainActor
    func testScheduledTripDoesNotRePushOnRefreshForegroundOrBackgroundSyncWhenAlreadySynced() async throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let vin = "L6T79T2E5SN123456"
        let transport = AsyncTestTransport(executionMode: .asyncReconciled)
        // Simulate missing/stale/divergent getLatestTravelPlan readback from EU TSP.
        await transport.setState(.emptyLiveBaseline, forVIN: vin)

        let keychain = SimpleTestKeychain()
        try keychain.saveProfile(ZeekrConnectionProfile(mode: .liveEU, vin: vin))
        try keychain.saveSession(
            ZeekrSession(accessToken: "tok", refreshToken: "ref", userId: "u", expiresAt: Date().addingTimeInterval(3600))
        )

        let store = VehicleStore(apiClient: transport, initialState: .emptyLiveBaseline, userDefaults: defaults, keychain: keychain)
        store.reconciliationDelaysNanosecondsOverride = [10_000_000]

        let tomorrow = Calendar.current.date(byAdding: .hour, value: 24, to: Date()) ?? Date().addingTimeInterval(86400)
        store.addFutureTrip(
            departureDate: tomorrow,
            batteryPreconditioning: true,
            acPreconditioning: true,
            steeringWheelHeating: false,
            repeatWeekly: false
        )
        try await Task.sleep(for: .milliseconds(150))

        XCTAssertNotNil(defaults.string(forKey: "zeekr7x.lastSyncedCarTripSignature"))
        let initialCount = await transport.recordedCommands.filter {
            if case .setTravelPlan = $0.command { return true }
            return false
        }.count
        XCTAssertEqual(initialCount, 1)

        // Simulate telemetry refresh, foreground resume, prune sync, and background app refresh.
        store.refreshStatus(silent: true, forceFresh: false)
        try await Task.sleep(for: .milliseconds(80))
        store.refreshStatusIfStale(minInterval: 0)
        try await Task.sleep(for: .milliseconds(80))
        let didPush = store.pruneAndSyncFutureTrips(forcePush: false)
        XCTAssertFalse(didPush)
        await store.runBackgroundTripSync()
        try await Task.sleep(for: .milliseconds(80))

        let totalCount = await transport.recordedCommands.filter {
            if case .setTravelPlan = $0.command { return true }
            return false
        }.count
        XCTAssertEqual(totalCount, 1, "Already-armed scheduled trip must not re-push on refresh, foreground, or background sync")
    }

    @MainActor
    func testAddFutureTripSameWeekdayLaterTimeDoesNotRePushArmedPlan() async throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let vin = "L6T79T2E5SN123456"
        let transport = AsyncTestTransport(executionMode: .asyncReconciled)
        await transport.setState(.emptyLiveBaseline, forVIN: vin)

        let keychain = SimpleTestKeychain()
        try keychain.saveProfile(ZeekrConnectionProfile(mode: .liveEU, vin: vin))

        let store = VehicleStore(apiClient: transport, initialState: .emptyLiveBaseline, userDefaults: defaults, keychain: keychain)
        store.reconciliationDelaysNanosecondsOverride = [10_000_000]

        let calendar = Calendar.current
        let tomorrowBase = calendar.date(byAdding: .day, value: 1, to: Date()) ?? Date().addingTimeInterval(86400)
        let morning = try XCTUnwrap(calendar.date(bySettingHour: 8, minute: 0, second: 0, of: tomorrowBase))
        let laterMorning = try XCTUnwrap(calendar.date(bySettingHour: 10, minute: 0, second: 0, of: tomorrowBase))

        store.addFutureTrip(
            departureDate: morning,
            batteryPreconditioning: true,
            acPreconditioning: true,
            steeringWheelHeating: false,
            repeatWeekly: false
        )
        try await Task.sleep(for: .milliseconds(120))

        store.addFutureTrip(
            departureDate: laterMorning,
            batteryPreconditioning: true,
            acPreconditioning: true,
            steeringWheelHeating: false,
            repeatWeekly: false
        )
        try await Task.sleep(for: .milliseconds(120))

        XCTAssertEqual(store.futureTrips.count, 2)
        let pushCount = await transport.recordedCommands.filter {
            if case .setTravelPlan = $0.command { return true }
            return false
        }.count
        XCTAssertEqual(pushCount, 1, "Adding a later trip on the same weekday must not re-push the unchanged armed plan")
    }

    func testCarPlanMatchesDesiredAndApplyTravelPlanNormalizeTSPReadback() {
        var state = VehicleState.emptyLiveBaseline
        let dict: [String: Any] = [
            "btActive": true,
            "ac": true,
            "scheduleList": [
                ["day": "01", "startTime": "7:05:00", "timerActivation": "1"]
            ]
        ]
        ZeekrTSPWireCodec.applyTravelPlan(from: dict, to: &state)
        XCTAssertTrue(state.travelPlan.isEnabled, "Active scheduleList slot should infer isEnabled when command is omitted")
        XCTAssertEqual(state.travelPlan.departureTime, "07:05")
        XCTAssertEqual(state.travelPlan.scheduleList.first?.day, "1")
        XCTAssertEqual(state.travelPlan.scheduleList.first?.startTime, "07:05")

        let desired = TravelSchedulePlan(
            isEnabled: true,
            dayLabel: "Mon",
            departureTime: "07:30",
            scheduledTimeMs: "1781508600000",
            batteryPreconditioning: true,
            acPreconditioning: true,
            steeringWheelHeating: false,
            scheduleList: [TravelScheduleSlot(day: "1", startTime: "07:30", timerActivation: "1")]
        )
        let carWithSeconds = TravelSchedulePlan(
            isEnabled: true,
            dayLabel: "Mon",
            departureTime: "07:30:00",
            batteryPreconditioning: true,
            acPreconditioning: true,
            steeringWheelHeating: false,
            scheduleList: [TravelScheduleSlot(day: "01", startTime: "7:30:00", timerActivation: "1")]
        )
        XCTAssertTrue(TripOrchestrator.carPlanMatchesDesired(carPlan: carWithSeconds, desiredPlan: desired))

        let oneShotWithoutSlots = TravelSchedulePlan(
            isEnabled: true,
            dayLabel: "Mon",
            departureTime: "07:30:00",
            scheduledTimeMs: "1781508600000",
            batteryPreconditioning: true,
            acPreconditioning: true,
            steeringWheelHeating: false,
            scheduleList: []
        )
        XCTAssertTrue(TripOrchestrator.carPlanMatchesDesired(carPlan: oneShotWithoutSlots, desiredPlan: desired))

        var disabledCar = carWithSeconds
        disabledCar.isEnabled = false
        XCTAssertFalse(TripOrchestrator.carPlanMatchesDesired(carPlan: disabledCar, desiredPlan: desired))

        var shiftedCar = carWithSeconds
        shiftedCar.scheduleList = [TravelScheduleSlot(day: "01", startTime: "08:00:00", timerActivation: "1")]
        XCTAssertFalse(TripOrchestrator.carPlanMatchesDesired(carPlan: shiftedCar, desiredPlan: desired))
    }

    // MARK: - Live Native System Appearance Sync

    @MainActor
    func testSystemThemeTracksLiveSystemColorSchemeChanges() {
        let suiteName = "Zeekr7X.ThemeListenerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = VehicleStore(
            apiClient: AsyncTestTransport(),
            userDefaults: defaults,
            keychain: SimpleTestKeychain()
        )
        XCTAssertFalse(store.hasManualThemeOverride)
        XCTAssertNil(store.preferredColorSchemeOverride)

        store.syncSystemColorScheme(.light)
        XCTAssertEqual(store.systemColorScheme, .light)
        XCTAssertEqual(store.themeMode, .frost)

        store.syncSystemColorScheme(.dark)
        XCTAssertEqual(store.systemColorScheme, .dark)
        XCTAssertEqual(store.themeMode, .night)
    }

    @MainActor
    func testManualThemeOverrideTracksBackgroundSystemSchemeAndRestoresOnClear() {
        let suiteName = "Zeekr7X.ThemeOverrideTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = VehicleStore(
            apiClient: AsyncTestTransport(),
            userDefaults: defaults,
            keychain: SimpleTestKeychain()
        )
        store.syncSystemColorScheme(.light)
        XCTAssertEqual(store.themeMode, .frost)

        store.setTheme(.night)
        XCTAssertTrue(store.hasManualThemeOverride)
        XCTAssertEqual(store.preferredColorSchemeOverride, .dark)
        XCTAssertEqual(store.themeMode, .night)
        XCTAssertEqual(defaults.string(forKey: "zeekr7x.selectedThemeMode"), NordicThemeMode.night.rawValue)

        // While manually overridden, background OS scheme changes must keep updating systemColorScheme
        // without clobbering the user's manual theme choice.
        store.syncSystemColorScheme(.light)
        XCTAssertEqual(store.systemColorScheme, .light)
        XCTAssertEqual(store.themeMode, .night)

        // Clearing back to System with no argument restores the tracked OS appearance (.light -> .frost).
        store.clearThemeOverride()
        XCTAssertFalse(store.hasManualThemeOverride)
        XCTAssertNil(store.preferredColorSchemeOverride)
        XCTAssertEqual(store.themeMode, .frost)
        XCTAssertNil(defaults.string(forKey: "zeekr7x.selectedThemeMode"))

        // Subsequent live OS changes immediately update themeMode again.
        store.syncSystemColorScheme(.dark)
        XCTAssertEqual(store.themeMode, .night)
    }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var _value = 0
    var value: Int { lock.withLock { _value } }
    func increment() { lock.withLock { _value += 1 } }
}

private final class RecoveringTestKeychain: ZeekrKeychainStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var hasRecovered = false
    private let initialError: ZeekrKeychainError
    private var profile: ZeekrConnectionProfile
    private var session: ZeekrSession?

    init(initialError: ZeekrKeychainError, recoveredProfile: ZeekrConnectionProfile) {
        self.initialError = initialError
        self.profile = recoveredProfile
    }

    func recover() { lock.withLock { hasRecovered = true } }
    func loadProfile() -> ZeekrConnectionProfile { lock.withLock { profile } }
    func loadProfileResult() -> Result<ZeekrConnectionProfile?, ZeekrKeychainError> {
        lock.withLock { hasRecovered ? .success(profile) : .failure(initialError) }
    }
    func saveProfile(_ profile: ZeekrConnectionProfile) throws {
        lock.withLock { self.profile = profile }
    }
    func loadSession() -> ZeekrSession? { lock.withLock { session } }
    func saveSession(_ session: ZeekrSession) throws { lock.withLock { self.session = session } }
    func clearSession() { lock.withLock { session = nil } }
    func loadOrCreateDeviceId() -> String { "test-device-id" }
}

private actor GenerationBumpingRefreshClient: ZeekrAPIClientProtocol {
    nonisolated let executionMode: TransportExecutionMode = .asyncReconciled
    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func authenticate(credentials: ZeekrCredentials) async throws -> ZeekrSession {
        ZeekrSession(accessToken: "fresh-auth", refreshToken: "ref-2", userId: "u", expiresAt: Date().addingTimeInterval(3600))
    }

    func refreshSession(_ session: ZeekrSession) async throws -> ZeekrSession {
        AutoSentryCoordinator.bumpAccountContextGeneration(in: defaults)
        return ZeekrSession(accessToken: "refreshed-after-signout", refreshToken: "ref-2", userId: "u", expiresAt: Date().addingTimeInterval(3600))
    }

    func fetchVehicleList() async throws -> [DiscoveredVehicle] { [] }
    func fetchVehicleStatus(vin: String) async throws -> VehicleState { .defaultMock }
    func sendCommand(_ command: VehicleCommand, vin: String) async throws -> (state: VehicleState, receipt: CommandReceipt) {
        (.defaultMock, CommandReceipt(message: "OK"))
    }
}

private actor SessionExpiryStubClient: ZeekrAPIClientProtocol {
    nonisolated let executionMode: TransportExecutionMode = .asyncReconciled
    private var state: VehicleState
    private var didExpireOnce = false
    private(set) var refreshCallCount = 0

    init(initialState: VehicleState) {
        self.state = initialState
    }

    func authenticate(credentials: ZeekrCredentials) async throws -> ZeekrSession {
        ZeekrSession(accessToken: "fresh-auth", refreshToken: "ref-2", userId: "u", expiresAt: Date().addingTimeInterval(3600))
    }

    func refreshSession(_ session: ZeekrSession) async throws -> ZeekrSession {
        refreshCallCount += 1
        return ZeekrSession(accessToken: "refreshed", refreshToken: "ref-2", userId: "u", expiresAt: Date().addingTimeInterval(3600))
    }

    func fetchVehicleList() async throws -> [DiscoveredVehicle] { [] }

    func fetchVehicleStatus(vin: String) async throws -> VehicleState {
        if !didExpireOnce {
            didExpireOnce = true
            throw ZeekrAPIError.sessionExpired
        }
        return state
    }

    func sendCommand(_ command: VehicleCommand, vin: String) async throws -> (state: VehicleState, receipt: CommandReceipt) {
        if case .setSentry(let armed) = command {
            state.isSentryArmed = armed
        }
        return (state, CommandReceipt(message: "OK"))
    }
}

private final class MockURLSessionFactory: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) async throws -> (HTTPURLResponse, Data)
    private static let lock = NSLock()
    private static var handlers: [String: Handler] = [:]
    private static let headerName = "X-Zeekr-PRFix-Test-ID"
    private var activeTask: Task<Void, Never>?

    static func make(testID: String, handler: @escaping Handler) -> URLSession {
        lock.withLock { handlers[testID] = handler }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLSessionFactory.self]
        config.httpAdditionalHeaders = [headerName: testID]
        return URLSession(configuration: config)
    }

    static func remove(testID: String) {
        lock.withLock { _ = handlers.removeValue(forKey: testID) }
    }

    static func jsonResponse(for request: URLRequest, statusCode: Int, body: String) -> (HTTPURLResponse, Data) {
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://example.com")!,
            statusCode: statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        return (response, Data(body.utf8))
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let testID = request.value(forHTTPHeaderField: Self.headerName) ?? ""
        let handler = Self.lock.withLock { Self.handlers[testID] }
        guard let handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        let req = request
        activeTask = Task {
            do {
                let (response, data) = try await handler(req)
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

// MARK: - Deterministic Async Test Support

private actor AsyncRefreshGate {
    private var started = false
    private var released = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []

    func markStartedAndWait() async {
        started = true
        for w in startWaiters { w.resume() }
        startWaiters.removeAll()
        if released { return }
        await withCheckedContinuation { releaseWaiters.append($0) }
    }

    func waitUntilStarted() async {
        if started { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }

    func release() {
        released = true
        for w in releaseWaiters { w.resume() }
        releaseWaiters.removeAll()
    }
}

private actor AsyncTestTransport: ZeekrAPIClientProtocol {
    nonisolated let executionMode: TransportExecutionMode
    private var statesByVIN: [String: VehicleState] = [:]
    private(set) var recordedCommands: [(command: VehicleCommand, vin: String)] = []
    private let refreshGate: AsyncRefreshGate?
    private var commandGate: AsyncRefreshGate?
    private var autoArmOnSentry = false

    init(executionMode: TransportExecutionMode = .synchronousState, refreshGate: AsyncRefreshGate? = nil) {
        self.executionMode = executionMode
        self.refreshGate = refreshGate
    }

    func setState(_ state: VehicleState, forVIN vin: String) {
        statesByVIN[vin] = state
    }

    func setCommandGate(_ gate: AsyncRefreshGate?) {
        self.commandGate = gate
    }

    func setAutoArmOnSentryCommand(_ enabled: Bool) {
        self.autoArmOnSentry = enabled
    }

    func authenticate(credentials: ZeekrCredentials) async throws -> ZeekrSession {
        ZeekrSession(accessToken: "tok", refreshToken: "ref", userId: "u", expiresAt: Date().addingTimeInterval(3600))
    }

    func refreshSession(_ session: ZeekrSession) async throws -> ZeekrSession {
        ZeekrSession(accessToken: "tok2", refreshToken: "ref2", userId: session.userId, expiresAt: Date().addingTimeInterval(3600))
    }

    func fetchVehicleList() async throws -> [DiscoveredVehicle] { [] }

    func fetchVehicleStatus(vin: String) async throws -> VehicleState {
        if let refreshGate {
            await refreshGate.markStartedAndWait()
        }
        return statesByVIN[vin] ?? .defaultMock
    }

    func sendCommand(_ command: VehicleCommand, vin: String) async throws -> (state: VehicleState, receipt: CommandReceipt) {
        recordedCommands.append((command, vin))
        if let commandGate {
            let gate = commandGate
            self.commandGate = nil
            await gate.markStartedAndWait()
        }
        var current = statesByVIN[vin] ?? .defaultMock
        if case .setSentry(let armed) = command, (executionMode == .synchronousState || autoArmOnSentry) {
            current.isSentryArmed = armed
            statesByVIN[vin] = current
        }
        return (current, CommandReceipt(message: "OK"))
    }
}

private actor SpyAutomationNotifier: AutomationNotifying {
    struct Entry: Sendable {
        let title: String
        let lines: [String]
    }
    private(set) var messages: [Entry] = []

    func postAsync(title: String, lines: [String], identifier: String) async {
        messages.append(Entry(title: title, lines: lines))
    }
}

private final class SimpleTestKeychain: ZeekrKeychainStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var profile: ZeekrConnectionProfile = ZeekrConnectionProfile()
    private var session: ZeekrSession?

    func loadProfile() -> ZeekrConnectionProfile { lock.withLock { profile } }
    func loadProfileResult() -> Result<ZeekrConnectionProfile?, ZeekrKeychainError> { .success(lock.withLock { profile }) }
    func saveProfile(_ profile: ZeekrConnectionProfile) throws { lock.withLock { self.profile = profile } }
    func loadSession() -> ZeekrSession? { lock.withLock { session } }
    func loadSessionResult() -> Result<ZeekrSession?, ZeekrKeychainError> { .success(lock.withLock { session }) }
    func saveSession(_ session: ZeekrSession) throws { lock.withLock { self.session = session } }
    func clearSession() { lock.withLock { session = nil } }
    func loadOrCreateDeviceId() -> String { "test-device-id" }
}

private actor MockWeatherProvider: VehicleWeatherProviding {
    private let result: Result<(snapshot: VehicleWeatherSnapshot, attribution: WeatherAttributionInfo), Error>
    private(set) var fetchCount = 0

    init(result: Result<(snapshot: VehicleWeatherSnapshot, attribution: WeatherAttributionInfo), Error>) {
        self.result = result
    }

    func fetchCurrentWeather(
        latitude: Double,
        longitude: Double
    ) async throws -> (snapshot: VehicleWeatherSnapshot, attribution: WeatherAttributionInfo) {
        fetchCount += 1
        return try result.get()
    }
}
