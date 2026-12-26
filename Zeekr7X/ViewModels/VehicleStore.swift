import Foundation
import Observation
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

// MARK: - Command Domain

public enum CommandDomain: Hashable, Sendable {
    case lock
    case climate
    case seatComfort(SeatZone)
    case steeringWheelHeat
    case defrost
    case batteryPreconditioning
    case panoramicSunshade
    case frunk
    case tailgate
    case chargePort
    case charging
    case chargeLimit
    case chargingPlan
    case travelPlan
    case windows
    case lighting
    case sentry
}

extension VehicleCommand {
    public var domain: CommandDomain {
        switch self {
        case .setLocked: return .lock
        case .setClimate, .setTargetTemperature: return .climate
        case .setSeatComfort(let zone, _): return .seatComfort(zone)
        case .setSteeringWheelHeat: return .steeringWheelHeat
        case .setDefrost: return .defrost
        case .setBatteryPreconditioning: return .batteryPreconditioning
        case .setPanoramicSunshade: return .panoramicSunshade
        case .setFrunk: return .frunk
        case .setTailgate: return .tailgate
        case .setChargePort: return .chargePort
        case .setCharging: return .charging
        case .setChargeLimit: return .chargeLimit
        case .setChargingPlan: return .chargingPlan
        case .setTravelPlan: return .travelPlan
        case .setWindowsVented: return .windows
        case .flashMatrixLEDs: return .lighting
        case .setSentry: return .sentry
        }
    }
}

// MARK: - Pure Trip Orchestrator

public enum TripOrchestrator {
    public static func isTripArmedOnCar(
        _ trip: FutureTripSchedule,
        in trips: [FutureTripSchedule],
        masterEnabled: Bool,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Bool {
        guard masterEnabled,
              trip.isEnabled,
              trip.hasAnyOption,
              !trip.isExpired(relativeTo: now),
              trip.isWithinCarWindow(relativeTo: now)
        else {
            return false
        }

        let inWindowSorted = trips
            .filter {
                $0.isEnabled
                    && $0.hasAnyOption
                    && !$0.isExpired(relativeTo: now)
                    && $0.isWithinCarWindow(relativeTo: now)
            }
            .sorted { $0.nextOccurrence(relativeTo: now, calendar: calendar) < $1.nextOccurrence(relativeTo: now, calendar: calendar) }

        let targetDay = trip.isoWeekdayString(calendar: calendar)
        guard let winnerForWeekday = inWindowSorted.first(where: { $0.isoWeekdayString(calendar: calendar) == targetDay }) else {
            return false
        }
        return winnerForWeekday.id == trip.id
    }

    public static func buildCarTravelPlan(
        from trips: [FutureTripSchedule],
        masterEnabled: Bool,
        hadArmedPlan: Bool,
        currentTravelPlan: TravelSchedulePlan,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> (plan: TravelSchedulePlan?, signature: String) {
        let inWindowSorted = trips
            .filter {
                $0.isEnabled
                    && $0.hasAnyOption
                    && !$0.isExpired(relativeTo: now)
                    && $0.isWithinCarWindow(relativeTo: now)
            }
            .sorted { $0.nextOccurrence(relativeTo: now, calendar: calendar) < $1.nextOccurrence(relativeTo: now, calendar: calendar) }

        guard masterEnabled, let soonest = inWindowSorted.first else {
            if hadArmedPlan || (!masterEnabled && currentTravelPlan.isEnabled) {
                var offPlan = currentTravelPlan
                offPlan.isEnabled = false
                offPlan.scheduleList = []
                offPlan.scheduledTimeMs = ""
                return (offPlan, "OFF")
            }
            return (nil, "OFF")
        }

        var seenDays = Set<String>()
        var slots: [TravelScheduleSlot] = []
        for trip in inWindowSorted {
            let day = trip.isoWeekdayString(calendar: calendar)
            guard !seenDays.contains(day) else { continue }
            seenDays.insert(day)
            slots.append(
                TravelScheduleSlot(
                    day: day,
                    startTime: trip.timeHHMM(calendar: calendar),
                    timerActivation: "1"
                )
            )
        }
        slots.sort { (Int($0.day) ?? 99) < (Int($1.day) ?? 99) }

        let soonestOccurrence = soonest.nextOccurrence(relativeTo: now, calendar: calendar)
        let soonestMs = String(Int64(soonestOccurrence.timeIntervalSince1970 * 1000.0))

        let plan = TravelSchedulePlan(
            isEnabled: soonest.hasAnyOption,
            dayLabel: soonest.formattedDateLabel(relativeTo: now, calendar: calendar),
            departureTime: soonest.timeHHMM(calendar: calendar),
            scheduledTimeMs: soonestMs,
            batteryPreconditioning: soonest.batteryPreconditioning,
            acPreconditioning: soonest.acPreconditioning,
            steeringWheelHeating: soonest.steeringWheelHeating,
            scheduleList: slots,
            timerId: currentTravelPlan.timerId.isEmpty ? "4" : currentTravelPlan.timerId
        )

        let slotSig = slots.map { "\($0.day)@\($0.startTime)" }.joined(separator: ",")
        let oneShotSig = soonest.repeatWeekly ? "weekly" : soonestMs
        let sig = "\(plan.isEnabled)|\(slotSig)|\(oneShotSig)|b\(plan.batteryPreconditioning)|a\(plan.acPreconditioning)|w\(plan.steeringWheelHeating)"
        return (plan, sig)
    }
}

// MARK: - Vehicle Store

@MainActor
@Observable
public final class VehicleStore {
    public private(set) var state: VehicleState
    public var themeMode: NordicThemeMode = .night
    public private(set) var hasManualThemeOverride: Bool = false
    public var cameraAngle: VehicleCameraAngle = .front34
    public private(set) var activeToast: ToastNotification?
    public private(set) var drlFlashCount: Int = 0
    public private(set) var isSyncing: Bool = false
    public private(set) var inFlightDomains: Set<CommandDomain> = []
    public private(set) var isInitialLoading: Bool = true
    public private(set) var initialLoadStatus: String = "Connecting to Zeekr EU Cloud…"
    public private(set) var lastSyncedAt: Date?

    public var preferredColorSchemeOverride: ColorScheme? {
        hasManualThemeOverride ? themeMode.colorScheme : nil
    }

    // MARK: - Cloud Connection State

    public var connectionProfile: ZeekrConnectionProfile
    public private(set) var activeSession: ZeekrSession?
    public private(set) var discoveredVehicles: [DiscoveredVehicle] = []
    public private(set) var diagnostics: [APIDiagnosticEntry] = []
    public private(set) var lastConnectionError: String?
    public private(set) var isAuthenticating: Bool = false

    // MARK: - Future Trip Schedule Queue

    public private(set) var futureTrips: [FutureTripSchedule] = []
    public var futureTripsMasterEnabled: Bool = true

    // MARK: - Automations (Auto-Sentry & Cold-Weather Battery Preconditioning)

    public private(set) var automationSettings: AutomationSettings
    private var sentryLockEpisode: SentryLockEpisode?
    private var isAutoArmingSentry: Bool = false

    public var isLiveCloudConnected: Bool {
        switch connectionProfile.mode {
        case .demo:
            return false
        case .liveEU:
            return activeSession != nil && !(activeSession?.isExpired ?? true)
        }
    }

    public var connectionStatusLabel: String {
        switch connectionProfile.mode {
        case .demo:
            return "Offline Demo"
        case .liveEU:
            guard let session = activeSession else {
                return "Live EU · Not Signed In"
            }
            return session.isExpired ? "Session Expired" : "Connected · EU Cloud"
        }
    }

    public var activeVIN: String {
        let trimmed = connectionProfile.vin.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "LVYZEEKR7X26EU001" : trimmed
    }

    private var mockClient: MockZeekrAPIClient
    private var liveClient: ZeekrEUTSPClient?
    private var injectedClient: (any ZeekrAPIClientProtocol)?
    private let userDefaults: UserDefaults
    private let keychain: ZeekrKeychainStoring
    private let usesCustomUserDefaults: Bool
    private let usesCustomKeychain: Bool
    private var toastDismissTask: Task<Void, Never>?
    private var postCommandSyncTask: Task<Void, Never>?
    private var climateReconciliationTask: Task<Void, Never>?
    private var domainOperationTail: [CommandDomain: Task<Void, Never>] = [:]
    private var hasPendingAppOwnedTravelPlan: Bool = false
    private var inMemoryLastSyncedCarTripSignature: String?
    internal var liveURLSessionOverride: URLSession?
    internal var reconciliationDelaysNanosecondsOverride: [UInt64]?
    private var geocodeTask: Task<Void, Never>?
    private var trustedZoneGeocodeTask: Task<Void, Never>?
    private var resolvedLocalityCache: [String: String] = [:]
    private var commandSequence: UInt64 = 0
    private var domainCommandSequences: [CommandDomain: UInt64] = [:]
    private var activeSyncCount: Int = 0 {
        didSet {
            isSyncing = activeSyncCount > 0
        }
    }
    private var climateStartSequence: UInt64 = 0
    private var pendingAutoBatteryPreconditioning: Bool = false
    private var pendingClimateNotificationTargetTempC: Double?
    private var pendingOffStateTargetTempC: Double?
    private var pendingFreshAutoSentryRefresh: Bool = false

    #if canImport(UIKit)
    private let lightHapticGenerator = UIImpactFeedbackGenerator(style: .light)
    private let mediumHapticGenerator = UIImpactFeedbackGenerator(style: .medium)
    private let selectionHapticGenerator = UISelectionFeedbackGenerator()
    #endif

    private var canPersistDefaults: Bool {
        injectedClient == nil || usesCustomUserDefaults
    }

    private var canPersistKeychain: Bool {
        injectedClient == nil || usesCustomKeychain
    }

    public func isCommandInFlight(_ domain: CommandDomain) -> Bool {
        inFlightDomains.contains(domain)
    }

    private static let maxDiagnosticsCount = 50
    private static let persistedThemeKey = "zeekr7x.selectedThemeMode"
    private static let futureTripsStorageKey = "zeekr7x.futureTripSchedules"
    private static let futureTripsMasterKey = "zeekr7x.futureTripsMasterEnabled"
    private static let lastSyncedCarTripSignatureKey = "zeekr7x.lastSyncedCarTripSignature"
    public static let telemetryFreshnessMaxAgeSeconds: TimeInterval = 10 * 60

    private var activeClient: any ZeekrAPIClientProtocol {
        if let injectedClient {
            return injectedClient
        }
        switch connectionProfile.mode {
        case .demo:
            return mockClient
        case .liveEU:
            if let liveClient {
                return liveClient
            }
            rebuildClients()
            if let liveClient {
                return liveClient
            }
            return mockClient
        }
    }

    public init(
        apiClient: (any ZeekrAPIClientProtocol)? = nil,
        initialState: VehicleState = .defaultMock,
        userDefaults: UserDefaults = .standard,
        keychain: ZeekrKeychainStoring = ZeekrKeychainStore.shared
    ) {
        self.state = initialState
        self.mockClient = MockZeekrAPIClient(initialState: initialState)
        self.injectedClient = apiClient
        self.userDefaults = userDefaults
        self.keychain = keychain
        self.usesCustomUserDefaults = (userDefaults !== UserDefaults.standard)
        self.usesCustomKeychain = !(keychain is ZeekrKeychainStore) || (apiClient == nil)

        if apiClient == nil || usesCustomUserDefaults || usesCustomKeychain {
            if let savedRaw = userDefaults.string(forKey: Self.persistedThemeKey),
               let savedTheme = NordicThemeMode(rawValue: savedRaw)
            {
                self.themeMode = savedTheme
                self.hasManualThemeOverride = true
            } else if apiClient == nil {
                #if canImport(UIKit)
                let isLightSystem = UITraitCollection.current.userInterfaceStyle == .light
                self.themeMode = isLightSystem ? .frost : .night
                #endif
            }

            if apiClient == nil || usesCustomKeychain {
                var loadedProfile = keychain.loadProfile()
                var profileNeedsSave = false
                if !loadedProfile.hasSigningKeys,
                   let bundled = ZeekrSigningSecrets.loadFromEnvironmentOrBundle()
                {
                    loadedProfile.appId = bundled.appId
                    loadedProfile.hmacAccessKey = bundled.hmacAccessKey
                    loadedProfile.hmacSecretKey = bundled.hmacSecretKey
                    loadedProfile.prodSecret = bundled.prodSecret
                    loadedProfile.passwordPublicKey = bundled.passwordPublicKey
                    loadedProfile.vinKey = bundled.vinKey
                    loadedProfile.vinIV = bundled.vinIV
                    profileNeedsSave = true
                }
                if profileNeedsSave {
                    try? keychain.saveProfile(loadedProfile)
                }
                self.connectionProfile = loadedProfile
                self.activeSession = keychain.loadSession()
            } else {
                self.connectionProfile = ZeekrConnectionProfile(mode: .demo)
                self.activeSession = nil
            }

            if apiClient != nil {
                self.isInitialLoading = false
            }

            self.futureTripsMasterEnabled = userDefaults.object(forKey: Self.futureTripsMasterKey) as? Bool ?? true
            self.futureTrips = Self.loadAndPrunePersistedFutureTrips(from: userDefaults)
            self.automationSettings = AutomationSettings.load(from: userDefaults)
            self.sentryLockEpisode = nil
            self.sentryLockEpisode = SentryLockEpisode.load(forVIN: self.activeVIN, from: userDefaults)
        } else {
            self.connectionProfile = ZeekrConnectionProfile(mode: .demo)
            self.activeSession = nil
            self.isInitialLoading = false
            self.automationSettings = AutomationSettings()
            self.sentryLockEpisode = nil
        }

        rebuildClients()
    }

    // MARK: - Cloud Connection Management

    public func saveConnectionProfile(_ profile: ZeekrConnectionProfile) {
        let previousVIN = activeVIN
        connectionProfile = profile
        persistProfile(profile)
        if activeVIN != previousVIN {
            reloadSentryLockEpisodeForActiveVIN()
        }
        rebuildClients()
        triggerLightHaptic()
        showToast("Connection Settings Saved")
    }

    public func setConnectionMode(_ mode: ConnectionMode) {
        guard connectionProfile.mode != mode else { return }
        triggerSelectionHaptic()
        withAnimation(NordicAnimation.nordicEase(duration: 0.25)) {
            connectionProfile.mode = mode
            if mode == .demo {
                lastConnectionError = nil
            }
        }
        persistProfile(connectionProfile)
        rebuildClients()
        let toast: String
        switch mode {
        case .demo: toast = "Offline Demo Mode"
        case .liveEU: toast = "Live EU Cloud Mode"
        }
        showToast(toast)
    }

    @discardableResult
    public func importSecretsFromBundle() -> Bool {
        guard let secrets = ZeekrSigningSecrets.loadFromEnvironmentOrBundle() else {
            showToast("No Signing Keys Found in xcconfig")
            return false
        }
        connectionProfile.appId = secrets.appId
        connectionProfile.hmacAccessKey = secrets.hmacAccessKey
        connectionProfile.hmacSecretKey = secrets.hmacSecretKey
        if !secrets.prodSecret.isEmpty {
            connectionProfile.prodSecret = secrets.prodSecret
        }
        if !secrets.passwordPublicKey.isEmpty {
            connectionProfile.passwordPublicKey = secrets.passwordPublicKey
        }
        if !secrets.vinKey.isEmpty {
            connectionProfile.vinKey = secrets.vinKey
        }
        if !secrets.vinIV.isEmpty {
            connectionProfile.vinIV = secrets.vinIV
        }
        persistProfile(connectionProfile)
        rebuildClients()
        triggerLightHaptic()
        showToast("Signing Keys Loaded from xcconfig")
        return true
    }

    public func signInAndDiscoverVehicles() {
        guard !isAuthenticating else { return }

        guard connectionProfile.hasCredentials else {
            lastConnectionError = "Enter your secondary Zeekr EU email and password before signing in."
            showToast("Missing Zeekr Account Credentials")
            return
        }

        guard connectionProfile.hasSigningKeys else {
            lastConnectionError = "Enter or load local HMAC signing keys extracted via Wysie/zeekr_key_extractor."
            showToast("Missing Local Signing Keys")
            return
        }

        triggerMediumHaptic()
        isAuthenticating = true
        lastConnectionError = nil

        if connectionProfile.mode != .liveEU {
            connectionProfile.mode = .liveEU
        }
        persistProfile(connectionProfile)
        rebuildClients()

        let credentials = normalizedCredentials()

        Task { [weak self] in
            guard let self else { return }
            defer { self.isAuthenticating = false }

            do {
                let client = self.activeClient
                let session = try await client.authenticate(credentials: credentials)
                self.activeSession = session
                if self.canPersistKeychain {
                    do {
                        try self.keychain.saveSession(session)
                    } catch {
                        self.lastConnectionError = error.localizedDescription
                    }
                }
                self.rebuildClients()

                let authedClient = self.activeClient
                let vehicles = try await authedClient.fetchVehicleList()
                self.discoveredVehicles = vehicles

                if self.connectionProfile.vin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   let firstVehicle = vehicles.first {
                    self.connectionProfile.vin = firstVehicle.vin
                    self.persistProfile(self.connectionProfile)
                    self.reloadSentryLockEpisodeForActiveVIN()
                }

                let countLabel = vehicles.count == 1 ? "1 Vehicle" : "\(vehicles.count) Vehicles"
                self.showToast(
                    vehicles.isEmpty
                        ? "EU Cloud Signed In"
                        : "EU Cloud Connected · \(countLabel)"
                )
                self.refreshStatus()
            } catch {
                self.lastConnectionError = error.localizedDescription
                self.showToast("EU Cloud Sign-In Failed")
            }
        }
    }

    private func normalizedCredentials() -> ZeekrCredentials {
        let code = connectionProfile.countryCode
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        return ZeekrCredentials(
            email: connectionProfile.email.trimmingCharacters(in: .whitespacesAndNewlines),
            password: connectionProfile.password,
            countryCode: code.isEmpty ? "SE" : code
        )
    }

    public func signOut() {
        triggerLightHaptic()
        postCommandSyncTask?.cancel()
        postCommandSyncTask = nil
        climateReconciliationTask?.cancel()
        climateReconciliationTask = nil
        for task in domainOperationTail.values {
            task.cancel()
        }
        domainOperationTail.removeAll()
        hasPendingAppOwnedTravelPlan = false
        inMemoryLastSyncedCarTripSignature = nil
        climateStartSequence &+= 1
        pendingAutoBatteryPreconditioning = false
        pendingClimateNotificationTargetTempC = nil
        pendingOffStateTargetTempC = nil
        geocodeTask?.cancel()
        geocodeTask = nil
        trustedZoneGeocodeTask?.cancel()
        trustedZoneGeocodeTask = nil
        activeSession = nil
        discoveredVehicles = []
        lastConnectionError = nil
        sentryLockEpisode = nil
        if canPersistDefaults {
            SentryLockEpisode.clearAll(from: userDefaults)
        }
        if canPersistKeychain {
            keychain.clearSession()
        }
        rebuildClients()
        showToast("Signed Out")
    }

    public func clearDiagnostics() {
        triggerLightHaptic()
        diagnostics.removeAll()
        showToast("Diagnostics Cleared")
    }

    public func appendDiagnostic(_ entry: APIDiagnosticEntry) {
        diagnostics.insert(entry, at: 0)
        if diagnostics.count > Self.maxDiagnosticsCount {
            diagnostics.removeLast(diagnostics.count - Self.maxDiagnosticsCount)
        }
    }

    private func persistProfile(_ profile: ZeekrConnectionProfile) {
        guard canPersistKeychain else { return }
        do {
            try keychain.saveProfile(profile)
        } catch {
            lastConnectionError = error.localizedDescription
        }
    }

    internal func configureLiveURLSessionForTesting(_ urlSession: URLSession) {
        liveURLSessionOverride = urlSession
        rebuildClients()
    }

    private func rebuildClients() {
        let diagnosticHandler: @Sendable (APIDiagnosticEntry) -> Void = { [weak self] entry in
            Task { @MainActor in
                self?.appendDiagnostic(entry)
            }
        }

        liveClient = ZeekrEUTSPClient(
            configuration: ZeekrEUConfiguration(
                baseURL: connectionProfile.gatewayURL,
                authBaseURL: connectionProfile.authGatewayURL
            ),
            secrets: connectionProfile.toSigningSecrets(),
            session: activeSession,
            isLiveNetworkEnabled: true,
            urlSession: liveURLSessionOverride ?? ZeekrEUTSPClient.makeEphemeralURLSession(),
            deviceId: keychain.loadOrCreateDeviceId(),
            onDiagnostic: diagnosticHandler
        )
    }

    // MARK: - Toast & Presentation Actions

    public func showToast(_ message: String) {
        toastDismissTask?.cancel()
        let toast = ToastNotification(message: message)
        withAnimation(NordicAnimation.toastAppear) {
            activeToast = toast
        }

        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_100_000_000)
            guard !Task.isCancelled else { return }
            guard let self, self.activeToast?.id == toast.id else { return }
            withAnimation(NordicAnimation.toastAppear) {
                self.activeToast = nil
            }
        }
    }

