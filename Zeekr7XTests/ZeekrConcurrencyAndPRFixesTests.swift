import XCTest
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
        XCTAssertEqual(ChargingPresentation.estimatedRealRangeKm(for: 80, wltpRangeKm: 543), 434)
        XCTAssertEqual(ChargingPresentation.chargeZoneLabel(for: 80), "Daily")
        XCTAssertEqual(ChargingPresentation.chargeZoneLabel(for: 90), "Commute")
        XCTAssertEqual(ChargingPresentation.chargeZoneLabel(for: 100), "Road Trip")

        XCTAssertEqual(ClimatePresentation.snapHalfDegree(21.74), 21.5)
        XCTAssertEqual(ClimatePresentation.snapHalfDegree(35.0), 28.0)
        XCTAssertEqual(ClimatePresentation.intentLabel(targetTempC: 22.0, interiorTempC: 19.0, isActive: true), "Heating")
        XCTAssertEqual(ClimatePresentation.intentLabel(targetTempC: 19.0, interiorTempC: 22.0, isActive: true), "Cooling")
        XCTAssertEqual(ClimatePresentation.intentLabel(targetTempC: 21.2, interiorTempC: 21.0, isActive: true), "Holding")
        XCTAssertEqual(ClimatePresentation.intentLabel(targetTempC: 22.0, interiorTempC: 19.0, isActive: false), "Standby")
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
