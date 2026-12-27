import Foundation

/// Stateful Zeekr 7X Privilege AWD (EU) simulator for SwiftUI previews, interactive demos,
/// and deterministic unit tests.
public actor MockZeekrAPIClient: ZeekrAPIClientProtocol {
    public nonisolated let executionMode: TransportExecutionMode = .synchronousState
    private var state: VehicleState
    private var session: ZeekrSession?
    public let simulatedLatencyNanoseconds: UInt64

    public init(
        initialState: VehicleState = .defaultMock,
        simulatedLatencyNanoseconds: UInt64 = 80_000_000
    ) {
        self.state = initialState
        self.simulatedLatencyNanoseconds = simulatedLatencyNanoseconds
    }

    public func currentState() -> VehicleState {
        state
    }

    public func reset(to newState: VehicleState = .defaultMock) {
        state = newState
    }

    public func updateSession(_ session: ZeekrSession?) {
        self.session = session
    }

    public func authenticate(credentials: ZeekrCredentials) async throws -> ZeekrSession {
        try await simulateLatency()
        let created = ZeekrSession(
            accessToken: "mock-eu-access-\(UUID().uuidString.lowercased())",
            refreshToken: "mock-eu-refresh-\(UUID().uuidString.lowercased())",
            userId: "mock-zeekr-eu-\(credentials.countryCode.lowercased())",
            expiresAt: Date().addingTimeInterval(3600)
        )
        session = created
        return created
    }

    public func refreshSession(_ session: ZeekrSession) async throws -> ZeekrSession {
        try await simulateLatency()
        let refreshed = ZeekrSession(
            accessToken: "mock-eu-access-\(UUID().uuidString.lowercased())",
            refreshToken: "mock-eu-refresh-\(UUID().uuidString.lowercased())",
            userId: session.userId,
            expiresAt: Date().addingTimeInterval(3600)
        )
        self.session = refreshed
        return refreshed
    }

    public func fetchVehicleList() async throws -> [DiscoveredVehicle] {
        try await simulateLatency()
        return [
            DiscoveredVehicle(
                vin: "LVYZEEKR7X26EU001",
                modelName: "2026 Zeekr 7X Privilege AWD",
                plateNumber: "ZKR 77X",
                series: "7X"
            )
        ]
    }

    public func fetchVehicleStatus(vin: String) async throws -> VehicleState {
        try await simulateLatency()
        return state
    }

    public func sendCommand(
        _ command: VehicleCommand,
        vin: String
    ) async throws -> (state: VehicleState, receipt: CommandReceipt) {
        try await simulateLatency()

        let toastMessage: String

        switch command {
        case .setLocked(let locked):
            state.isLocked = locked
            state.hasConfirmedLockStatus = true
            if !locked {
                state.isSentryArmed = false
            }
            toastMessage = locked ? "Zeekr 7X Locked" : "Zeekr 7X Unlocked"

        case .setClimate(let active):
            state.isClimateActive = active
            toastMessage = active ? "Climate Preconditioning Active" : "Climate Off"

        case .setTargetTemperature(let celsius):
            let clamped = min(28.0, max(16.0, (celsius * 10).rounded() / 10))
            let formatted = String(format: "%.1f", clamped)
            state.isClimateActive = true
            state.driverTempC = clamped
            state.passengerTempC = clamped
            state.rearTempC = clamped
            toastMessage = "Cabin Target \(formatted)°C"

        case .setSeatComfort(let zone, let comfortState):
            state.setSeatComfort(comfortState, for: zone)
            toastMessage = "\(zone.displayName): \(comfortState.displayLabel)"

        case .setSteeringWheelHeat(let level):
            let clamped = min(3, max(0, level))
            state.steeringWheelHeatLevel = clamped
            toastMessage = clamped > 0
                ? "Steering Wheel Heat · Level \(clamped)"
                : "Steering Wheel Heater Off"

        case .setDefrost(let active):
            state.isDefrostActive = active
            toastMessage = active ? "Front & Mirror Defrost Active" : "Front & Mirror Defrost Off"

        case .setPanoramicSunshade(let closed):
            state.isPanoramicSunshadeClosed = closed
            toastMessage = closed ? "Panoramic Sunshade Closed" : "Panoramic Sunshade Opened"

        case .setFrunk(let open):
            state.isFrunkOpen = open
            toastMessage = open ? "42 L Frunk Unlatched" : "Frunk Closed"

        case .setTailgate(let open):
            state.isTailgateOpen = open
            toastMessage = open ? "539 L Power Tailgate Opening" : "Tailgate Closing"

        case .setChargePort(let open):
            guard open || VehicleStateMachine.canToggleChargePort(in: state) else {
                toastMessage = "Unplug cable before closing charge port"
                break
            }
            state.isChargePortOpen = open
            toastMessage = open ? "Charge Port Opened" : "Charge Port Closed"

        case .setCharging(let active):
            state.isCharging = active
            if active {
                state.isPluggedIn = true
                state.isChargePortOpen = true
                state.reportedChargePowerKW = state.chargeMode == .dc420kW ? 362.0 : 11.0
                state.reportedChargeVoltageV = state.chargeMode == .dc420kW ? 812.0 : 400.0
                state.reportedMinutesToFull = nil
                toastMessage = "Charging Started"
            } else {
                state.reportedChargePowerKW = nil
                state.reportedChargeVoltageV = nil
                state.reportedMinutesToFull = nil
                toastMessage = "Charging Stopped"
            }

        case .setChargeLimit(let percent):
            let clamped = min(100, max(50, percent))
            state.chargeLimitPercent = clamped
            toastMessage = "Charge Limit Set to \(clamped)%"

        case .setChargingPlan(let plan):
            state.chargingPlan = plan
            toastMessage = plan.isEnabled
                ? "Scheduled Charging: \(plan.windowSummary)"
                : "Scheduled Charging Off"

        case .setTravelPlan(let plan):
            state.travelPlan = plan
            state.hasConfirmedTravelPlan = true
            toastMessage = plan.isEnabled
                ? "Scheduled Trip: \(plan.dayLabel) \(plan.departureTime)"
                : "Scheduled Trip Off"

        case .setWindowsVented(let vented):
            state.isWindowsVented = vented
            toastMessage = vented ? "Windows Vented 15%" : "All Windows Closed"

        case .flashMatrixLEDs:
            toastMessage = "EU Matrix LED Welcome Sequence"

        case .setSentry(let armed):
            if armed && !VehicleStateMachine.canArmSentry(in: state) {
                toastMessage = "Lock vehicle to arm Sentry Mode"
                break
            }
            state.isSentryArmed = armed
            toastMessage = armed ? "Sentry Mode Armed · 360° Active" : "Sentry Mode Disarmed"

        case .setBatteryPreconditioning(let active):
            state.isBatteryPreconditioningActive = active
            toastMessage = active ? "Battery Preconditioning On" : "Battery Preconditioning Off"
        }

        let receipt = CommandReceipt(message: toastMessage)
        return (state: state, receipt: receipt)
    }

    private func simulateLatency() async throws {
        guard simulatedLatencyNanoseconds > 0 else { return }
        try await Task.sleep(nanoseconds: simulatedLatencyNanoseconds)
    }
}