    public func syncSystemColorScheme(_ scheme: ColorScheme) {
        guard !hasManualThemeOverride else { return }
        let target: NordicThemeMode = (scheme == .light) ? .frost : .night
        if themeMode != target {
            themeMode = target
        }
    }

    public func setTheme(_ mode: NordicThemeMode) {
        guard themeMode != mode || !hasManualThemeOverride else { return }
        triggerSelectionHaptic()
        hasManualThemeOverride = true
        if canPersistDefaults {
            userDefaults.set(mode.rawValue, forKey: Self.persistedThemeKey)
        }
        withAnimation(NordicAnimation.themeTransition) {
            themeMode = mode
        }
        showToast("\(mode.rawValue) Theme")
    }

    public func handleScenePhaseActive() {
        var needsRebuild = false
        if canPersistKeychain {
            if case .success(let savedProfile?) = keychain.loadProfileResult(),
               savedProfile != connectionProfile {
                connectionProfile = savedProfile
                needsRebuild = true
            }
            if let savedSession = keychain.loadSession(),
               savedSession != activeSession {
                activeSession = savedSession
                needsRebuild = true
            }
        }
        if canPersistDefaults {
            sentryLockEpisode = SentryLockEpisode.load(forVIN: activeVIN, from: userDefaults)
        }
        if needsRebuild {
            rebuildClients()
        }
    }

    public func toggleTheme() {
        let nextMode: NordicThemeMode = (themeMode == .night) ? .frost : .night
        setTheme(nextMode)
    }

    /// Runs once on cold start while `LaunchLoadingView` is displayed, loading initial
    /// live EU Cloud telemetry (or silently re-authenticating if saved credentials exist)
    /// with a bounded safety timeout so the user never gets stuck offline.
    public func performInitialLaunchLoad() async {
        guard isInitialLoading else { return }

        let start = ContinuousClock.now
        let minDisplaySeconds: Double = 0.55

        if injectedClient == nil, connectionProfile.mode == .liveEU {
            if isLiveCloudConnected {
                initialLoadStatus = "Syncing Zeekr 7X Telemetry…"
                await runBoundedLaunchSync(timeoutSeconds: 4.5)
            } else if connectionProfile.hasCredentials && connectionProfile.hasSigningKeys {
                initialLoadStatus = "Signing In to Zeekr EU Cloud…"
                await runBoundedLaunchLoginAndSync(timeoutSeconds: 6.0)
            } else {
                initialLoadStatus = "Preparing Zeekr 7X…"
            }
        }

        let elapsed = start.duration(to: .now)
        let elapsedSeconds = Double(elapsed.components.seconds)
            + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000_000.0
        if elapsedSeconds < minDisplaySeconds {
            let remainingNs = UInt64((minDisplaySeconds - elapsedSeconds) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: remainingNs)
        }

        pruneAndSyncFutureTrips(forcePush: false)

        withAnimation(NordicAnimation.nordicEase(duration: 0.42)) {
            isInitialLoading = false
        }
    }

    private func runBoundedLaunchSync(timeoutSeconds: Double) async {
        let syncTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let seqBefore = self.commandSequence
            do {
                var latest = try await self.fetchCurrentVehicleStatus(forceFresh: false)
                guard self.commandSequence == seqBefore else { return }
                self.applyCachedLocalityAndResolveIfNeeded(to: &latest)
                self.applyPendingTargetTempIfNeeded(to: &latest)
                let previous = self.state
                self.state = latest
                self.syncCameraAngleIfNeeded(for: latest, previous: previous)
                self.lastSyncedAt = Date()
                self.lastConnectionError = nil
                self.evaluateAutoSentryIfNeeded(for: latest, hasFreshTelemetry: latest.isFreshTelemetry)
            } catch is CancellationError {
                return
            } catch let urlError as URLError where urlError.code == .cancelled {
                return
            } catch {
                self.lastConnectionError = error.localizedDescription
            }
        }

        let timeoutTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
            syncTask.cancel()
        }

        await syncTask.value
        timeoutTask.cancel()
    }

    private func runBoundedLaunchLoginAndSync(timeoutSeconds: Double) async {
        let loginTask = Task { @MainActor [weak self] in
            guard let self else { return }
            self.rebuildClients()
            guard let client = self.liveClient else { return }
            let seqBefore = self.commandSequence
            let credentials = self.normalizedCredentials()
            do {
                let session = try await client.authenticate(credentials: credentials)
                try Task.checkCancellation()
                self.activeSession = session
                if self.canPersistKeychain {
                    try? self.keychain.saveSession(session)
                }

                self.initialLoadStatus = "Syncing Zeekr 7X Telemetry…"
                if self.connectionProfile.vin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let vehicles = try await client.fetchVehicleList()
                    self.discoveredVehicles = vehicles
                    if let first = vehicles.first {
                        self.connectionProfile.vin = first.vin
                        self.persistProfile(self.connectionProfile)
                        self.reloadSentryLockEpisodeForActiveVIN()
                    }
                }
                var latest = try await client.fetchVehicleStatus(vin: self.activeVIN, forceFresh: false)
                guard self.commandSequence == seqBefore else { return }
                self.applyCachedLocalityAndResolveIfNeeded(to: &latest)
                self.applyPendingTargetTempIfNeeded(to: &latest)
                let previous = self.state
                self.state = latest
                self.syncCameraAngleIfNeeded(for: latest, previous: previous)
                self.lastSyncedAt = Date()
                self.lastConnectionError = nil
                self.evaluateAutoSentryIfNeeded(for: latest, hasFreshTelemetry: latest.isFreshTelemetry)
            } catch is CancellationError {
                return
            } catch let urlError as URLError where urlError.code == .cancelled {
                return
            } catch {
                self.lastConnectionError = error.localizedDescription
            }
        }

        let timeoutTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
            loginTask.cancel()
        }

        await loginTask.value
        timeoutTask.cancel()
    }

    public func refreshStatus(silent: Bool = false, forceFresh: Bool? = nil) {
        guard activeSyncCount == 0 else { return }
        activeSyncCount += 1
        if !silent {
            triggerLightHaptic()
        }
        let shouldForceFresh = forceFresh ?? !silent
        let seqBefore = commandSequence

        Task { [weak self] in
            guard let self else { return }
            defer {
                self.activeSyncCount = max(0, self.activeSyncCount - 1)
                self.runPendingFreshAutoSentryRefreshIfNeeded()
            }
            await self.performStatusRefresh(
                forceFresh: shouldForceFresh,
                silent: silent,
                sequenceBefore: seqBefore
            )
        }
    }

    /// Async refresh helper suitable for SwiftUI `.refreshable` pull-to-refresh gestures.
    public func refreshStatusAsync(forceFresh: Bool = true) async {
        guard activeSyncCount == 0 else { return }
        activeSyncCount += 1
        triggerLightHaptic()
        let seqBefore = commandSequence
        defer {
            activeSyncCount = max(0, activeSyncCount - 1)
            runPendingFreshAutoSentryRefreshIfNeeded()
        }

        await performStatusRefresh(
            forceFresh: forceFresh,
            silent: false,
            sequenceBefore: seqBefore
        )
    }

    private func runPendingFreshAutoSentryRefreshIfNeeded() {
        guard activeSyncCount == 0, pendingFreshAutoSentryRefresh else { return }
        pendingFreshAutoSentryRefresh = false
        guard automationSettings.autoSentryEnabled,
              injectedClient == nil,
              connectionProfile.mode == .liveEU,
              isLiveCloudConnected
        else {
            return
        }
        refreshStatus(silent: true, forceFresh: true)
    }

    private func performStatusRefresh(
        forceFresh: Bool,
        silent: Bool,
        sequenceBefore: UInt64
    ) async {
        do {
            var latest = try await fetchCurrentVehicleStatus(forceFresh: forceFresh)
            guard commandSequence == sequenceBefore else { return }
            applyCachedLocalityAndResolveIfNeeded(to: &latest)
            applyPendingTargetTempIfNeeded(to: &latest)
            let previous = state
            withAnimation(NordicAnimation.nordicEase(duration: 0.35)) {
                state = latest
                syncCameraAngleIfNeeded(for: latest, previous: previous)
            }
            lastSyncedAt = Date()
            lastConnectionError = nil
            if !silent {
                showToast("Telemetry Synced")
            }
            evaluateAutoSentryIfNeeded(for: latest, hasFreshTelemetry: latest.isFreshTelemetry)
        } catch {
            switch connectionProfile.mode {
            case .liveEU:
                lastConnectionError = error.localizedDescription
                if !silent {
                    showToast("EU Sync Failed · Check Diagnostics")
                }
            case .demo:
                if !silent {
                    showToast("Sync Failed · Using Cached Telemetry")
                }
            }
        }
    }

    private func fetchCurrentVehicleStatus(forceFresh: Bool) async throws -> VehicleState {
        if injectedClient == nil, connectionProfile.mode == .liveEU {
            if liveClient == nil {
                rebuildClients()
            }
            if let liveClient {
                return try await liveClient.fetchVehicleStatus(vin: activeVIN, forceFresh: forceFresh)
            }
        }
        return try await activeClient.fetchVehicleStatus(vin: activeVIN)
    }

    /// Quietly refreshes telemetry when returning to the foreground if connected and
    /// the last sync is older than `minInterval` seconds.
    public func refreshStatusIfStale(minInterval: TimeInterval = 20) {
        pruneAndSyncFutureTrips(forcePush: false)
        guard connectionProfile.mode != .demo, isLiveCloudConnected, !isSyncing else { return }
        if let lastSyncedAt, Date().timeIntervalSince(lastSyncedAt) < minInterval {
            return
        }
        refreshStatus(silent: true, forceFresh: false)
    }

    public func triggerDRLFlash() {
        drlFlashCount += 1
    }

    // MARK: - Lock, Security & Lighting

    public func toggleLock() {
        setLocked(!state.isLocked)
    }

    // MARK: - State Machine Stage Snapshots

    public func stageSnapshot(for angle: VehicleCameraAngle) -> VehicleStageSnapshot {
        VehicleStateMachine.stageSnapshot(
            for: state,
            angle: angle,
            isDarkMode: themeMode == .night,
            assetExists: NordicAssetImage.exists(named:)
        )
    }

    public func chargingStageSnapshot() -> VehicleStageSnapshot {
        VehicleStateMachine.chargingStageSnapshot(
            for: state,
            isDarkMode: themeMode == .night,
            assetExists: NordicAssetImage.exists(named:)
        )
    }

    public func setLocked(_ nextLocked: Bool) {
        guard state.isLocked != nextLocked else { return }
        let transition = VehicleStateMachine.transition(
            from: state,
            currentAngle: cameraAngle,
            event: .userAction(.setLocked(nextLocked))
        )
        guard transition.accepted else {
            if let message = transition.rejectionMessage { showToast(message) }
            return
        }
        triggerMediumHaptic()
        focusCameraAngle(transition.nextCameraAngle)
        if transition.triggersDRLFlash {
            triggerDRLFlash()
        }

        dispatch(
            .setLocked(nextLocked),
            optimisticToast: transition.optimisticToast ?? (nextLocked ? "Zeekr 7X Locked" : "Zeekr 7X Unlocked")
        ) { state in
            state = transition.nextState
        }
    }

    public func flashMatrixLEDs() {
        triggerLightHaptic()
        focusCameraAngle(.front34)
        triggerDRLFlash()

        dispatch(
            .flashMatrixLEDs,
            optimisticToast: "EU Matrix LED Welcome Sequence"
        ) { _ in }
    }

    public func toggleSentry() {
        setSentry(armed: !state.isSentryArmed)
    }

    public func setSentry(armed nextArmed: Bool) {
        guard state.isSentryArmed != nextArmed else { return }
        let transition = VehicleStateMachine.transition(
            from: state,
            currentAngle: cameraAngle,
            event: .userAction(.setSentry(armed: nextArmed))
        )
        guard transition.accepted else {
            triggerLightHaptic()
            if let message = transition.rejectionMessage { showToast(message) }
            return
        }
        triggerMediumHaptic()
        focusCameraAngle(transition.nextCameraAngle)

        dispatch(
            .setSentry(armed: nextArmed),
            optimisticToast: transition.optimisticToast ?? (nextArmed ? "Sentry Mode Armed · 360° Active" : "Sentry Mode Disarmed")
        ) { state in
            state.isSentryArmed = transition.nextState.isSentryArmed
        }
    }

    public func refreshLocationAddressIfNeeded() {
        var current = state
        applyCachedLocalityAndResolveIfNeeded(to: &current)
        if current.location.locality != state.location.locality {
            state.location.locality = current.location.locality
        }
    }

    private func applyCachedLocalityAndResolveIfNeeded(to incoming: inout VehicleState) {
        let lat = incoming.location.latitude
        let lon = incoming.location.longitude
        let key = VehicleLocationResolver.coordinateCacheKey(latitude: lat, longitude: lon)
        if let cached = resolvedLocalityCache[key] {
            incoming.location.locality = cached
            return
        }
        guard injectedClient == nil,
              connectionProfile.mode == .liveEU,
              VehicleAutomationPolicy.isValidCoordinate(latitude: lat, longitude: lon)
        else {
            return
        }
        if incoming.location.locality.isEmpty {
            incoming.location.locality = incoming.location.formattedCoordinates
        }
        geocodeTask?.cancel()
        geocodeTask = Task { [weak self] in
            let resolved = await VehicleLocationResolver.reverseGeocode(latitude: lat, longitude: lon)
            guard !Task.isCancelled, let self, let resolved, !resolved.isEmpty else { return }
            self.resolvedLocalityCache[key] = resolved
            let currentKey = VehicleLocationResolver.coordinateCacheKey(
                latitude: self.state.location.latitude,
                longitude: self.state.location.longitude
            )
            if currentKey == key {
                self.state.location.locality = resolved
            }
        }
    }

    // MARK: - Automations & Battery Preconditioning

    public func setAutoSentryEnabled(_ enabled: Bool) {
        automationSettings.autoSentryEnabled = enabled
        persistAutomationSettingsIfNeeded()
        triggerSelectionHaptic()
        if enabled && automationSettings.notificationsEnabled {
            Task { await AutomationNotifier.shared.requestAuthorizationIfNeeded() }
        }
        if enabled {
            if injectedClient == nil && connectionProfile.mode == .liveEU {
                guard isLiveCloudConnected else { return }
                if activeSyncCount == 0 {
                    refreshStatus(silent: true, forceFresh: true)
                } else {
                    pendingFreshAutoSentryRefresh = true
                }
            } else {
                evaluateAutoSentryIfNeeded(for: state, hasFreshTelemetry: state.isFreshTelemetry)
            }
        } else {
            pendingFreshAutoSentryRefresh = false
        }
    }

    public func addTrustedZone(
        name: String,
        latitude: Double,
        longitude: Double,
        radiusMeters: Double = TrustedZone.defaultRadiusMeters,
        address: String? = nil
    ) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let zone = TrustedZone(
            name: trimmed.isEmpty ? "Trusted Zone" : trimmed,
            latitude: latitude,
            longitude: longitude,
            radiusMeters: radiusMeters,
            address: address
        )
        automationSettings.trustedZones.append(zone)
        persistAutomationSettingsIfNeeded()
        triggerLightHaptic()
        showToast("Added \(zone.name)")
        if zone.address == nil {
            resolveAddressForTrustedZone(id: zone.id, latitude: zone.latitude, longitude: zone.longitude)
        }
    }

    public func updateTrustedZone(
        id: UUID,
        name: String,
        latitude: Double,
        longitude: Double,
        radiusMeters: Double,
        address: String? = nil
    ) {
        guard let index = automationSettings.trustedZones.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let updated = TrustedZone(
            id: id,
            name: trimmed.isEmpty ? "Trusted Zone" : trimmed,
            latitude: latitude,
            longitude: longitude,
            radiusMeters: radiusMeters,
            address: address
        )
        automationSettings.trustedZones[index] = updated
        persistAutomationSettingsIfNeeded()
        triggerLightHaptic()
        showToast("Updated \(updated.name)")
        if updated.address == nil {
            resolveAddressForTrustedZone(id: updated.id, latitude: updated.latitude, longitude: updated.longitude)
        }
    }

    public func resolveMissingTrustedZoneAddresses() {
        guard canPersistDefaults else { return }
        let pendingZones = automationSettings.trustedZones.filter {
            $0.address == nil && VehicleAutomationPolicy.isValidCoordinate(latitude: $0.latitude, longitude: $0.longitude)
        }
        guard !pendingZones.isEmpty else { return }
        trustedZoneGeocodeTask?.cancel()
        trustedZoneGeocodeTask = Task { [weak self] in
            for zone in pendingZones {
                guard !Task.isCancelled else { return }
                await self?.resolveAndApplyTrustedZoneAddress(
                    id: zone.id,
                    latitude: zone.latitude,
                    longitude: zone.longitude
                )
            }
        }
    }

    private func resolveAddressForTrustedZone(id: UUID, latitude: Double, longitude: Double) {
        guard canPersistDefaults,
              VehicleAutomationPolicy.isValidCoordinate(latitude: latitude, longitude: longitude)
        else {
            return
        }
        Task { [weak self] in
            await self?.resolveAndApplyTrustedZoneAddress(id: id, latitude: latitude, longitude: longitude)
        }
    }

    private func resolveAndApplyTrustedZoneAddress(id: UUID, latitude: Double, longitude: Double) async {
        let key = VehicleLocationResolver.coordinateCacheKey(latitude: latitude, longitude: longitude)
        let resolved: String?
        if let cached = resolvedLocalityCache[key] {
            resolved = cached
        } else {
            let geocoded = await VehicleLocationResolver.reverseGeocode(latitude: latitude, longitude: longitude)
            if let geocoded, !geocoded.isEmpty {
                resolvedLocalityCache[key] = geocoded
            }
            resolved = geocoded
        }
        guard !Task.isCancelled,
              let resolved, !resolved.isEmpty,
              let index = automationSettings.trustedZones.firstIndex(where: { $0.id == id })
        else {
            return
        }
        let current = automationSettings.trustedZones[index]
        guard abs(current.latitude - latitude) < 1e-6,
              abs(current.longitude - longitude) < 1e-6,
              current.address == nil
        else {
            return
        }
        automationSettings.trustedZones[index].address = resolved
        persistAutomationSettingsIfNeeded()
    }

    public func removeTrustedZone(id: UUID) {
        automationSettings.trustedZones.removeAll { $0.id == id }
        persistAutomationSettingsIfNeeded()
        triggerLightHaptic()
        showToast("Trusted Zone Removed")
    }

    public func setAutoBatteryPreconditioningEnabled(_ enabled: Bool) {
        automationSettings.autoBatteryPreconditioningEnabled = enabled
        persistAutomationSettingsIfNeeded()
        triggerSelectionHaptic()
        if enabled && automationSettings.notificationsEnabled {
            Task { await AutomationNotifier.shared.requestAuthorizationIfNeeded() }
        }
    }

    public func setBatteryPreconditioningThresholdC(_ celsius: Double) {
        let clamped = min(15.0, max(0.0, celsius.rounded()))
        automationSettings.batteryPreconditioningThresholdC = clamped
        persistAutomationSettingsIfNeeded()
        triggerSelectionHaptic()
    }

    public func setAutomationNotificationsEnabled(_ enabled: Bool) {
        automationSettings.notificationsEnabled = enabled
        persistAutomationSettingsIfNeeded()
        triggerSelectionHaptic()
        if enabled {
            Task { await AutomationNotifier.shared.requestAuthorizationIfNeeded() }
        }
    }

    public func toggleBatteryPreconditioning() {
        let nextActive = !state.isBatteryPreconditioningActive
        triggerMediumHaptic()

        dispatch(
            .setBatteryPreconditioning(nextActive),
            optimisticToast: nextActive ? "Battery Preconditioning On" : "Battery Preconditioning Off"
        ) { state in
            state.isBatteryPreconditioningActive = nextActive
        }
    }

    private func persistAutomationSettingsIfNeeded() {
        guard canPersistDefaults else { return }
        automationSettings.save(to: userDefaults)
    }

    private func reloadSentryLockEpisodeForActiveVIN() {
        if canPersistDefaults {
            sentryLockEpisode = SentryLockEpisode.load(forVIN: activeVIN, from: userDefaults)
        } else {
            sentryLockEpisode = nil
        }
    }

    private func persistSentryLockEpisodeIfNeeded(_ episode: SentryLockEpisode?, forVIN vin: String? = nil) {
        let targetVIN = vin ?? activeVIN
        if targetVIN.caseInsensitiveCompare(activeVIN) == .orderedSame {
            sentryLockEpisode = episode
        }
        guard canPersistDefaults else { return }
        SentryLockEpisode.save(episode, forVIN: targetVIN, to: userDefaults)
    }

    private func hasRecentFreshTelemetry(for snapshot: VehicleState, now: Date = Date()) -> Bool {
        guard snapshot.isFreshTelemetry else { return false }
        if injectedClient != nil || connectionProfile.mode == .demo {
            return true
        }
        guard let syncedAt = lastSyncedAt else { return false }
        return abs(now.timeIntervalSince(syncedAt)) <= Self.telemetryFreshnessMaxAgeSeconds
    }

    private func applyPendingTargetTempIfNeeded(to incoming: inout VehicleState) {
        if incoming.isClimateActive {
            pendingOffStateTargetTempC = nil
        } else if let pending = pendingOffStateTargetTempC {
            incoming.driverTempC = pending
            incoming.passengerTempC = pending
            incoming.rearTempC = pending
        }
    }

    private func buildClimateNotificationLines(for snapshot: VehicleState, targetTempC: Double) -> [String] {
        var enabledItems: [String] = ["Cabin Climate (\(String(format: "%.1f", targetTempC))°C)"]
        if snapshot.isBatteryPreconditioningActive {
            let thresholdInt = Int(automationSettings.batteryPreconditioningThresholdC.rounded())
            let outsideFormatted = String(format: "%.1f", snapshot.exteriorTempC)
            enabledItems.append("Battery Preconditioning (Outside \(outsideFormatted)°C < \(thresholdInt)°C)")
        }
        if snapshot.isDefrostActive {
            enabledItems.append("Front & Mirror Defrost")
        }
        if snapshot.steeringWheelHeatLevel > 0 {
            enabledItems.append("Steering Wheel Heat (L\(snapshot.steeringWheelHeatLevel))")
        }
        for zone in SeatZone.allCases {
            let comfort = snapshot.seatComfort(for: zone)
            if comfort != .off {
                enabledItems.append("\(zone.displayName) (\(comfort.displayLabel))")
            }
        }
        return enabledItems
    }

    private func postClimateNotificationIfAuthorized(for snapshot: VehicleState, targetTempC: Double) async {
        guard automationSettings.notificationsEnabled, snapshot.isClimateActive else { return }
        guard await AutomationNotifier.shared.requestAuthorizationIfNeeded() else { return }
        let lines = buildClimateNotificationLines(for: snapshot, targetTempC: targetTempC)
        AutomationNotifier.shared.post(
            title: snapshot.isBatteryPreconditioningActive
                ? "Climate & Battery Preconditioning On"
                : "Zeekr 7X Climate Enabled",
            lines: lines,
            identifier: "zeekr7x.climate.\(UUID().uuidString)"
        )
    }

    private func postAutoSentryNotificationIfAuthorized(locality: String) async {
        guard automationSettings.notificationsEnabled else { return }
        guard await AutomationNotifier.shared.requestAuthorizationIfNeeded() else { return }
        AutomationNotifier.shared.post(
            title: "Sentry Mode Auto-Armed",
            lines: [
                "Sentry Mode: Armed (360° Active)",
                "Vehicle: Parked & Locked",
                "Location: \(locality) (outside trusted zones)"
            ],
            identifier: "zeekr7x.sentry.\(UUID().uuidString)"
        )
    }

    private static func shouldSerializeDomain(_ domain: CommandDomain) -> Bool {
        switch domain {
        case .batteryPreconditioning, .travelPlan:
            return true
        default:
            return false
        }
    }

    @discardableResult
    private func enqueueDomainOperation(
        for domain: CommandDomain,
        operation: @escaping @MainActor () async -> Void
    ) -> Task<Void, Never> {
        let previous = domainOperationTail[domain]
        let task = Task { @MainActor in
            await previous?.value
            await operation()
        }
        domainOperationTail[domain] = task
        return task
    }

    private func handleClimateStarted(
        resultState: VehicleState,
        targetTempC: Double,
        startToken: UInt64,
        climateDomainToken: UInt64,
        sequenceToken: UInt64,
        initialBatteryToken: UInt64,
        animation: Animation
    ) async {
        guard climateStartSequence == startToken else { return }
        pendingOffStateTargetTempC = nil

        let targetVIN = activeVIN
        let isAsyncCloudCar = (injectedClient == nil && connectionProfile.mode == .liveEU)
        var evaluationState = resultState
        let hasFresh: Bool

        if isAsyncCloudCar {
            pendingClimateNotificationTargetTempC = targetTempC
            if automationSettings.autoBatteryPreconditioningEnabled {
                if hasRecentFreshTelemetry(for: resultState) && resultState.hasConfirmedExteriorTemp {
                    hasFresh = true
                } else {
                    let fetched = try? await fetchCurrentVehicleStatus(forceFresh: true)
                    guard climateStartSequence == startToken else { return }
                    if let fetched {
                        evaluationState = fetched
                        hasFresh = fetched.isFreshTelemetry
                    } else {
                        hasFresh = false
                    }
                }
            } else {
                hasFresh = false
            }
        } else {
            hasFresh = hasRecentFreshTelemetry(for: resultState)
        }

        let shouldPreheat = VehicleAutomationPolicy.shouldAutoPreconditionBattery(
            state: evaluationState,
            settings: automationSettings,
            hasFreshTelemetry: hasFresh
        )

        let batteryDomain: CommandDomain = .batteryPreconditioning
        let batteryNotSuperseded = (domainCommandSequences[batteryDomain] ?? 0) == initialBatteryToken
        var startedBatteryToken: UInt64?

        if isAsyncCloudCar {
            if shouldPreheat && batteryNotSuperseded {
                let batteryToken = (domainCommandSequences[batteryDomain] ?? 0) &+ 1
                domainCommandSequences[batteryDomain] = batteryToken
                startedBatteryToken = batteryToken
                inFlightDomains.insert(batteryDomain)
                pendingAutoBatteryPreconditioning = true
                state.isBatteryPreconditioningActive = true
                let batTask = enqueueDomainOperation(for: batteryDomain) { [weak self] in
                    guard let self else { return }
                    defer {
                        if self.domainCommandSequences[batteryDomain] == batteryToken {
                            self.inFlightDomains.remove(batteryDomain)
                        }
                    }
                    guard self.climateStartSequence == startToken,
                          self.domainCommandSequences[batteryDomain] == batteryToken
                    else {
                        return
                    }
                    do {
                        _ = try await self.activeClient.sendCommand(.setBatteryPreconditioning(true), vin: targetVIN)
                        guard self.climateStartSequence == startToken,
                              self.domainCommandSequences[batteryDomain] == batteryToken
                        else {
                            return
                        }
                        self.showToast("Climate + Battery Preconditioning On")
                    } catch {
                        guard self.domainCommandSequences[batteryDomain] == batteryToken else { return }
                        self.pendingAutoBatteryPreconditioning = false
                        self.state.isBatteryPreconditioningActive = false
                        self.lastConnectionError = error.localizedDescription
                    }
                }
                await batTask.value
            }
            guard climateStartSequence == startToken else { return }
            scheduleClimateChainReconciliation(
                targetTempC: targetTempC,
                startToken: startToken,
                climateDomainToken: climateDomainToken,
                batteryDomainToken: startedBatteryToken,
                sequenceToken: sequenceToken,
                targetVIN: targetVIN,
                animation: animation
            )
            return
        }

        var confirmedState = resultState
        if shouldPreheat && batteryNotSuperseded {
            let batteryToken = (domainCommandSequences[batteryDomain] ?? 0) &+ 1
            domainCommandSequences[batteryDomain] = batteryToken
            inFlightDomains.insert(batteryDomain)
            state.isBatteryPreconditioningActive = true
            let batTask = enqueueDomainOperation(for: batteryDomain) { [weak self] in
                guard let self else { return }
                defer {
                    if self.domainCommandSequences[batteryDomain] == batteryToken {
                        self.inFlightDomains.remove(batteryDomain)
                    }
                }
                guard self.climateStartSequence == startToken,
                      self.domainCommandSequences[batteryDomain] == batteryToken
                else {
                    confirmedState = self.state
                    return
                }
                do {
                    let batResult = try await self.activeClient.sendCommand(.setBatteryPreconditioning(true), vin: targetVIN)
                    guard self.climateStartSequence == startToken else { return }
                    if self.domainCommandSequences[batteryDomain] == batteryToken {
                        confirmedState = batResult.state
                        self.applyPendingTargetTempIfNeeded(to: &confirmedState)
                        self.state.isBatteryPreconditioningActive = confirmedState.isBatteryPreconditioningActive
                        if confirmedState.isBatteryPreconditioningActive {
                            self.showToast("Climate + Battery Preconditioning On")
                        }
                    } else {
                        confirmedState = self.state
                    }
                } catch {
                    guard self.domainCommandSequences[batteryDomain] == batteryToken else {
                        confirmedState = self.state
                        return
                    }
                    self.pendingAutoBatteryPreconditioning = false
                    self.state.isBatteryPreconditioningActive = false
                    confirmedState = self.state
                    if self.connectionProfile.mode == .liveEU {
                        self.lastConnectionError = error.localizedDescription
                    }
                }
            }
            await batTask.value
        } else if shouldPreheat && !batteryNotSuperseded {
            confirmedState = state
        }

        guard climateStartSequence == startToken else { return }
        await postClimateNotificationIfAuthorized(for: confirmedState, targetTempC: targetTempC)
    }

    private func recordManualSentryDisarmEpisodeIfNeeded(for snapshot: VehicleState, vin: String) {
        guard !snapshot.isSentryArmed,
              snapshot.isLocked,
              snapshot.hasConfirmedLockStatus,
              snapshot.hasConfirmedLocation,
              VehicleAutomationPolicy.isValidCoordinate(
                  latitude: snapshot.location.latitude,
                  longitude: snapshot.location.longitude
              )
        else {
            return
        }
        let episode = SentryLockEpisode(
            latitude: snapshot.location.latitude,
            longitude: snapshot.location.longitude,
            odometerKm: snapshot.odometerKm
        )
        persistSentryLockEpisodeIfNeeded(episode, forVIN: vin)
    }

    private func evaluateAutoSentryIfNeeded(for latest: VehicleState, hasFreshTelemetry: Bool) {
        if latest.hasConfirmedLockStatus && !latest.isLocked {
            if sentryLockEpisode != nil {
                persistSentryLockEpisodeIfNeeded(nil)
            }
            return
        }
        guard !isAutoArmingSentry else { return }

        let targetVIN = activeVIN
        let decision = VehicleAutomationPolicy.evaluateAutoSentry(
            state: latest,
            settings: automationSettings,
            previousEpisode: sentryLockEpisode,
            hasFreshTelemetry: hasFreshTelemetry
        )

        if decision.consumesEpisode && decision != .arm {
            let episode = SentryLockEpisode(
                latitude: latest.location.latitude,
                longitude: latest.location.longitude,
                odometerKm: latest.odometerKm
            )
            persistSentryLockEpisodeIfNeeded(episode, forVIN: targetVIN)
        }

        guard decision == .arm else { return }

        isAutoArmingSentry = true
        state.isSentryArmed = true

        let isAsyncCloudCar = (injectedClient == nil && connectionProfile.mode == .liveEU)
        let locality = latest.location.locality
        let notify = automationSettings.notificationsEnabled
        let sentryToken = domainCommandSequences[.sentry] ?? 0
        let lockToken = domainCommandSequences[.lock] ?? 0
        let seqBefore = commandSequence

        Task { [weak self] in
            guard let self else { return }
            defer { self.isAutoArmingSentry = false }
            do {
                let result = try await self.activeClient.sendCommand(.setSentry(armed: true), vin: targetVIN)
                guard self.activeVIN == targetVIN,
                      (self.domainCommandSequences[.sentry] ?? 0) == sentryToken,
                      (self.domainCommandSequences[.lock] ?? 0) == lockToken,
                      self.state.isLocked
                else {
                    return
                }
                if !isAsyncCloudCar {
                    guard result.state.isSentryArmed else {
                        self.state.isSentryArmed = false
                        return
                    }
                    var confirmed = result.state
                    self.applyPendingTargetTempIfNeeded(to: &confirmed)
                    if self.commandSequence == seqBefore {
                        self.state = confirmed
                    } else {
                        self.state.isSentryArmed = confirmed.isSentryArmed
                    }
                    self.persistSentryLockEpisodeIfNeeded(
                        SentryLockEpisode(
                            latitude: confirmed.location.latitude,
                            longitude: confirmed.location.longitude,
                            odometerKm: confirmed.odometerKm
                        ),
                        forVIN: targetVIN
                    )
                    self.showToast("Sentry Mode Auto-Armed")
                    if notify {
                        let resolvedLocality = await self.resolveNotificationLocality(for: confirmed, fallback: locality)
                        await self.postAutoSentryNotificationIfAuthorized(locality: resolvedLocality)
                    }
                    return
                }

                let delaysSeconds: [UInt64] = [3, 6, 10]
                for (index, delaySeconds) in delaysSeconds.enumerated() {
                    try? await Task.sleep(nanoseconds: delaySeconds * 1_000_000_000)
                    guard !Task.isCancelled,
                          self.activeVIN == targetVIN,
                          (self.domainCommandSequences[.sentry] ?? 0) == sentryToken,
                          (self.domainCommandSequences[.lock] ?? 0) == lockToken,
                          self.state.isLocked
                    else {
                        return
                    }

                    guard let polledRaw = try? await self.fetchCurrentVehicleStatus(forceFresh: true) else {
                        continue
                    }
                    guard self.activeVIN == targetVIN,
                          (self.domainCommandSequences[.sentry] ?? 0) == sentryToken,
                          (self.domainCommandSequences[.lock] ?? 0) == lockToken
                    else {
                        return
                    }
                    if polledRaw.hasConfirmedLockStatus && !polledRaw.isLocked {
                        self.state.isSentryArmed = false
                        self.persistSentryLockEpisodeIfNeeded(nil, forVIN: targetVIN)
                        return
                    }
                    var polled = polledRaw
                    self.applyCachedLocalityAndResolveIfNeeded(to: &polled)
                    self.applyPendingTargetTempIfNeeded(to: &polled)

                    if polled.isSentryArmed {
                        if self.commandSequence == seqBefore {
                            self.state = polled
                            self.lastSyncedAt = Date()
                            self.lastConnectionError = nil
                        } else {
                            self.state.isSentryArmed = true
                        }
                        self.persistSentryLockEpisodeIfNeeded(
                            SentryLockEpisode(
                                latitude: polled.location.latitude,
                                longitude: polled.location.longitude,
                                odometerKm: polled.odometerKm
                            ),
                            forVIN: targetVIN
                        )
                        self.showToast("Sentry Mode Auto-Armed")
                        if notify {
                            let resolvedLocality = await self.resolveNotificationLocality(for: polled, fallback: locality)
                            await self.postAutoSentryNotificationIfAuthorized(locality: resolvedLocality)
                        }
                        return
                    }

                    if index == delaysSeconds.count - 1 {
                        if self.commandSequence == seqBefore {
                            self.state = polled
                            self.lastSyncedAt = Date()
                        } else {
                            self.state.isSentryArmed = polled.isSentryArmed
                        }
                        return
                    }
                }

                self.state.isSentryArmed = false
            } catch {
                guard self.activeVIN == targetVIN,
                      (self.domainCommandSequences[.sentry] ?? 0) == sentryToken
                else {
                    return
                }
                self.state.isSentryArmed = false
                if self.connectionProfile.mode == .liveEU {
                    self.lastConnectionError = error.localizedDescription
                }
            }
        }
    }

    private func resolveNotificationLocality(for snapshot: VehicleState, fallback: String) async -> String {
        let key = VehicleLocationResolver.coordinateCacheKey(
            latitude: snapshot.location.latitude,
            longitude: snapshot.location.longitude
        )
        if let cached = resolvedLocalityCache[key], !cached.isEmpty {
            return cached
        }
        if injectedClient == nil,
           connectionProfile.mode == .liveEU,
           let geocoded = await VehicleLocationResolver.reverseGeocode(
               latitude: snapshot.location.latitude,
               longitude: snapshot.location.longitude
           ),
           !geocoded.isEmpty {
            resolvedLocalityCache[key] = geocoded
            return geocoded
        }
        if !snapshot.location.locality.isEmpty {
            return snapshot.location.locality
        }
        if !fallback.isEmpty {
            return fallback
        }
        return snapshot.location.formattedCoordinates
    }

    // MARK: - Climate & Cabin Comfort

    public func toggleClimate() {
        let nextActive = !state.isClimateActive
        let baseTemp = pendingOffStateTargetTempC ?? state.driverTempC
        let targetTemp = min(28.0, max(16.0, (baseTemp * 2.0).rounded() / 2.0))
        triggerMediumHaptic()
        focusCameraAngle(.front34)

        climateStartSequence &+= 1
        let startToken = climateStartSequence
        let initialBatteryToken = domainCommandSequences[.batteryPreconditioning] ?? 0
        if !nextActive {
            climateReconciliationTask?.cancel()
            climateReconciliationTask = nil
            pendingAutoBatteryPreconditioning = false
            pendingClimateNotificationTargetTempC = nil
        }

        let command: VehicleCommand = nextActive
            ? .setTargetTemperature(celsius: targetTemp)
            : .setClimate(false)

        dispatch(
            command,
            optimisticToast: nextActive ? "Climate Preconditioning Active" : "Climate Off",
            usesCustomReconciliation: nextActive,
            optimisticMutation: { state in
                state.isClimateActive = nextActive
                if nextActive {
                    state.driverTempC = targetTemp
                    state.passengerTempC = targetTemp
                    state.rearTempC = targetTemp
                }
            },
            onAccepted: nextActive
                ? { [weak self] resultState, sequenceToken, domainToken in
                    await self?.handleClimateStarted(
                        resultState: resultState,
                        targetTempC: targetTemp,
                        startToken: startToken,
                        climateDomainToken: domainToken,
                        sequenceToken: sequenceToken,
                        initialBatteryToken: initialBatteryToken,
                        animation: NordicAnimation.nordicEase(duration: 0.3)
                    )
                }
                : nil
        )
    }

    public func adjustCabinTemperature(delta: Double) {
        let stepped = ((state.driverTempC + delta) * 2.0).rounded() / 2.0
        setCabinTemperature(celsius: stepped)
    }

    public func setCabinTemperature(celsius: Double) {
        let snapped = (celsius * 2.0).rounded() / 2.0
        let clamped = min(28.0, max(16.0, snapped))
        let formatted = String(format: "%.1f", clamped)

        triggerSelectionHaptic()

        guard state.isClimateActive else {
            pendingOffStateTargetTempC = clamped
            withAnimation(NordicAnimation.nordicEase(duration: 0.2)) {
                state.driverTempC = clamped
                state.passengerTempC = clamped
                state.rearTempC = clamped
            }
            showToast("Cabin Target \(formatted)°C")
            return
        }

        pendingOffStateTargetTempC = nil
        dispatch(
            .setTargetTemperature(celsius: clamped),
            optimisticToast: "Cabin Target \(formatted)°C"
        ) { state in
            state.driverTempC = clamped
            state.passengerTempC = clamped
            state.rearTempC = clamped
        }
    }

    /// Activates winter comfort preset (Climate On + Steering Wheel L2 + Driver & Passenger Heat L2).
    public func activateWarmAll() {
        triggerMediumHaptic()
        if !state.isClimateActive {
            toggleClimate()
        }
        setSteeringWheelHeat(level: 2)
        setSeatComfort(zone: .driver, state: .heating(level: 2))
        setSeatComfort(zone: .passenger, state: .heating(level: 2))
    }

    /// Turns off any currently active seat heating/ventilation and steering wheel heating.
    public func clearAllSeatComfort() {
        triggerLightHaptic()
        if state.steeringWheelHeatLevel > 0 {
            setSteeringWheelHeat(level: 0)
        }
        for zone in SeatZone.allCases where state.seatComfort(for: zone) != .off {
            setSeatComfort(zone: zone, state: .off)
        }
    }

    public func setSeatComfort(zone: SeatZone, state target: SeatComfortState) {
        let normalized: SeatComfortState
        if !zone.supportsVentilation && target.isVentilating {
            normalized = .off
        } else {
            normalized = target
        }

        triggerSelectionHaptic()

        dispatch(
            .setSeatComfort(zone: zone, state: normalized),
            optimisticToast: "\(zone.displayName): \(normalized.displayLabel)"
        ) { state in
            state.setSeatComfort(normalized, for: zone)
        }
    }

    public func setSteeringWheelHeat(level: Int) {
        let clamped = min(3, max(0, level))
        triggerSelectionHaptic()

        dispatch(
            .setSteeringWheelHeat(level: clamped),
            optimisticToast: clamped > 0
                ? "Steering Wheel Heat · Level \(clamped)"
                : "Steering Wheel Heater Off"
        ) { state in
            state.steeringWheelHeatLevel = clamped
        }
    }

    public func toggleSteeringWheelHeat() {
        let nextLevel = state.steeringWheelHeatLevel > 0 ? 0 : 2
        setSteeringWheelHeat(level: nextLevel)
    }

    public func toggleDefrost() {
        let next = !state.isDefrostActive
        triggerLightHaptic()

        dispatch(
            .setDefrost(next),
            optimisticToast: next ? "Front & Mirror Defrost Active" : "Front & Mirror Defrost Off"
        ) { state in
            state.isDefrostActive = next
        }
    }

    // MARK: - Closures, Windows & Exterior

    public func toggleFrunk() {
        setFrunk(open: !state.isFrunkOpen)
    }

    public func setFrunk(open nextOpen: Bool) {
        guard state.isFrunkOpen != nextOpen else { return }
        let transition = VehicleStateMachine.transition(
            from: state,
            currentAngle: cameraAngle,
            event: .userAction(.setFrunk(open: nextOpen))
        )
        triggerMediumHaptic()
        focusCameraAngle(transition.nextCameraAngle)

        dispatch(
            .setFrunk(open: nextOpen),
            optimisticToast: transition.optimisticToast ?? (nextOpen ? "42 L Frunk Unlatched" : "Frunk Closed")
        ) { state in
            state.isFrunkOpen = transition.nextState.isFrunkOpen
        }
    }

    public func toggleTailgate() {
        setTailgate(open: !state.isTailgateOpen)
    }

    public func setTailgate(open nextOpen: Bool) {
        guard state.isTailgateOpen != nextOpen else { return }
        let transition = VehicleStateMachine.transition(
            from: state,
            currentAngle: cameraAngle,
            event: .userAction(.setTailgate(open: nextOpen))
        )
        triggerMediumHaptic()
        focusCameraAngle(transition.nextCameraAngle)

        dispatch(
            .setTailgate(open: nextOpen),
            optimisticToast: transition.optimisticToast ?? (nextOpen ? "539 L Power Tailgate Opening" : "Tailgate Closing")
        ) { state in
            state.isTailgateOpen = transition.nextState.isTailgateOpen
        }
    }

    public func toggleWindowsVented() {
        let nextVented = !state.isWindowsVented
        let transition = VehicleStateMachine.transition(
            from: state,
            currentAngle: cameraAngle,
            event: .userAction(.setWindowsVented(nextVented))
        )
        triggerLightHaptic()
        focusCameraAngle(transition.nextCameraAngle)

        dispatch(
            .setWindowsVented(nextVented),
            optimisticToast: transition.optimisticToast ?? (nextVented ? "Windows Vented 15%" : "All Windows Closed")
        ) { state in
            state.isWindowsVented = transition.nextState.isWindowsVented
        }
    }

    public func togglePanoramicSunshade() {
        let nextClosed = !state.isPanoramicSunshadeClosed
        let transition = VehicleStateMachine.transition(
            from: state,
            currentAngle: cameraAngle,
            event: .userAction(.setPanoramicSunshade(closed: nextClosed))
        )
        triggerLightHaptic()
        focusCameraAngle(transition.nextCameraAngle)

        dispatch(
            .setPanoramicSunshade(closed: nextClosed),
            optimisticToast: transition.optimisticToast ?? (nextClosed ? "Panoramic Sunshade Closing" : "Panoramic Sunshade Opening")
        ) { state in
            state.isPanoramicSunshadeClosed = transition.nextState.isPanoramicSunshadeClosed
        }
    }

    // MARK: - 800V Charging & Energy

    public func toggleChargePort() {
        let nextOpen = !state.isChargePortOpen
        let transition = VehicleStateMachine.transition(
            from: state,
            currentAngle: cameraAngle,
            event: .userAction(.setChargePort(open: nextOpen))
        )
        guard transition.accepted else {
            triggerLightHaptic()
            if let message = transition.rejectionMessage { showToast(message) }
            return
        }
        triggerLightHaptic()
        focusCameraAngle(transition.nextCameraAngle)

        dispatch(
            .setChargePort(open: nextOpen),
            optimisticToast: transition.optimisticToast ?? (nextOpen ? "Charge Port Opened" : "Charge Port Closed")
        ) { state in
            state.isChargePortOpen = transition.nextState.isChargePortOpen
        }
    }

    public func toggleCharging() {
        setCharging(active: !state.isCharging)
    }

    public func setCharging(active nextActive: Bool) {
        guard state.isCharging != nextActive else { return }
        let transition = VehicleStateMachine.transition(
            from: state,
            currentAngle: cameraAngle,
            event: .userAction(.setCharging(active: nextActive))
        )
        triggerMediumHaptic()
        focusCameraAngle(transition.nextCameraAngle)

        dispatch(
            .setCharging(active: nextActive),
            optimisticToast: transition.optimisticToast ?? (nextActive ? "Starting Charge Session" : "Stopping Charge Session")
        ) { state in
            state.isCharging = transition.nextState.isCharging
            state.isPluggedIn = transition.nextState.isPluggedIn
            state.isChargePortOpen = transition.nextState.isChargePortOpen
            state.reportedChargePowerKW = transition.nextState.reportedChargePowerKW
            state.reportedChargeVoltageV = transition.nextState.reportedChargeVoltageV
            state.reportedMinutesToFull = transition.nextState.reportedMinutesToFull
        }
    }

    public func setChargeLimit(_ percent: Int) {
        let snapped = Int((Double(percent) / 5.0).rounded()) * 5
        let clamped = min(100, max(50, snapped))

        triggerSelectionHaptic()

        dispatch(
            .setChargeLimit(percent: clamped),
            optimisticToast: "Charge Limit Set to \(clamped)%"
        ) { state in
            state.chargeLimitPercent = clamped
        }
    }

    public func setChargingPlan(_ plan: ChargingSchedulePlan) {
        triggerSelectionHaptic()

        dispatch(
            .setChargingPlan(plan),
            optimisticToast: plan.isEnabled
                ? "Scheduled Charging: \(plan.windowSummary)"
                : "Scheduled Charging Off"
        ) { state in
            state.chargingPlan = plan
        }
    }

    public func setTravelPlan(_ plan: TravelSchedulePlan, syncedSignature: String? = nil) {
        triggerSelectionHaptic()

        if plan.isEnabled || (syncedSignature != nil && syncedSignature != "OFF") {
            hasPendingAppOwnedTravelPlan = true
        }

        dispatch(
            .setTravelPlan(plan),
            optimisticToast: plan.isEnabled
                ? "Scheduled Trip: \(plan.dayLabel) \(plan.departureTime)"
                : "Scheduled Trip Off",
            optimisticMutation: { state in
                state.travelPlan = plan
            },
            onAccepted: { [weak self] _, _, _ in
                guard let self else { return }
                if let signature = syncedSignature {
                    self.inMemoryLastSyncedCarTripSignature = signature
                    if self.canPersistDefaults {
                        self.userDefaults.set(signature, forKey: Self.lastSyncedCarTripSignatureKey)
                    }
                    self.hasPendingAppOwnedTravelPlan = (signature != "OFF")
                } else {
                    self.hasPendingAppOwnedTravelPlan = plan.isEnabled
                }
            }
        )
    }

    // MARK: - Unlimited Future Trip Queue + Rolling 7-Day Car Promotion

    public var hasPendingFutureTrips: Bool {
        let now = Date()
        let hasActiveTrips = futureTripsMasterEnabled
            && futureTrips.contains { $0.isEnabled && $0.hasAnyOption && !$0.isExpired(relativeTo: now) }
        let lastSignature = canPersistDefaults
            ? (userDefaults.string(forKey: Self.lastSyncedCarTripSignatureKey) ?? "")
            : (inMemoryLastSyncedCarTripSignature ?? "")
        let hasArmedPlan = (!lastSignature.isEmpty && lastSignature != "OFF") || hasPendingAppOwnedTravelPlan
        return hasActiveTrips || hasArmedPlan
    }

    public var nextUpcomingTrip: FutureTripSchedule? {
        let now = Date()
        return futureTrips
            .filter { $0.isEnabled && !$0.isExpired(relativeTo: now) }
            .sorted { $0.nextOccurrence(relativeTo: now) < $1.nextOccurrence(relativeTo: now) }
            .first
    }

    public func isTripArmedOnCar(_ trip: FutureTripSchedule, now: Date = Date()) -> Bool {
        TripOrchestrator.isTripArmedOnCar(
            trip,
            in: futureTrips,
            masterEnabled: futureTripsMasterEnabled,
            now: now
        )
    }

    public func addFutureTrip(
        departureDate: Date,
        batteryPreconditioning: Bool,
        acPreconditioning: Bool,
        steeringWheelHeating: Bool,
        repeatWeekly: Bool
    ) {
        let entry = FutureTripSchedule(
            departureDate: departureDate,
            isEnabled: true,
            batteryPreconditioning: batteryPreconditioning,
            acPreconditioning: acPreconditioning,
            steeringWheelHeating: steeringWheelHeating,
            repeatWeekly: repeatWeekly
        )
        futureTrips.append(entry)
        futureTrips.sort { $0.nextOccurrence() < $1.nextOccurrence() }
        persistFutureTrips()
        triggerSelectionHaptic()

        let didPush = pruneAndSyncFutureTrips(forcePush: entry.isWithinCarWindow())
        if !didPush {
            showToast("Trip Queued · \(entry.formattedDateLabel) \(entry.timeHHMM)")
        }
    }

    public func toggleFutureTrip(id: UUID) {
        guard let index = futureTrips.firstIndex(where: { $0.id == id }) else { return }
        futureTrips[index].isEnabled.toggle()
        persistFutureTrips()
        triggerSelectionHaptic()
        _ = pruneAndSyncFutureTrips(forcePush: true)
    }

    public func deleteFutureTrip(id: UUID) {
        futureTrips.removeAll { $0.id == id }
        persistFutureTrips()
        triggerLightHaptic()
        _ = pruneAndSyncFutureTrips(forcePush: true)
    }

    public func setFutureTripsMasterEnabled(_ enabled: Bool) {
        futureTripsMasterEnabled = enabled
        if canPersistDefaults {
            userDefaults.set(enabled, forKey: Self.futureTripsMasterKey)
        }
        triggerSelectionHaptic()
        _ = pruneAndSyncFutureTrips(forcePush: true)
    }

    @discardableResult
    public func pruneAndSyncFutureTrips(forcePush: Bool = false) -> Bool {
        let now = Date()
        let beforeCount = futureTrips.count
        futureTrips.removeAll { $0.isExpired(relativeTo: now) }
        futureTrips.sort { $0.nextOccurrence(relativeTo: now) < $1.nextOccurrence(relativeTo: now) }
        if futureTrips.count != beforeCount {
            persistFutureTrips()
        }

        let (plan, signature) = buildCarTravelPlanFromQueue(now: now)
        let lastSignature = canPersistDefaults
            ? userDefaults.string(forKey: Self.lastSyncedCarTripSignatureKey)
            : inMemoryLastSyncedCarTripSignature

        guard let plan else {
            return false
        }

        if forcePush || signature != lastSignature {
            setTravelPlan(plan, syncedSignature: signature)
            return true
        }
        return false
    }

    public func runBackgroundTripSync() async {
        await domainOperationTail[.travelPlan]?.value
        let now = Date()
        let beforeCount = futureTrips.count
        futureTrips.removeAll { $0.isExpired(relativeTo: now) }
        futureTrips.sort { $0.nextOccurrence(relativeTo: now) < $1.nextOccurrence(relativeTo: now) }
        if futureTrips.count != beforeCount {
            persistFutureTrips()
        }

        let (plan, signature) = buildCarTravelPlanFromQueue(now: now)
        let lastSignature = canPersistDefaults
            ? userDefaults.string(forKey: Self.lastSyncedCarTripSignatureKey)
            : inMemoryLastSyncedCarTripSignature
        guard let plan, signature != lastSignature else { return }

        if injectedClient == nil, connectionProfile.mode == .liveEU {
            if activeSession == nil || (activeSession?.isExpired ?? true) {
                guard connectionProfile.hasCredentials && connectionProfile.hasSigningKeys else { return }
                rebuildClients()
                guard let client = liveClient else { return }
                do {
                    let session = try await client.authenticate(credentials: normalizedCredentials())
                    try Task.checkCancellation()
                    activeSession = session
                    if canPersistKeychain {
                        try? keychain.saveSession(session)
                    }
                } catch is CancellationError {
                    return
                } catch {
                    return
                }
            }
        }

        guard !Task.isCancelled else { return }

        let isAsyncCloudCar = (injectedClient == nil && connectionProfile.mode == .liveEU)
        do {
            let result = try await activeClient.sendCommand(.setTravelPlan(plan), vin: activeVIN)
            if isAsyncCloudCar {
                state.travelPlan = plan
            } else {
                var updatedState = result.state
                applyPendingTargetTempIfNeeded(to: &updatedState)
                state = updatedState
            }
            inMemoryLastSyncedCarTripSignature = signature
            hasPendingAppOwnedTravelPlan = (signature != "OFF")
            if canPersistDefaults {
                userDefaults.set(signature, forKey: Self.lastSyncedCarTripSignatureKey)
            }
        } catch {
            // Leave signature unchanged so the next refresh or foreground pass retries automatically.
        }
    }

    private func buildCarTravelPlanFromQueue(now: Date = Date()) -> (plan: TravelSchedulePlan?, signature: String) {
        let lastSignature = canPersistDefaults
            ? (userDefaults.string(forKey: Self.lastSyncedCarTripSignatureKey) ?? "")
            : (inMemoryLastSyncedCarTripSignature ?? "")
        let hadArmedPlan = (!lastSignature.isEmpty && lastSignature != "OFF") || hasPendingAppOwnedTravelPlan
        return TripOrchestrator.buildCarTravelPlan(
            from: futureTrips,
            masterEnabled: futureTripsMasterEnabled,
            hadArmedPlan: hadArmedPlan,
            currentTravelPlan: state.travelPlan,
            now: now
        )
    }

    private func persistFutureTrips() {
        guard canPersistDefaults else { return }
        if let data = try? JSONEncoder().encode(futureTrips) {
            userDefaults.set(data, forKey: Self.futureTripsStorageKey)
        }
    }

    private static func loadAndPrunePersistedFutureTrips(from defaults: UserDefaults = .standard) -> [FutureTripSchedule] {
        guard let data = defaults.data(forKey: Self.futureTripsStorageKey),
              let decoded = try? JSONDecoder().decode([FutureTripSchedule].self, from: data)
        else {
            return []
        }
        let now = Date()
        let active = decoded
            .filter { !$0.isExpired(relativeTo: now) }
            .sorted { $0.nextOccurrence(relativeTo: now) < $1.nextOccurrence(relativeTo: now) }
        if active.count != decoded.count, let reencoded = try? JSONEncoder().encode(active) {
            defaults.set(reencoded, forKey: Self.futureTripsStorageKey)
        }
        return active
    }

    // MARK: - Command Dispatch Pipeline

    private func dispatch(
        _ command: VehicleCommand,
        animation: Animation = NordicAnimation.nordicEase(duration: 0.3),
        optimisticToast: String,
        usesCustomReconciliation: Bool = false,
        optimisticMutation: (inout VehicleState) -> Void,
        onAccepted: ((_ resultState: VehicleState, _ sequenceToken: UInt64, _ domainToken: UInt64) async -> Void)? = nil
    ) {
        let previousState = state
        commandSequence &+= 1
        let sequenceToken = commandSequence
        let domain = command.domain
        let domainToken = (domainCommandSequences[domain] ?? 0) &+ 1
        domainCommandSequences[domain] = domainToken
        inFlightDomains.insert(domain)

        postCommandSyncTask?.cancel()
        postCommandSyncTask = nil
        switch command {
        case .setClimate(false):
            climateReconciliationTask?.cancel()
            climateReconciliationTask = nil
            pendingAutoBatteryPreconditioning = false
            pendingClimateNotificationTargetTempC = nil
        case .setBatteryPreconditioning:
            pendingAutoBatteryPreconditioning = false
        default:
            break
        }

        withAnimation(animation) {
            optimisticMutation(&state)
        }
        showToast(optimisticToast)

        let targetVIN = activeVIN
        let isAsyncCloudCar = (injectedClient == nil && connectionProfile.mode == .liveEU)

        let work: @MainActor () async -> Void = { [weak self] in
            guard let self else { return }
            defer {
                if self.domainCommandSequences[domain] == domainToken {
                    self.inFlightDomains.remove(domain)
                }
            }
            if Self.shouldSerializeDomain(domain),
               self.domainCommandSequences[domain] != domainToken {
                return
            }
            do {
                let result: (state: VehicleState, receipt: CommandReceipt)
                do {
                    result = try await self.activeClient.sendCommand(command, vin: targetVIN)
                } catch ZeekrAPIError.sessionExpired where isAsyncCloudCar && self.connectionProfile.hasCredentials && self.connectionProfile.hasSigningKeys {
                    let refreshed = try await self.activeClient.authenticate(credentials: self.normalizedCredentials())
                    self.activeSession = refreshed
                    if self.canPersistKeychain {
                        try? self.keychain.saveSession(refreshed)
                    }
                    self.rebuildClients()
                    guard self.domainCommandSequences[domain] == domainToken else { return }
                    result = try await self.activeClient.sendCommand(command, vin: targetVIN)
                }
                self.lastConnectionError = nil

                let isLatestForDomain = (self.domainCommandSequences[domain] == domainToken)

                if isAsyncCloudCar {
                    guard isLatestForDomain else { return }
                    await onAccepted?(result.state, sequenceToken, domainToken)
                    if !usesCustomReconciliation {
                        guard self.commandSequence == sequenceToken else { return }
                        // Keep optimistic UI while the vehicle TCU wakes, executes, and pushes
                        // updated telemetry back to Zeekr EU cloud; reconcile on a short backoff.
                        self.schedulePostCommandReconciliation(
                            for: command,
                            targetVIN: targetVIN,
                            sequenceToken: sequenceToken,
                            animation: animation
                        )
                    }
                } else {
                    if self.commandSequence == sequenceToken {
                        var updatedState = result.state
                        self.applyPendingTargetTempIfNeeded(to: &updatedState)
                        withAnimation(animation) {
                            self.state = updatedState
                        }
                        self.lastSyncedAt = Date()
                        if !result.receipt.message.isEmpty && result.receipt.message != optimisticToast {
                            self.showToast(result.receipt.message)
                        }
                        if case .setSentry(armed: false) = command, !updatedState.isSentryArmed {
                            self.recordManualSentryDisarmEpisodeIfNeeded(for: updatedState, vin: targetVIN)
                        }
                        if command == .setLocked(true) || command == .setLocked(false) {
                            self.evaluateAutoSentryIfNeeded(for: updatedState, hasFreshTelemetry: updatedState.isFreshTelemetry)
                        }
                    } else if isLatestForDomain {
                        withAnimation(animation) {
                            Self.applyDomainState(domain, of: &self.state, from: result.state)
                        }
                        if case .setSentry(armed: false) = command, !result.state.isSentryArmed {
                            self.recordManualSentryDisarmEpisodeIfNeeded(for: self.state, vin: targetVIN)
                        }
                        if command == .setLocked(true) || command == .setLocked(false) {
                            self.evaluateAutoSentryIfNeeded(for: self.state, hasFreshTelemetry: result.state.isFreshTelemetry)
                        }
                    }
                    if isLatestForDomain {
                        await onAccepted?(result.state, sequenceToken, domainToken)
                    }
                }
            } catch {
                guard self.domainCommandSequences[domain] == domainToken else { return }
                if case .setTravelPlan(let plan) = command, plan.isEnabled {
                    self.hasPendingAppOwnedTravelPlan = false
                }
                withAnimation(animation) {
                    Self.applyDomainState(domain, of: &self.state, from: previousState)
                }
                switch self.connectionProfile.mode {
                case .liveEU:
                    self.lastConnectionError = error.localizedDescription
                    self.showToast("EU Command Failed · Rolled Back")
                case .demo:
                    self.showToast("Command Failed · Try Again")
                }
            }
        }

        if Self.shouldSerializeDomain(domain) {
            enqueueDomainOperation(for: domain, operation: work)
        } else {
            Task { @MainActor in
                await work()
            }
        }
    }

    private static func applyDomainState(_ domain: CommandDomain, of state: inout VehicleState, from source: VehicleState) {
        switch domain {
        case .lock:
            state.isLocked = source.isLocked
            state.hasConfirmedLockStatus = source.hasConfirmedLockStatus
        case .climate:
            state.isClimateActive = source.isClimateActive
            state.driverTempC = source.driverTempC
            state.passengerTempC = source.passengerTempC
            state.rearTempC = source.rearTempC
        case .seatComfort(let zone):
            state.setSeatComfort(source.seatComfort(for: zone), for: zone)
        case .steeringWheelHeat:
            state.steeringWheelHeatLevel = source.steeringWheelHeatLevel
        case .defrost:
            state.isDefrostActive = source.isDefrostActive
        case .batteryPreconditioning:
            state.isBatteryPreconditioningActive = source.isBatteryPreconditioningActive
        case .panoramicSunshade:
            state.isPanoramicSunshadeClosed = source.isPanoramicSunshadeClosed
        case .frunk:
            state.isFrunkOpen = source.isFrunkOpen
        case .tailgate:
            state.isTailgateOpen = source.isTailgateOpen
        case .chargePort:
            state.isChargePortOpen = source.isChargePortOpen
        case .charging:
            state.isCharging = source.isCharging
            state.isPluggedIn = source.isPluggedIn
            state.isChargePortOpen = source.isChargePortOpen
            state.reportedChargePowerKW = source.reportedChargePowerKW
            state.reportedChargeVoltageV = source.reportedChargeVoltageV
            state.reportedMinutesToFull = source.reportedMinutesToFull
        case .chargeLimit:
            state.chargeLimitPercent = source.chargeLimitPercent
        case .chargingPlan:
            state.chargingPlan = source.chargingPlan
        case .travelPlan:
            state.travelPlan = source.travelPlan
        case .windows:
            state.isWindowsVented = source.isWindowsVented
        case .lighting:
            break
        case .sentry:
            state.isSentryArmed = source.isSentryArmed
        }
    }

    /// Polls live vehicle telemetry independently for a climate + optional auto-battery chain
    /// so concurrent seat/wheel commands (e.g. Warm All) cannot drop reconciliation or notifications.
    private func scheduleClimateChainReconciliation(
        targetTempC: Double,
        startToken: UInt64,
        climateDomainToken: UInt64,
        batteryDomainToken: UInt64?,
        sequenceToken: UInt64,
        targetVIN: String,
        animation: Animation
    ) {
        climateReconciliationTask?.cancel()
        let delays = reconciliationDelaysNanosecondsOverride ?? [3_000_000_000, 6_000_000_000, 10_000_000_000]

        climateReconciliationTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.climateStartSequence == startToken {
                    self.climateReconciliationTask = nil
                }
            }
            for (index, delayNs) in delays.enumerated() {
                try? await Task.sleep(nanoseconds: delayNs)
                guard !Task.isCancelled, self.climateStartSequence == startToken else { return }

                let isFinalAttempt = (index == delays.count - 1)
                self.activeSyncCount += 1
                let fetched: VehicleState?
                do {
                    fetched = try await self.fetchCurrentVehicleStatus(forceFresh: true)
                } catch {
                    fetched = nil
                }
                self.activeSyncCount = max(0, self.activeSyncCount - 1)
                self.runPendingFreshAutoSentryRefreshIfNeeded()

                guard !Task.isCancelled, self.climateStartSequence == startToken else { return }
                guard let latest = fetched else {
                    if isFinalAttempt {
                        if let batteryDomainToken,
                           self.domainCommandSequences[.batteryPreconditioning] == batteryDomainToken {
                            self.pendingAutoBatteryPreconditioning = false
                        }
                        return
                    }
                    continue
                }

                let climateOwned = (self.domainCommandSequences[.climate] == climateDomainToken)
                let batteryMatchesToken = batteryDomainToken.map {
                    self.domainCommandSequences[.batteryPreconditioning] == $0
                } ?? false
                let batteryOwned = batteryMatchesToken && self.pendingAutoBatteryPreconditioning
                let climateConverged = !climateOwned || (latest.isClimateActive && abs(latest.driverTempC - targetTempC) < 0.6)
                let batteryConverged = !batteryOwned || latest.isBatteryPreconditioningActive
                let converged = climateConverged && batteryConverged

                if converged || isFinalAttempt {
                    if batteryMatchesToken {
                        self.pendingAutoBatteryPreconditioning = false
                    }
                    var resolvedLatest = latest
                    self.applyCachedLocalityAndResolveIfNeeded(to: &resolvedLatest)
                    self.applyPendingTargetTempIfNeeded(to: &resolvedLatest)

                    let noConcurrentCommands = (self.commandSequence == sequenceToken)
                    if noConcurrentCommands {
                        let previous = self.state
                        withAnimation(animation) {
                            self.state = resolvedLatest
                            self.syncCameraAngleIfNeeded(for: resolvedLatest, previous: previous)
                        }
                        self.lastSyncedAt = Date()
                        self.lastConnectionError = nil
                        if converged {
                            self.showToast("Synced with Zeekr 7X")
                        }
                    } else {
                        withAnimation(animation) {
                            if climateOwned {
                                Self.applyDomainState(.climate, of: &self.state, from: resolvedLatest)
                            }
                            if batteryMatchesToken {
                                Self.applyDomainState(.batteryPreconditioning, of: &self.state, from: resolvedLatest)
                            }
                        }
                        self.lastSyncedAt = Date()
                    }

                    if let notifyTemp = self.pendingClimateNotificationTargetTempC {
                        self.pendingClimateNotificationTargetTempC = nil
                        let notifySnapshot = noConcurrentCommands ? resolvedLatest : self.state
                        await self.postClimateNotificationIfAuthorized(for: notifySnapshot, targetTempC: notifyTemp)
                    }
                    if noConcurrentCommands && self.activeVIN == targetVIN {
                        self.evaluateAutoSentryIfNeeded(for: resolvedLatest, hasFreshTelemetry: resolvedLatest.isFreshTelemetry)
                    }
                    return
                }
            }
        }
    }

    /// Polls live vehicle telemetry after an accepted cloud command using short backoff
    /// intervals (`3s -> 6s -> 10s`), stopping early as soon as the vehicle reports the
    /// expected post-command state, or reconciling to true vehicle state on the final attempt.
    private func schedulePostCommandReconciliation(
        for command: VehicleCommand,
        targetVIN: String,
        sequenceToken: UInt64,
        animation: Animation
    ) {
        postCommandSyncTask?.cancel()
        let defaultDelays: [UInt64]
        if Self.isOneShotCommand(command) {
            defaultDelays = [3_000_000_000]
        } else if case .setCharging = command {
            defaultDelays = [4_000_000_000, 8_000_000_000, 12_000_000_000, 16_000_000_000]
        } else {
            defaultDelays = [3_000_000_000, 6_000_000_000, 10_000_000_000]
        }
        let delays = reconciliationDelaysNanosecondsOverride ?? defaultDelays

        postCommandSyncTask = Task { [weak self] in
            guard let self else { return }
            for (index, delayNs) in delays.enumerated() {
                try? await Task.sleep(nanoseconds: delayNs)
                guard !Task.isCancelled, self.commandSequence == sequenceToken else { return }

                let isFinalAttempt = (index == delays.count - 1)
                self.activeSyncCount += 1
                let fetched: VehicleState?
                do {
                    fetched = try await self.fetchCurrentVehicleStatus(forceFresh: true)
                } catch {
                    fetched = nil
                }
                self.activeSyncCount = max(0, self.activeSyncCount - 1)
                self.runPendingFreshAutoSentryRefreshIfNeeded()

                guard !Task.isCancelled, self.commandSequence == sequenceToken else { return }
                guard let latest = fetched else {
                    if isFinalAttempt {
                        return
                    }
                    continue
                }

                let converged = Self.stateMatchesCommand(latest, command: command)
                if converged || isFinalAttempt {
                    var resolvedLatest = latest
                    self.applyCachedLocalityAndResolveIfNeeded(to: &resolvedLatest)
                    self.applyPendingTargetTempIfNeeded(to: &resolvedLatest)
                    if self.pendingClimateNotificationTargetTempC != nil {
                        Self.applyDomainState(.climate, of: &resolvedLatest, from: self.state)
                    }
                    if self.pendingAutoBatteryPreconditioning {
                        resolvedLatest.isBatteryPreconditioningActive = self.state.isBatteryPreconditioningActive
                    }
                    let previous = self.state
                    withAnimation(animation) {
                        self.state = resolvedLatest
                        self.syncCameraAngleIfNeeded(for: resolvedLatest, previous: previous)
                    }
                    self.lastSyncedAt = Date()
                    self.lastConnectionError = nil
                    if converged {
                        self.showToast("Synced with Zeekr 7X")
                    } else {
                        switch command {
                        case .setCharging(true):
                            self.showToast("Charging didn't start · Check charger or Diagnostics")
                        case .setCharging(false):
                            self.showToast("Charging still active · Pull to refresh")
                        case .setChargingPlan:
                            self.showToast("Car didn't confirm schedule · Wake car & retry")
                        default:
                            break
                        }
                    }
                    if case .setSentry(armed: false) = command, !resolvedLatest.isSentryArmed {
                        self.recordManualSentryDisarmEpisodeIfNeeded(for: resolvedLatest, vin: targetVIN)
                    }
                    self.evaluateAutoSentryIfNeeded(for: resolvedLatest, hasFreshTelemetry: resolvedLatest.isFreshTelemetry)
                    return
                }
            }
        }
    }

    private func focusCameraAngle(_ target: VehicleCameraAngle) {
        guard cameraAngle != target else { return }
        withAnimation(NordicAnimation.nordicEase(duration: 0.34)) {
            cameraAngle = target
        }
    }

    /// Chooses the single best studio angle to showcase the current live vehicle state.
    private static func bestCameraAngle(for state: VehicleState) -> VehicleCameraAngle {
        VehicleStateMachine.bestCameraAngle(for: state)
    }

    private func syncCameraAngleIfNeeded(for latest: VehicleState, previous: VehicleState) {
        let transition = VehicleStateMachine.transition(
            from: previous,
            currentAngle: cameraAngle,
            event: .telemetryReceived(latest),
            hasSyncedBefore: lastSyncedAt != nil
        )
        cameraAngle = transition.nextCameraAngle
    }

    private static func isOneShotCommand(_ command: VehicleCommand) -> Bool {
        switch command {
        case .flashMatrixLEDs:
            return true
        default:
            return false
        }
    }

    private static func stateMatchesCommand(_ state: VehicleState, command: VehicleCommand) -> Bool {
        switch command {
        case .setLocked(let locked):
            return state.isLocked == locked
        case .setClimate(let active):
            return state.isClimateActive == active
        case .setTargetTemperature(let celsius):
            return abs(state.driverTempC - celsius) < 0.6 && state.isClimateActive
        case .setSeatComfort(let zone, let target):
            return state.seatComfort(for: zone) == target
        case .setSteeringWheelHeat(let level):
            return level > 0 ? state.steeringWheelHeatLevel > 0 : state.steeringWheelHeatLevel == 0
        case .setDefrost(let active):
            return state.isDefrostActive == active
        case .setPanoramicSunshade(let closed):
            return state.isPanoramicSunshadeClosed == closed
        case .setFrunk(let open):
            return state.isFrunkOpen == open
        case .setTailgate(let open):
            return state.isTailgateOpen == open
        case .setChargePort(let open):
            return state.isChargePortOpen == open
        case .setCharging(let active):
            return state.isCharging == active
        case .setChargeLimit(let percent):
            return abs(state.chargeLimitPercent - percent) <= 1
        case .setChargingPlan(let plan):
            if plan.isEnabled {
                return state.chargingPlan.isEnabled
                    && state.chargingPlan.startTime == plan.startTime
                    && state.chargingPlan.endTime == plan.endTime
            }
            return !state.chargingPlan.isEnabled
        case .setTravelPlan(let plan):
            return state.travelPlan.isEnabled == plan.isEnabled
        case .setWindowsVented(let vented):
            return state.isWindowsVented == vented
        case .setSentry(let armed):
            return state.isSentryArmed == armed
        case .setBatteryPreconditioning(let active):
            return state.isBatteryPreconditioningActive == active
        case .flashMatrixLEDs:
            return true
        }
    }

    // MARK: - Tactile Haptics

    private func triggerLightHaptic() {
        #if canImport(UIKit)
        lightHapticGenerator.impactOccurred()
        #endif
    }

    private func triggerMediumHaptic() {
        #if canImport(UIKit)
        mediumHapticGenerator.impactOccurred()
        #endif
    }

    private func triggerSelectionHaptic() {
        #if canImport(UIKit)
        selectionHapticGenerator.selectionChanged()
        #endif
    }
}
