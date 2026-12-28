import Foundation
import Observation
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

// MARK: - Per-Endpoint Health Tracking

/// Tracks rolling health per normalized EU TSP endpoint so shared-account refusals
/// (e.g. `079001`) are distinguishable from "no data" in diagnostics.
public struct EndpointHealthRecord: Identifiable, Equatable, Sendable {
    public var id: String { path }
    public let path: String
    public var lastStatusCode: Int?
    public var lastTSPCode: String?
    public var lastSummary: String
    public var lastSuccessAt: Date?
    public var failingSince: Date?
    public var consecutiveFailures: Int

    public init(
        path: String,
        lastStatusCode: Int? = nil,
        lastTSPCode: String? = nil,
        lastSummary: String = "",
        lastSuccessAt: Date? = nil,
        failingSince: Date? = nil,
        consecutiveFailures: Int = 0
    ) {
        self.path = path
        self.lastStatusCode = lastStatusCode
        self.lastTSPCode = lastTSPCode
        self.lastSummary = lastSummary
        self.lastSuccessAt = lastSuccessAt
        self.failingSince = failingSince
        self.consecutiveFailures = consecutiveFailures
    }
}

// MARK: - Vehicle Store

@MainActor
@Observable
public final class VehicleStore {
    public private(set) var state: VehicleState
    public private(set) var themeMode: NordicThemeMode = .night
    public private(set) var hasManualThemeOverride: Bool = false
    public private(set) var systemColorScheme: ColorScheme = .dark
    public private(set) var cameraAngle: VehicleCameraAngle = .front34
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

    public func setCameraAngle(_ angle: VehicleCameraAngle) {
        let transition = VehicleStateMachine.transition(
            from: state,
            currentAngle: cameraAngle,
            event: .userSelectedCamera(angle)
        )
        cameraAngle = transition.nextCameraAngle
    }

    // MARK: - Cloud Connection State

    public private(set) var connectionProfile: ZeekrConnectionProfile
    public private(set) var activeSession: ZeekrSession?
    public private(set) var discoveredVehicles: [DiscoveredVehicle] = []
    public private(set) var diagnostics: [APIDiagnosticEntry] = []
    public private(set) var endpointHealth: [String: EndpointHealthRecord] = [:]
    public private(set) var lastConnectionError: String?
    public private(set) var isAuthenticating: Bool = false

    // MARK: - Future Trip Schedule Queue

    public private(set) var futureTrips: [FutureTripSchedule] = []
    public private(set) var futureTripsMasterEnabled: Bool = true
    public private(set) var lastConfirmedCarTripSyncAt: Date?

    // MARK: - Live Weather Atmosphere (Apple WeatherKit)

    public private(set) var liveWeather: VehicleWeatherSnapshot?
    public private(set) var weatherAttribution: WeatherAttributionInfo?
    public private(set) var isRefreshingWeather: Bool = false

    public var activeAtmosphereKind: VehicleAtmosphereKind {
        if let liveWeather {
            return liveWeather.conditionKind
        }
        return VehicleWeatherMapper.fallbackAtmosphereKind(
            for: VehicleStateMachine.atmosphereSeason(for: state)
        )
    }

    public var activeWeatherSymbolName: String {
        if let liveWeather {
            return liveWeather.symbolName
        }
        return VehicleStateMachine.atmosphereSeason(for: state).symbolName
    }

    public var activeWeatherSummaryLabel: String {
        let tempC = state.hasConfirmedExteriorTemp
            ? state.exteriorTempC
            : (liveWeather?.temperatureC ?? state.exteriorTempC)
        let tempText = "\(Int(tempC.rounded()))°C"
        if let liveWeather, !liveWeather.conditionDescription.isEmpty {
            return "\(tempText) \(liveWeather.conditionDescription)"
        }
        return tempText
    }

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
        if !trimmed.isEmpty {
            return trimmed
        }
        return connectionProfile.mode == .demo ? "LVYZEEKR7X26EU001" : ""
    }

    private var mockClient: MockZeekrAPIClient
    private var liveClient: ZeekrEUTSPClient?
    private var injectedClient: (any ZeekrAPIClientProtocol)?
    private let weatherProvider: (any VehicleWeatherProviding)?
    private let userDefaults: UserDefaults
    private let keychain: any ZeekrKeychainStoring
    private let deviceAuthGate: any DeviceAuthenticating
    private let usesCustomUserDefaults: Bool
    private let usesCustomKeychain: Bool
    private var toastDismissTask: Task<Void, Never>?
    private var signInTask: Task<Void, Never>?
    private var signInGeneration: UInt64 = 0
    private var refreshTask: Task<Void, Never>?
    private var refreshGeneration: UInt64 = 0
    private var autoSentryTask: Task<Void, Never>?
    private var postCommandSyncTask: Task<Void, Never>?
    private var sentryReconciliationTask: Task<Void, Never>?
    private var climateReconciliationTask: Task<Void, Never>?
    private var inFlightDispatchTasks: [UUID: Task<Void, Never>] = [:]
    private var domainOperationTail: [CommandDomain: Task<Void, Never>] = [:]
    private var inFlightReauthTask: Task<ZeekrSession, Error>?
    private var inFlightReauthToken: UInt64 = 0
    private var isAuthenticatingDeviceOwner: Bool = false
    private var diagnosticsClearedAt: Date?
    private var pendingTravelPlanResync: Bool = false
    private var hasPendingAppOwnedTravelPlan: Bool = false
    private var inMemoryLastSyncedCarTripSignature: String?
    private var didFailInitialProfileLoad: Bool = false
    internal var liveURLSessionOverride: URLSession?
    internal var reconciliationDelaysNanosecondsOverride: [UInt64]?
    private var geocodeTask: Task<Void, Never>?
    private var weatherTask: Task<Void, Never>?
    private var lastWeatherFailureAt: Date?
    private var trustedZoneGeocodeTask: Task<Void, Never>?
    private var trustedZoneAddressTasks: [UUID: Task<Void, Never>] = [:]
    private var resolvedLocalityCache: [String: String] = [:]
    private var vehicleContextEpoch: UInt64 = 0
    private var commandSequence: UInt64 = 0
    private var domainCommandSequences: [CommandDomain: UInt64] = [:]
    private var activeManualSyncCount: Int = 0 {
        didSet {
            isSyncing = (activeManualSyncCount + activeBackgroundPollCount) > 0
        }
    }
    private var activeBackgroundPollCount: Int = 0 {
        didSet {
            isSyncing = (activeManualSyncCount + activeBackgroundPollCount) > 0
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
    private static let maxLocalityCacheCount = 128
    private static let weatherFailureBackoffSeconds: TimeInterval = 5 * 60
    private static let persistedThemeKey = "zeekr7x.selectedThemeMode"
    private static let futureTripsStorageKey = "zeekr7x.futureTripSchedules"
    private static let futureTripsMasterKey = "zeekr7x.futureTripsMasterEnabled"
    private static let lastSyncedCarTripSignatureKey = "zeekr7x.lastSyncedCarTripSignature"
    private static let lastConfirmedCarTripSyncAtKey = "zeekr7x.lastConfirmedCarTripSyncAt"
    public static let telemetryFreshnessMaxAgeSeconds: TimeInterval = 10 * 60

    private var isAsyncCloudTransport: Bool {
        activeClient.executionMode == .asyncReconciled
    }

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
        keychain: any ZeekrKeychainStoring = ZeekrKeychainStore.shared,
        deviceAuthGate: any DeviceAuthenticating = LocalAuthenticationGate.shared,
        weatherProvider: (any VehicleWeatherProviding)? = nil
    ) {
        self.state = initialState
        self.mockClient = MockZeekrAPIClient(initialState: initialState)
        self.injectedClient = apiClient
        self.weatherProvider = weatherProvider ?? (apiClient == nil ? AppleWeatherKitProvider() : nil)
        self.userDefaults = userDefaults
        self.keychain = keychain
        self.deviceAuthGate = deviceAuthGate
        self.usesCustomUserDefaults = (userDefaults !== UserDefaults.standard)
        self.usesCustomKeychain = !(keychain is ZeekrKeychainStore) || (apiClient == nil)

        if apiClient == nil || usesCustomUserDefaults || usesCustomKeychain {
            #if canImport(UIKit)
            let detectedSystemScheme: ColorScheme?
            if apiClient == nil {
                let resolved = Self.currentNativeSystemColorScheme()
                    ?? (UITraitCollection.current.userInterfaceStyle == .light ? .light : .dark)
                self.systemColorScheme = resolved
                detectedSystemScheme = resolved
            } else {
                detectedSystemScheme = nil
            }
            #endif
            if let savedRaw = userDefaults.string(forKey: Self.persistedThemeKey),
               let savedTheme = NordicThemeMode(rawValue: savedRaw)
            {
                self.themeMode = savedTheme
                self.hasManualThemeOverride = true
            } else if apiClient == nil {
                #if canImport(UIKit)
                if let detectedSystemScheme {
                    self.themeMode = (detectedSystemScheme == .light) ? .frost : .night
                }
                #endif
            }

            if apiClient == nil || usesCustomKeychain {
                var initialError: String?
                switch keychain.loadProfileResult() {
                case .success(let maybeProfile):
                    var loadedProfile = maybeProfile ?? ZeekrConnectionProfile()
                    if !loadedProfile.hasSigningKeys,
                       let bundled = ZeekrSigningSecrets.loadDefaultDebugSecrets()
                    {
                        loadedProfile.appId = bundled.appId
                        loadedProfile.hmacAccessKey = bundled.hmacAccessKey
                        loadedProfile.hmacSecretKey = bundled.hmacSecretKey
                        loadedProfile.prodSecret = bundled.prodSecret
                        loadedProfile.passwordPublicKey = bundled.passwordPublicKey
                        loadedProfile.vinKey = bundled.vinKey
                        loadedProfile.vinIV = bundled.vinIV
                        try? keychain.saveProfile(loadedProfile)
                    }
                    self.connectionProfile = loadedProfile
                case .failure(let error):
                    // Never overwrite Keychain on transient read failure (e.g. locked device).
                    self.didFailInitialProfileLoad = true
                    self.connectionProfile = ZeekrConnectionProfile()
                    initialError = error.localizedDescription
                }
                switch keychain.loadSessionResult() {
                case .success(let loadedSession):
                    self.activeSession = loadedSession
                case .failure(let error):
                    self.activeSession = nil
                    if initialError == nil {
                        initialError = error.localizedDescription
                    }
                }
                if let initialError {
                    self.lastConnectionError = initialError
                }
            } else {
                self.connectionProfile = ZeekrConnectionProfile(mode: .demo)
                self.activeSession = nil
            }

            if apiClient != nil {
                self.isInitialLoading = false
            }

            self.futureTripsMasterEnabled = userDefaults.object(forKey: Self.futureTripsMasterKey) as? Bool ?? true
            self.futureTrips = Self.loadAndPrunePersistedFutureTrips(from: userDefaults)
            self.lastConfirmedCarTripSyncAt = Self.loadConfirmedCarTripSyncDate(from: userDefaults)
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

    // MARK: - Device Biometric / Passcode Security Gate

    public var isDeviceAuthAvailable: Bool {
        deviceAuthGate.canEvaluate()
    }

    public func requiresDeviceAuthForSensitiveActions() -> Bool {
        connectionProfile.mode == .liveEU && automationSettings.requireDeviceAuthForSensitiveActions
    }

    public func verifyDeviceAuthIfNeeded(reason: String) async -> Bool {
        guard requiresDeviceAuthForSensitiveActions() else { return true }
        guard !isAuthenticatingDeviceOwner else { return false }
        guard deviceAuthGate.canEvaluate() else {
            showToast("Set a Device Passcode or Disable Lock in Settings")
            return false
        }
        isAuthenticatingDeviceOwner = true
        defer { isAuthenticatingDeviceOwner = false }
        let approved = await deviceAuthGate.authenticate(reason: reason)
        if !approved {
            showToast("Authentication Cancelled")
        }
        return approved
    }

    @discardableResult
    public func performDeviceAuthenticatedAction(
        reason: String,
        action: @escaping @MainActor () -> Void
    ) -> Task<Void, Never> {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let approved = await self.verifyDeviceAuthIfNeeded(reason: reason)
            guard approved, !Task.isCancelled else { return }
            action()
        }
    }

    public func setRequireDeviceAuthForSensitiveActions(_ enabled: Bool) {
        automationSettings.requireDeviceAuthForSensitiveActions = enabled
        persistAutomationSettingsIfNeeded()
        triggerSelectionHaptic()
    }

    // MARK: - Cloud Connection Management

    public func saveConnectionProfile(_ profile: ZeekrConnectionProfile) {
        let previousProfile = connectionProfile
        let previousVIN = activeVIN
        let previousMode = connectionProfile.mode
        connectionProfile = profile
        if persistProfile(profile, userInitiated: true) {
            didFailInitialProfileLoad = false
        }
        if profile != previousProfile {
            invalidateInFlightOperationsForContextChange()
        }
        if activeVIN != previousVIN || profile.mode != previousMode {
            reloadSentryLockEpisodeForActiveVIN()
        }
        rebuildClients()
        triggerLightHaptic()
        showToast("Connection Settings Saved")
    }

    public func setConnectionMode(_ mode: ConnectionMode) {
        guard connectionProfile.mode != mode else { return }
        triggerSelectionHaptic()
        invalidateInFlightOperationsForContextChange()
        withAnimation(NordicAnimation.nordicEase(duration: 0.25)) {
            connectionProfile.mode = mode
            if mode == .demo {
                lastConnectionError = nil
            }
        }
        persistProfile(connectionProfile)
        reloadSentryLockEpisodeForActiveVIN()
        rebuildClients()
        let toast: String
        switch mode {
        case .demo: toast = "Offline Demo Mode"
        case .liveEU: toast = "Live EU Cloud Mode"
        }
        showToast(toast)
    }

    private func invalidateInFlightOperationsForContextChange() {
        vehicleContextEpoch &+= 1
        diagnosticsClearedAt = nil
        pendingTravelPlanResync = false
        commandSequence &+= 1
        climateStartSequence &+= 1
        for key in Array(domainCommandSequences.keys) {
            domainCommandSequences[key] = (domainCommandSequences[key] ?? 0) &+ 1
        }
        refreshTask?.cancel()
        refreshTask = nil
        weatherTask?.cancel()
        weatherTask = nil
        liveWeather = nil
        lastWeatherFailureAt = nil
        signInTask?.cancel()
        signInTask = nil
        signInGeneration &+= 1
        isAuthenticating = false
        postCommandSyncTask?.cancel()
        postCommandSyncTask = nil
        sentryReconciliationTask?.cancel()
        sentryReconciliationTask = nil
        climateReconciliationTask?.cancel()
        climateReconciliationTask = nil
        autoSentryTask?.cancel()
        autoSentryTask = nil
        for task in inFlightDispatchTasks.values {
            task.cancel()
        }
        inFlightDispatchTasks.removeAll()
        for task in domainOperationTail.values {
            task.cancel()
        }
        domainOperationTail.removeAll()
        inFlightReauthTask?.cancel()
        inFlightReauthTask = nil
        inFlightDomains.removeAll()
        isAutoArmingSentry = false
        pendingAutoBatteryPreconditioning = false
        pendingClimateNotificationTargetTempC = nil
        pendingOffStateTargetTempC = nil
        pendingFreshAutoSentryRefresh = false
        activeManualSyncCount = 0
        activeBackgroundPollCount = 0
    }

    @discardableResult
    public func importSecretsFromBundle() -> Bool {
        guard let secrets = ZeekrSigningSecrets.loadDefaultDebugSecrets() else {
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
        let contextEpoch = vehicleContextEpoch

        signInTask?.cancel()
        signInGeneration &+= 1
        let activeSignInGen = signInGeneration
        signInTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.vehicleContextEpoch == contextEpoch {
                    self.isAuthenticating = false
                }
                if self.signInGeneration == activeSignInGen {
                    self.signInTask = nil
                }
            }

            do {
                let client = self.activeClient
                let session = try await client.authenticate(credentials: credentials)
                guard !Task.isCancelled, self.vehicleContextEpoch == contextEpoch else { return }
                self.activeSession = session
                if self.canPersistKeychain {
                    do {
                        try self.keychain.saveSession(session)
                    } catch {
                        self.lastConnectionError = error.localizedDescription
                    }
                }
                self.rebuildClients()

                do {
                    let authedClient = self.activeClient
                    let vehicles = try await authedClient.fetchVehicleList()
                    guard !Task.isCancelled, self.vehicleContextEpoch == contextEpoch else { return }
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
                } catch is CancellationError {
                    return
                } catch {
                    guard self.vehicleContextEpoch == contextEpoch else { return }
                    self.lastConnectionError = error.localizedDescription
                    self.showToast("Signed In · Failed to Load Vehicles")
                }
            } catch is CancellationError {
                return
            } catch {
                guard self.vehicleContextEpoch == contextEpoch else { return }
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
        signInTask?.cancel()
        signInTask = nil
        invalidateInFlightOperationsForContextChange()
        hasPendingAppOwnedTravelPlan = false
        inMemoryLastSyncedCarTripSignature = nil
        geocodeTask?.cancel()
        geocodeTask = nil
        trustedZoneGeocodeTask?.cancel()
        trustedZoneGeocodeTask = nil
        for task in trustedZoneAddressTasks.values {
            task.cancel()
        }
        trustedZoneAddressTasks.removeAll()
        resolvedLocalityCache.removeAll()
        diagnostics.removeAll()
        endpointHealth.removeAll()
        lastConfirmedCarTripSyncAt = nil
        isAuthenticating = false
        activeSession = nil
        discoveredVehicles = []
        lastConnectionError = nil
        sentryLockEpisode = nil
        // Clear persisted password so next cold launch, background refresh, or Shortcut
        // cannot silently re-authenticate after an explicit sign-out.
        connectionProfile.password = ""
        if connectionProfile.mode == .liveEU {
            state = .emptyLiveBaseline
        } else {
            state = .defaultMock
        }
        lastSyncedAt = nil
        if canPersistDefaults {
            AutoSentryCoordinator.bumpAccountContextGeneration(in: userDefaults)
            SentryLockEpisode.clearAll(from: userDefaults)
            ProtectedLocalStore.removeData(forKey: Self.lastConfirmedCarTripSyncAtKey, defaults: userDefaults)
            userDefaults.removeObject(forKey: Self.lastSyncedCarTripSignatureKey)
        }
        var clearFailed = false
        if canPersistKeychain {
            do {
                try keychain.clearSessionThrowing()
            } catch {
                lastConnectionError = error.localizedDescription
                clearFailed = true
            }
            if !didFailInitialProfileLoad {
                if !persistProfile(connectionProfile) {
                    clearFailed = true
                }
            }
        }
        rebuildClients()
        showToast(clearFailed ? "Sign Out Failed · Keychain Error" : "Signed Out")
    }

    public func wipeAllSavedCredentialsAndKeys() {
        signOut()
        didFailInitialProfileLoad = false
        connectionProfile = ZeekrConnectionProfile(mode: .demo)
        state = .defaultMock
        futureTrips = []
        futureTripsMasterEnabled = true
        automationSettings = AutomationSettings()
        if canPersistDefaults {
            AutoSentryCoordinator.bumpAccountContextGeneration(in: userDefaults)
            ProtectedLocalStore.removeData(forKey: Self.futureTripsStorageKey, defaults: userDefaults)
            ProtectedLocalStore.removeData(forKey: Self.lastSyncedCarTripSignatureKey, defaults: userDefaults)
            userDefaults.removeObject(forKey: Self.futureTripsMasterKey)
            userDefaults.removeObject(forKey: Self.lastSyncedCarTripSignatureKey)
            ProtectedLocalStore.removeData(forKey: AutomationSettings.storageKey, defaults: userDefaults)
            userDefaults.removeObject(forKey: AutomationSettings.storageKey)
        }
        var wipeFailed = false
        if canPersistKeychain {
            do {
                try keychain.clearAllThrowing()
            } catch {
                lastConnectionError = error.localizedDescription
                wipeFailed = true
            }
        }
        rebuildClients()
        showToast(wipeFailed ? "Failed to Wipe Keychain Items" : "Saved Keys & Credentials Wiped")
    }

    public func clearDiagnostics() {
        triggerLightHaptic()
        diagnosticsClearedAt = Date()
        diagnostics.removeAll()
        endpointHealth.removeAll()
        showToast("Diagnostics Cleared")
    }

    public func appendDiagnostic(_ entry: APIDiagnosticEntry) {
        diagnostics.insert(entry, at: 0)
        if diagnostics.count > Self.maxDiagnosticsCount {
            diagnostics.removeLast(diagnostics.count - Self.maxDiagnosticsCount)
        }
        recordEndpointHealth(for: entry)
    }

    private func recordEndpointHealth(for entry: APIDiagnosticEntry) {
        let basePath = entry.path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? entry.path
        guard !basePath.isEmpty else { return }
        var record = endpointHealth[basePath] ?? EndpointHealthRecord(path: basePath)
        record.lastStatusCode = entry.statusCode
        record.lastSummary = entry.summary
        if entry.isSuccess {
            record.lastTSPCode = nil
        } else if let tspCode = entry.tspCode, !tspCode.isEmpty {
            record.lastTSPCode = tspCode
        } else if entry.summary.contains("079001") {
            record.lastTSPCode = "079001"
        } else if entry.summary.contains("079025") {
            record.lastTSPCode = "079025"
        } else {
            record.lastTSPCode = nil
        }

        if entry.isSuccess {
            record.lastSuccessAt = entry.timestamp
            record.failingSince = nil
            record.consecutiveFailures = 0
        } else {
            if record.failingSince == nil {
                record.failingSince = entry.timestamp
            }
            record.consecutiveFailures += 1
        }
        endpointHealth[basePath] = record
    }

    @discardableResult
    private func persistProfile(_ profile: ZeekrConnectionProfile, userInitiated: Bool = false) -> Bool {
        guard canPersistKeychain else { return false }
        if !userInitiated && didFailInitialProfileLoad {
            return false
        }
        do {
            try keychain.saveProfile(profile)
            return true
        } catch {
            lastConnectionError = error.localizedDescription
            return false
        }
    }

    internal func configureLiveURLSessionForTesting(_ urlSession: URLSession) {
        liveURLSessionOverride = urlSession
        rebuildClients()
    }

    private func rebuildClients() {
        let capturedEpoch = vehicleContextEpoch
        let diagnosticHandler: @Sendable (APIDiagnosticEntry) -> Void = { [weak self] entry in
            Task { @MainActor in
                guard let self,
                      self.vehicleContextEpoch == capturedEpoch
                else { return }
                if let clearedAt = self.diagnosticsClearedAt, entry.timestamp < clearedAt {
                    return
                }
                self.appendDiagnostic(entry)
            }
        }

        let previousClient = liveClient
        let newSession = liveURLSessionOverride
        liveClient = ZeekrEUTSPClient(
            configuration: ZeekrEUConfiguration(
                baseURL: connectionProfile.gatewayURL,
                authBaseURL: connectionProfile.authGatewayURL
            ),
            secrets: connectionProfile.toSigningSecrets(),
            session: activeSession,
            isLiveNetworkEnabled: true,
            urlSession: newSession,
            deviceId: keychain.loadOrCreateDeviceId(),
            keychain: keychain,
            onDiagnostic: diagnosticHandler
        )
        _ = previousClient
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

    private static func currentNativeSystemColorScheme() -> ColorScheme? {
        #if canImport(UIKit)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        guard let style = activeScene?.traitCollection.userInterfaceStyle, style != .unspecified else {
            return nil
        }
        return style == .light ? .light : .dark
        #else
        return nil
        #endif
    }

    public func syncSystemColorScheme(_ scheme: ColorScheme) {
        if systemColorScheme != scheme {
            systemColorScheme = scheme
        }
        guard !hasManualThemeOverride else { return }
        let target: NordicThemeMode = (scheme == .light) ? .frost : .night
        if themeMode != target {
            withAnimation(NordicAnimation.themeTransition) {
                themeMode = target
            }
        }
    }

    public func refreshSystemColorSchemeFromNative() {
        guard injectedClient == nil else { return }
        if let native = Self.currentNativeSystemColorScheme() {
            syncSystemColorScheme(native)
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

    public func clearThemeOverride(systemColorScheme explicitScheme: ColorScheme? = nil) {
        triggerSelectionHaptic()
        let resolvedScheme: ColorScheme
        if let explicitScheme {
            resolvedScheme = explicitScheme
        } else if injectedClient == nil {
            resolvedScheme = Self.currentNativeSystemColorScheme() ?? systemColorScheme
        } else {
            resolvedScheme = systemColorScheme
        }
        self.systemColorScheme = resolvedScheme
        hasManualThemeOverride = false
        if canPersistDefaults {
            userDefaults.removeObject(forKey: Self.persistedThemeKey)
        }
        let target: NordicThemeMode = (resolvedScheme == .light) ? .frost : .night
        withAnimation(NordicAnimation.themeTransition) {
            themeMode = target
        }
        showToast("Following System Appearance")
    }

    public func handleScenePhaseActive() {
        refreshSystemColorSchemeFromNative()
        var needsRebuild = false
        var contextChanged = false
        let previousVIN = activeVIN
        let previousMode = connectionProfile.mode
        if canPersistKeychain {
            if case .success(let savedProfile) = keychain.loadProfileResult() {
                didFailInitialProfileLoad = false
                if let savedProfile, savedProfile != connectionProfile {
                    connectionProfile = savedProfile
                    needsRebuild = true
                    if activeVIN != previousVIN || savedProfile.mode != previousMode {
                        contextChanged = true
                    }
                }
            }
            if case .success(let savedSession) = keychain.loadSessionResult(),
               savedSession != activeSession {
                activeSession = savedSession
                needsRebuild = true
            }
        }
        if contextChanged {
            invalidateInFlightOperationsForContextChange()
        }
        if canPersistDefaults {
            sentryLockEpisode = SentryLockEpisode.load(forVIN: activeVIN, from: userDefaults)
        }
        if needsRebuild {
            rebuildClients()
        }
        refreshWeatherIfNeeded(force: false)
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
        refreshWeatherIfNeeded(force: false)

        withAnimation(NordicAnimation.nordicEase(duration: 0.42)) {
            isInitialLoading = false
        }
    }

    private func runBoundedLaunchSync(timeoutSeconds: Double) async {
        let targetVIN = activeVIN
        let contextEpoch = vehicleContextEpoch
        let seqBefore = commandSequence
        guard !targetVIN.isEmpty else { return }

        let syncTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                var latest = try await self.fetchCurrentVehicleStatus(vin: targetVIN, forceFresh: false)
                guard !Task.isCancelled,
                      self.vehicleContextEpoch == contextEpoch,
                      self.activeVIN == targetVIN,
                      self.commandSequence == seqBefore
                else { return }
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
                guard self.vehicleContextEpoch == contextEpoch else { return }
                self.lastConnectionError = error.localizedDescription
            }
        }

        let timeoutTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
            syncTask.cancel()
        }

        await withTaskCancellationHandler {
            await syncTask.value
            timeoutTask.cancel()
        } onCancel: {
            timeoutTask.cancel()
            syncTask.cancel()
        }
    }

    private func runBoundedLaunchLoginAndSync(timeoutSeconds: Double) async {
        let contextEpoch = vehicleContextEpoch
        let loginTask = Task { @MainActor [weak self] in
            guard let self else { return }
            self.rebuildClients()
            guard let client = self.liveClient else { return }
            let seqBefore = self.commandSequence
            let credentials = self.normalizedCredentials()
            do {
                let session = try await client.authenticate(credentials: credentials)
                try Task.checkCancellation()
                guard self.vehicleContextEpoch == contextEpoch else { return }
                self.activeSession = session
                if self.canPersistKeychain {
                    try? self.keychain.saveSession(session)
                }
                if self.liveClient !== client {
                    await self.liveClient?.updateSession(session)
                }

                self.initialLoadStatus = "Syncing Zeekr 7X Telemetry…"
                if self.connectionProfile.vin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let vehicles = try await client.fetchVehicleList()
                    guard !Task.isCancelled, self.vehicleContextEpoch == contextEpoch else { return }
                    self.discoveredVehicles = vehicles
                    if let first = vehicles.first {
                        self.connectionProfile.vin = first.vin
                        self.persistProfile(self.connectionProfile)
                        self.reloadSentryLockEpisodeForActiveVIN()
                    }
                }
                let targetVIN = self.activeVIN
                guard !targetVIN.isEmpty else { return }
                var latest = try await client.fetchVehicleStatus(vin: targetVIN, forceFresh: false)
                guard !Task.isCancelled,
                      self.vehicleContextEpoch == contextEpoch,
                      self.activeVIN == targetVIN,
                      self.commandSequence == seqBefore
                else { return }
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
                guard self.vehicleContextEpoch == contextEpoch else { return }
                self.lastConnectionError = error.localizedDescription
            }
        }

        let timeoutTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
            loginTask.cancel()
        }

        await withTaskCancellationHandler {
            await loginTask.value
            timeoutTask.cancel()
        } onCancel: {
            timeoutTask.cancel()
            loginTask.cancel()
        }
    }

    public func refreshStatus(silent: Bool = false, forceFresh: Bool? = nil) {
        guard activeManualSyncCount == 0 else { return }
        activeManualSyncCount += 1
        if !silent {
            triggerLightHaptic()
        }
        let shouldForceFresh = forceFresh ?? !silent
        let seqBefore = commandSequence
        let targetVIN = activeVIN
        let contextEpoch = vehicleContextEpoch

        refreshTask?.cancel()
        refreshGeneration &+= 1
        let activeRefreshGen = refreshGeneration
        refreshTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.vehicleContextEpoch == contextEpoch {
                    self.activeManualSyncCount = max(0, self.activeManualSyncCount - 1)
                    self.runPendingFreshAutoSentryRefreshIfNeeded()
                }
                if self.refreshGeneration == activeRefreshGen {
                    self.refreshTask = nil
                }
            }
            await self.performStatusRefresh(
                targetVIN: targetVIN,
                contextEpoch: contextEpoch,
                forceFresh: shouldForceFresh,
                silent: silent,
                sequenceBefore: seqBefore
            )
        }
    }

    /// Async refresh helper suitable for SwiftUI `.refreshable` pull-to-refresh gestures.
    public func refreshStatusAsync(forceFresh: Bool = true) async {
        guard activeManualSyncCount == 0 else { return }
        activeManualSyncCount += 1
        triggerLightHaptic()
        let seqBefore = commandSequence
        let targetVIN = activeVIN
        let contextEpoch = vehicleContextEpoch
        defer {
            if vehicleContextEpoch == contextEpoch {
                activeManualSyncCount = max(0, activeManualSyncCount - 1)
                runPendingFreshAutoSentryRefreshIfNeeded()
            }
        }

        await performStatusRefresh(
            targetVIN: targetVIN,
            contextEpoch: contextEpoch,
            forceFresh: forceFresh,
            silent: false,
            sequenceBefore: seqBefore
        )
    }

    private func runPendingFreshAutoSentryRefreshIfNeeded() {
        guard activeManualSyncCount == 0, pendingFreshAutoSentryRefresh else { return }
        pendingFreshAutoSentryRefresh = false
        guard automationSettings.autoSentryEnabled,
              isAsyncCloudTransport,
              isLiveCloudConnected
        else {
            return
        }
        refreshStatus(silent: true, forceFresh: true)
    }

    private func performStatusRefresh(
        targetVIN: String,
        contextEpoch: UInt64,
        forceFresh: Bool,
        silent: Bool,
        sequenceBefore: UInt64
    ) async {
        guard !targetVIN.isEmpty else { return }
        do {
            var latest = try await fetchCurrentVehicleStatus(vin: targetVIN, forceFresh: forceFresh)
            // Reject stale responses if the user switched vehicles, signed out, or issued a command.
            guard !Task.isCancelled,
                  vehicleContextEpoch == contextEpoch,
                  activeVIN == targetVIN,
                  commandSequence == sequenceBefore
            else {
                return
            }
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
            updateConfirmedCarTripSyncFromTelemetry(latest)
            pruneAndSyncFutureTrips(forcePush: false)
            refreshWeatherIfNeeded(force: forceFresh)
        } catch is CancellationError {
            return
        } catch {
            guard vehicleContextEpoch == contextEpoch, activeVIN == targetVIN else { return }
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

    private func fetchCurrentVehicleStatus(vin: String? = nil, forceFresh: Bool) async throws -> VehicleState {
        let targetVIN = vin ?? activeVIN
        guard !targetVIN.isEmpty else {
            throw ZeekrAPIError.invalidVIN
        }
        return try await activeClient.fetchVehicleStatus(vin: targetVIN, forceFresh: forceFresh)
    }

    /// Quietly refreshes telemetry when returning to the foreground if connected and
    /// the last sync is older than `minInterval` seconds.
    public func refreshStatusIfStale(minInterval: TimeInterval = 20) {
        guard connectionProfile.mode != .demo, isLiveCloudConnected, !isSyncing else {
            pruneAndSyncFutureTrips(forcePush: false)
            return
        }
        if let lastSyncedAt, Date().timeIntervalSince(lastSyncedAt) < minInterval {
            pruneAndSyncFutureTrips(forcePush: false)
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

    public func refreshWeatherIfNeeded(force: Bool = false) {
        guard let weatherProvider else { return }
        let lat = state.location.latitude
        let lon = state.location.longitude
        guard VehicleAutomationPolicy.isValidCoordinate(latitude: lat, longitude: lon) else { return }
        if !force {
            if let failAt = lastWeatherFailureAt,
               Date().timeIntervalSince(failAt) < Self.weatherFailureBackoffSeconds {
                return
            }
            guard VehicleWeatherMapper.shouldRefresh(
                lastFetchedAt: liveWeather?.fetchedAt,
                lastLatitude: liveWeather?.latitude,
                lastLongitude: liveWeather?.longitude,
                currentLatitude: lat,
                currentLongitude: lon
            ) else {
                return
            }
        }

        let contextEpoch = vehicleContextEpoch
        weatherTask?.cancel()
        weatherTask = Task { @MainActor [weak self] in
            guard let self else { return }
            self.isRefreshingWeather = true
            defer {
                if self.vehicleContextEpoch == contextEpoch {
                    self.isRefreshingWeather = false
                }
            }
            do {
                let result = try await weatherProvider.fetchCurrentWeather(latitude: lat, longitude: lon)
                guard !Task.isCancelled, self.vehicleContextEpoch == contextEpoch else { return }
                self.liveWeather = result.snapshot
                self.weatherAttribution = result.attribution
                self.lastWeatherFailureAt = nil
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, self.vehicleContextEpoch == contextEpoch else { return }
                self.lastWeatherFailureAt = Date()
            }
        }
    }

    private func applyCachedLocalityAndResolveIfNeeded(to incoming: inout VehicleState) {
        let lat = incoming.location.latitude
        let lon = incoming.location.longitude
        let currentKey = VehicleLocationResolver.coordinateCacheKey(latitude: lat, longitude: lon)
        if let cached = resolvedLocalityCache[currentKey] {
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
        let contextEpoch = vehicleContextEpoch
        geocodeTask?.cancel()
        geocodeTask = Task { [weak self] in
            let resolved = await VehicleLocationResolver.reverseGeocode(latitude: lat, longitude: lon)
            guard !Task.isCancelled,
                  let self,
                  self.vehicleContextEpoch == contextEpoch,
                  let resolved,
                  !resolved.isEmpty
            else { return }
            self.cacheLocality(resolved, forKey: currentKey)
            let stateKey = VehicleLocationResolver.coordinateCacheKey(
                latitude: self.state.location.latitude,
                longitude: self.state.location.longitude
            )
            if stateKey == currentKey {
                self.state.location.locality = resolved
            }
        }
    }

    private func cacheLocality(_ value: String, forKey key: String) {
        if resolvedLocalityCache.count >= Self.maxLocalityCacheCount,
           let victim = resolvedLocalityCache.keys.first {
            resolvedLocalityCache.removeValue(forKey: victim)
        }
        resolvedLocalityCache[key] = value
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
            if isAsyncCloudTransport {
                guard isLiveCloudConnected else { return }
                if activeManualSyncCount == 0 {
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
        trustedZoneAddressTasks[id]?.cancel()
        trustedZoneAddressTasks[id] = Task { [weak self] in
            guard let self else { return }
            defer { self.trustedZoneAddressTasks.removeValue(forKey: id) }
            await self.resolveAndApplyTrustedZoneAddress(id: id, latitude: latitude, longitude: longitude)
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
                cacheLocality(geocoded, forKey: key)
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
        // Redact exact street address from lock-screen notifications.
        AutomationNotifier.shared.post(
            title: "Sentry Mode Auto-Armed",
            lines: [
                "Sentry Mode: Armed (360° Active)",
                "Vehicle: Parked & Locked",
                "Location: Outside trusted zones"
            ],
            identifier: "zeekr7x.sentry.\(UUID().uuidString)"
        )
    }

    @discardableResult
    private func enqueueDomainOperation(
        for domain: CommandDomain,
        operation: @escaping @MainActor () async -> Void
    ) -> Task<Void, Never> {
        let previous = domainOperationTail[domain]
        let task = Task { @MainActor in
            await previous?.value
            guard !Task.isCancelled else { return }
            await operation()
        }
        domainOperationTail[domain] = task
        return task
    }

    private func handleClimateStarted(
        resultState: VehicleState,
        targetTempC: Double,
        targetVIN: String,
        contextEpoch: UInt64,
        startToken: UInt64,
        climateDomainToken: UInt64,
        sequenceToken: UInt64,
        initialBatteryToken: UInt64,
        animation: Animation
    ) async {
        guard climateStartSequence == startToken,
              vehicleContextEpoch == contextEpoch,
              activeVIN == targetVIN
        else { return }
        pendingOffStateTargetTempC = nil

        let isAsyncCloudCar = isAsyncCloudTransport
        var evaluationState = resultState
        let hasFresh: Bool

        if isAsyncCloudCar {
            pendingClimateNotificationTargetTempC = targetTempC
            if automationSettings.autoBatteryPreconditioningEnabled {
                if hasRecentFreshTelemetry(for: resultState) && resultState.hasConfirmedExteriorTemp {
                    hasFresh = true
                } else {
                    let fetched = try? await fetchCurrentVehicleStatus(vin: targetVIN, forceFresh: true)
                    guard !Task.isCancelled,
                          climateStartSequence == startToken,
                          vehicleContextEpoch == contextEpoch,
                          activeVIN == targetVIN
                    else { return }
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
                    guard !Task.isCancelled,
                          self.climateStartSequence == startToken,
                          self.vehicleContextEpoch == contextEpoch,
                          self.activeVIN == targetVIN,
                          self.domainCommandSequences[batteryDomain] == batteryToken
                    else {
                        return
                    }
                    do {
                        _ = try await self.activeClient.sendCommand(.setBatteryPreconditioning(true), vin: targetVIN)
                        guard !Task.isCancelled,
                              self.climateStartSequence == startToken,
                              self.vehicleContextEpoch == contextEpoch,
                              self.activeVIN == targetVIN,
                              self.domainCommandSequences[batteryDomain] == batteryToken
                        else {
                            return
                        }
                        self.showToast("Climate + Battery Preconditioning On")
                    } catch {
                        guard self.vehicleContextEpoch == contextEpoch,
                              self.domainCommandSequences[batteryDomain] == batteryToken
                        else { return }
                        self.pendingAutoBatteryPreconditioning = false
                        self.state.isBatteryPreconditioningActive = false
                        self.lastConnectionError = error.localizedDescription
                    }
                }
                await batTask.value
            }
            guard !Task.isCancelled,
                  climateStartSequence == startToken,
                  vehicleContextEpoch == contextEpoch,
                  activeVIN == targetVIN
            else { return }
            scheduleClimateChainReconciliation(
                targetTempC: targetTempC,
                startToken: startToken,
                contextEpoch: contextEpoch,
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
                guard !Task.isCancelled,
                      self.climateStartSequence == startToken,
                      self.vehicleContextEpoch == contextEpoch,
                      self.activeVIN == targetVIN,
                      self.domainCommandSequences[batteryDomain] == batteryToken
                else {
                    confirmedState = self.state
                    return
                }
                do {
                    let batResult = try await self.activeClient.sendCommand(.setBatteryPreconditioning(true), vin: targetVIN)
                    guard !Task.isCancelled,
                          self.climateStartSequence == startToken,
                          self.vehicleContextEpoch == contextEpoch,
                          self.activeVIN == targetVIN
                    else { return }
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
                    guard self.vehicleContextEpoch == contextEpoch,
                          self.domainCommandSequences[batteryDomain] == batteryToken else {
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

        guard !Task.isCancelled,
              climateStartSequence == startToken,
              vehicleContextEpoch == contextEpoch,
              activeVIN == targetVIN
        else { return }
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
        guard !isAutoArmingSentry,
              !inFlightDomains.contains(.sentry),
              sentryReconciliationTask == nil
        else { return }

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

        guard !targetVIN.isEmpty else { return }
        isAutoArmingSentry = true
        state.isSentryArmed = true

        let isAsyncCloudCar = isAsyncCloudTransport
        let locality = latest.location.locality
        let notify = automationSettings.notificationsEnabled
        let contextEpoch = vehicleContextEpoch
        let sentryToken = (domainCommandSequences[.sentry] ?? 0) &+ 1
        domainCommandSequences[.sentry] = sentryToken
        inFlightDomains.insert(.sentry)
        let lockToken = domainCommandSequences[.lock] ?? 0
        let seqBefore = commandSequence

        autoSentryTask = enqueueDomainOperation(for: .sentry) { [weak self] in
            guard let self else { return }
            defer {
                if self.vehicleContextEpoch == contextEpoch,
                   self.domainCommandSequences[.sentry] == sentryToken {
                    self.inFlightDomains.remove(.sentry)
                    self.isAutoArmingSentry = false
                    self.autoSentryTask = nil
                }
            }
            guard !Task.isCancelled,
                  self.vehicleContextEpoch == contextEpoch,
                  self.activeVIN == targetVIN,
                  self.domainCommandSequences[.sentry] == sentryToken,
                  (self.domainCommandSequences[.lock] ?? 0) == lockToken,
                  self.state.isLocked
            else {
                return
            }
            do {
                let result = try await self.activeClient.sendCommand(.setSentry(armed: true), vin: targetVIN)
                guard !Task.isCancelled,
                      self.vehicleContextEpoch == contextEpoch,
                      self.activeVIN == targetVIN,
                      self.domainCommandSequences[.sentry] == sentryToken,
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

                let delays = self.reconciliationDelaysNanosecondsOverride ?? [3_000_000_000, 6_000_000_000, 10_000_000_000]
                for (index, delayNs) in delays.enumerated() {
                    try? await Task.sleep(nanoseconds: delayNs)
                    guard !Task.isCancelled,
                          self.vehicleContextEpoch == contextEpoch,
                          self.activeVIN == targetVIN,
                          self.domainCommandSequences[.sentry] == sentryToken,
                          (self.domainCommandSequences[.lock] ?? 0) == lockToken,
                          self.state.isLocked
                    else {
                        return
                    }

                    guard let polledRaw = try? await self.fetchCurrentVehicleStatus(vin: targetVIN, forceFresh: true) else {
                        continue
                    }
                    guard !Task.isCancelled,
                          self.vehicleContextEpoch == contextEpoch,
                          self.activeVIN == targetVIN,
                          self.domainCommandSequences[.sentry] == sentryToken,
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

                    if index == delays.count - 1 {
                        if self.commandSequence == seqBefore {
                            self.state = polled
                            self.lastSyncedAt = Date()
                        } else {
                            self.state.isSentryArmed = polled.isSentryArmed
                        }
                        return
                    }
                }
                // All polls failed with transient errors; leave optimistic armed state in place
                // rather than resetting to false and risking a duplicate arm.
            } catch is CancellationError {
                return
            } catch {
                guard self.vehicleContextEpoch == contextEpoch,
                      self.activeVIN == targetVIN,
                      self.domainCommandSequences[.sentry] == sentryToken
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
        let transition = VehicleStateMachine.transition(
            from: state,
            currentAngle: cameraAngle,
            event: .userAction(.setClimate(active: nextActive, targetTempC: targetTemp))
        )
        guard transition.accepted else { return }

        triggerMediumHaptic()
        focusCameraAngle(transition.nextCameraAngle)

        climateStartSequence &+= 1
        let startToken = climateStartSequence
        let initialBatteryToken = domainCommandSequences[.batteryPreconditioning] ?? 0
        let targetVIN = activeVIN
        let contextEpoch = vehicleContextEpoch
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
            optimisticToast: transition.optimisticToast ?? (nextActive ? "Climate Preconditioning Active" : "Climate Off"),
            usesCustomReconciliation: nextActive,
            optimisticMutation: { state in
                VehicleCommandReconciliation.applyDomainState(.climate, to: &state, from: transition.nextState)
            },
            onAccepted: nextActive
                ? { [weak self] resultState, sequenceToken, domainToken in
                    await self?.handleClimateStarted(
                        resultState: resultState,
                        targetTempC: targetTemp,
                        targetVIN: targetVIN,
                        contextEpoch: contextEpoch,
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
        climateReconciliationTask?.cancel()
        climateReconciliationTask = nil
        pendingClimateNotificationTargetTempC = nil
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
        let transition = VehicleStateMachine.transition(
            from: state,
            currentAngle: cameraAngle,
            event: .userAction(.setDefrost(next))
        )
        triggerLightHaptic()

        dispatch(
            .setDefrost(next),
            optimisticToast: transition.optimisticToast ?? (next ? "Front & Mirror Defrost Active" : "Front & Mirror Defrost Off")
        ) { state in
            state.isDefrostActive = transition.nextState.isDefrostActive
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
        setWindows(vented: !state.isWindowsVented)
    }

    public func setWindows(vented nextVented: Bool) {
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
            event: .userAction(.setCharging(active: nextActive)),
            allowSimulatedPlugIn: (connectionProfile.mode == .demo)
        )
        guard transition.accepted else {
            triggerLightHaptic()
            if let message = transition.rejectionMessage { showToast(message) }
            return
        }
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
        // Clear any prior confirmation while a new plan is in flight.
        recordConfirmedCarTripSyncAt(nil)

        dispatch(
            .setTravelPlan(plan),
            optimisticToast: plan.isEnabled
                ? "Scheduled Trip: \(plan.dayLabel) \(plan.departureTime)"
                : "Scheduled Trip Off",
            optimisticMutation: { state in
                state.travelPlan = plan
            },
            onAccepted: { [weak self] resultState, _, _ in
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
                if !self.isAsyncCloudTransport {
                    self.updateConfirmedCarTripSyncFromTelemetry(resultState)
                }
            }
        )
    }

    private func updateConfirmedCarTripSyncFromTelemetry(_ telemetry: VehicleState) {
        let (desiredPlan, desiredSig) = buildCarTravelPlanFromQueue()
        guard let desiredPlan, desiredPlan.isEnabled, desiredSig != "OFF" else {
            recordConfirmedCarTripSyncAt(nil)
            return
        }
        guard telemetry.hasConfirmedTravelPlan else { return }
        if TripOrchestrator.carPlanMatchesDesired(carPlan: telemetry.travelPlan, desiredPlan: desiredPlan) {
            recordConfirmedCarTripSyncAt(Date())
        } else {
            recordConfirmedCarTripSyncAt(nil)
        }
    }

    private func recordConfirmedCarTripSyncAt(_ date: Date?) {
        lastConfirmedCarTripSyncAt = date
        guard canPersistDefaults else { return }
        if let date, let data = try? JSONEncoder().encode(date) {
            ProtectedLocalStore.saveData(data, forKey: Self.lastConfirmedCarTripSyncAtKey, defaults: userDefaults)
        } else {
            ProtectedLocalStore.removeData(forKey: Self.lastConfirmedCarTripSyncAtKey, defaults: userDefaults)
        }
    }

    private static func loadConfirmedCarTripSyncDate(from defaults: UserDefaults) -> Date? {
        guard let data = ProtectedLocalStore.loadData(forKey: lastConfirmedCarTripSyncAtKey, defaults: defaults) else {
            return nil
        }
        return try? JSONDecoder().decode(Date.self, from: data)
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

        let didPush = pruneAndSyncFutureTrips(forcePush: false)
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

        if !forcePush && inFlightDomains.contains(.travelPlan) {
            if signature != lastSignature {
                pendingTravelPlanResync = true
            }
            return false
        }

        if forcePush || signature != lastSignature {
            setTravelPlan(plan, syncedSignature: signature)
            return true
        }
        return false
    }

    public func runBackgroundTripSync() async {
        guard !Task.isCancelled else { return }
        let targetVIN = activeVIN
        let contextEpoch = vehicleContextEpoch
        guard !targetVIN.isEmpty else { return }

        let travelDomain: CommandDomain = .travelPlan
        let syncTask = enqueueDomainOperation(for: travelDomain) { [weak self] in
            guard let self,
                  !Task.isCancelled,
                  self.vehicleContextEpoch == contextEpoch,
                  self.activeVIN == targetVIN
            else { return }

            let now = Date()
            let beforeCount = self.futureTrips.count
            self.futureTrips.removeAll { $0.isExpired(relativeTo: now) }
            self.futureTrips.sort { $0.nextOccurrence(relativeTo: now) < $1.nextOccurrence(relativeTo: now) }
            if self.futureTrips.count != beforeCount {
                self.persistFutureTrips()
            }

            let (plan, signature) = self.buildCarTravelPlanFromQueue(now: now)
            let lastSignature = self.canPersistDefaults
                ? self.userDefaults.string(forKey: Self.lastSyncedCarTripSignatureKey)
                : self.inMemoryLastSyncedCarTripSignature
            // Only reserve a sequence token when a push is actually needed so a no-op
            // background sync never cancels an in-flight foreground `setTravelPlan`.
            guard let plan, signature != lastSignature else { return }

            let domainToken = (self.domainCommandSequences[travelDomain] ?? 0) &+ 1
            self.domainCommandSequences[travelDomain] = domainToken
            self.inFlightDomains.insert(travelDomain)
            defer {
                if self.vehicleContextEpoch == contextEpoch,
                   self.domainCommandSequences[travelDomain] == domainToken {
                    self.inFlightDomains.remove(travelDomain)
                    if self.pendingTravelPlanResync {
                        self.pendingTravelPlanResync = false
                        Task { @MainActor [weak self] in
                            guard let self, self.vehicleContextEpoch == contextEpoch else { return }
                            _ = self.pruneAndSyncFutureTrips(forcePush: false)
                        }
                    }
                }
            }
            let previousHadAppOwnedPlan = self.hasPendingAppOwnedTravelPlan

            if self.isAsyncCloudTransport {
                if self.activeSession == nil || (self.activeSession?.isExpired ?? true) {
                    guard (self.activeSession?.refreshToken.isEmpty == false)
                            || (self.connectionProfile.hasCredentials && self.connectionProfile.hasSigningKeys)
                    else {
                        return
                    }
                    do {
                        let session = try await self.reauthenticateIfNeeded()
                        guard !Task.isCancelled,
                              self.vehicleContextEpoch == contextEpoch,
                              self.domainCommandSequences[travelDomain] == domainToken
                        else { return }
                        self.activeSession = session
                    } catch is CancellationError {
                        return
                    } catch let urlError as URLError where urlError.code == .cancelled {
                        return
                    } catch {
                        self.appendDiagnostic(
                            APIDiagnosticEntry(
                                method: "BG",
                                path: "tripSync",
                                statusCode: nil,
                                durationMs: 0,
                                isSuccess: false,
                                summary: "Background trip sync auth failed: \(ZeekrDiagnosticRedactor.sanitizeSummaryMessage(error.localizedDescription))",
                                responsePreview: ""
                            )
                        )
                        return
                    }
                }
            }

            guard !Task.isCancelled,
                  self.vehicleContextEpoch == contextEpoch,
                  self.activeVIN == targetVIN,
                  self.domainCommandSequences[travelDomain] == domainToken
            else { return }

            if plan.isEnabled || signature != "OFF" {
                self.hasPendingAppOwnedTravelPlan = true
            }
            self.recordConfirmedCarTripSyncAt(nil)

            do {
                let result: (state: VehicleState, receipt: CommandReceipt)
                do {
                    result = try await self.activeClient.sendCommand(.setTravelPlan(plan), vin: targetVIN)
                } catch ZeekrAPIError.sessionExpired where self.isAsyncCloudTransport && (self.connectionProfile.hasCredentials || !(self.activeSession?.refreshToken.isEmpty ?? true)) {
                    _ = try await self.reauthenticateIfNeeded()
                    guard !Task.isCancelled,
                          self.vehicleContextEpoch == contextEpoch,
                          self.activeVIN == targetVIN,
                          self.domainCommandSequences[travelDomain] == domainToken
                    else { return }
                    result = try await self.activeClient.sendCommand(.setTravelPlan(plan), vin: targetVIN)
                }
                guard !Task.isCancelled,
                      self.vehicleContextEpoch == contextEpoch,
                      self.activeVIN == targetVIN,
                      self.domainCommandSequences[travelDomain] == domainToken
                else { return }
                self.inMemoryLastSyncedCarTripSignature = signature
                self.hasPendingAppOwnedTravelPlan = (signature != "OFF")
                if self.canPersistDefaults {
                    self.userDefaults.set(signature, forKey: Self.lastSyncedCarTripSignatureKey)
                }
                if self.isAsyncCloudTransport {
                    self.state.travelPlan = plan
                    if let readback = try? await self.fetchCurrentVehicleStatus(vin: targetVIN, forceFresh: true),
                       !Task.isCancelled,
                       self.vehicleContextEpoch == contextEpoch,
                       self.activeVIN == targetVIN,
                       self.domainCommandSequences[travelDomain] == domainToken {
                        self.updateConfirmedCarTripSyncFromTelemetry(readback)
                    }
                } else {
                    var updatedState = result.state
                    self.applyPendingTargetTempIfNeeded(to: &updatedState)
                    self.state = updatedState
                    self.updateConfirmedCarTripSyncFromTelemetry(updatedState)
                }
            } catch is CancellationError {
                if self.domainCommandSequences[travelDomain] == domainToken {
                    self.hasPendingAppOwnedTravelPlan = previousHadAppOwnedPlan
                }
            } catch {
                if self.domainCommandSequences[travelDomain] == domainToken {
                    self.hasPendingAppOwnedTravelPlan = previousHadAppOwnedPlan
                }
                self.appendDiagnostic(
                    APIDiagnosticEntry(
                        method: "BG",
                        path: "tripSync",
                        statusCode: nil,
                        durationMs: 0,
                        isSuccess: false,
                        summary: "Background trip sync failed: \(ZeekrDiagnosticRedactor.sanitizeSummaryMessage(error.localizedDescription))",
                        responsePreview: ""
                    )
                )
            }
        }

        await withTaskCancellationHandler {
            await syncTask.value
        } onCancel: {
            syncTask.cancel()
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
            ProtectedLocalStore.saveData(data, forKey: Self.futureTripsStorageKey, defaults: userDefaults)
        }
    }

    private static func loadAndPrunePersistedFutureTrips(from defaults: UserDefaults = .standard) -> [FutureTripSchedule] {
        guard let data = ProtectedLocalStore.loadData(forKey: Self.futureTripsStorageKey, defaults: defaults),
              let decoded = try? JSONDecoder().decode([FutureTripSchedule].self, from: data)
        else {
            return []
        }
        let now = Date()
        let active = decoded
            .filter { !$0.isExpired(relativeTo: now) }
            .sorted { $0.nextOccurrence(relativeTo: now) < $1.nextOccurrence(relativeTo: now) }
        if active.count != decoded.count, let reencoded = try? JSONEncoder().encode(active) {
            ProtectedLocalStore.saveData(reencoded, forKey: Self.futureTripsStorageKey, defaults: defaults)
        }
        return active
    }

    private func reauthenticateIfNeeded() async throws -> ZeekrSession {
        if let existing = inFlightReauthTask {
            return try await existing.value
        }
        let credentials = normalizedCredentials()
        let contextEpoch = vehicleContextEpoch
        inFlightReauthToken &+= 1
        let activeToken = inFlightReauthToken
        let task = Task<ZeekrSession, Error> { [weak self] in
            guard let self else { throw CancellationError() }
            if let current = self.activeSession, !current.refreshToken.isEmpty {
                do {
                    let refreshed = try await self.activeClient.refreshSession(current)
                    try Task.checkCancellation()
                    guard self.vehicleContextEpoch == contextEpoch else { throw CancellationError() }
                    self.activeSession = refreshed
                    if self.canPersistKeychain {
                        try? self.keychain.saveSession(refreshed)
                    }
                    await self.activeClient.updateSession(refreshed)
                    return refreshed
                } catch is CancellationError {
                    throw CancellationError()
                } catch let urlError as URLError where urlError.code == .cancelled {
                    throw CancellationError()
                } catch {
                    // Fall back to password authentication if refresh fails.
                }
            }
            let session = try await self.activeClient.authenticate(credentials: credentials)
            try Task.checkCancellation()
            guard self.vehicleContextEpoch == contextEpoch else { throw CancellationError() }
            self.activeSession = session
            if self.canPersistKeychain {
                try? self.keychain.saveSession(session)
            }
            await self.activeClient.updateSession(session)
            return session
        }
        inFlightReauthTask = task
        defer {
            if self.inFlightReauthToken == activeToken {
                self.inFlightReauthTask = nil
            }
        }
        return try await task.value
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
        let previousHadAppOwnedPlan = hasPendingAppOwnedTravelPlan
        let targetVIN = activeVIN
        let contextEpoch = vehicleContextEpoch
        if isAsyncCloudTransport && targetVIN.isEmpty {
            showToast("Configure or Discover Vehicle VIN First")
            return
        }

        commandSequence &+= 1
        let sequenceToken = commandSequence
        let domain = command.domain
        let domainToken = (domainCommandSequences[domain] ?? 0) &+ 1
        let sentryTokenAtDispatch = domainCommandSequences[.sentry] ?? 0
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
        case .setSentry:
            sentryReconciliationTask?.cancel()
            sentryReconciliationTask = nil
            isAutoArmingSentry = false
        default:
            break
        }

        withAnimation(animation) {
            optimisticMutation(&state)
        }
        showToast(optimisticToast)

        let isAsyncCloudCar = isAsyncCloudTransport
        let dispatchID = UUID()

        let work: @MainActor () async -> Void = { [weak self] in
            guard let self else { return }
            defer {
                self.inFlightDispatchTasks.removeValue(forKey: dispatchID)
                if self.vehicleContextEpoch == contextEpoch,
                   self.domainCommandSequences[domain] == domainToken {
                    self.inFlightDomains.remove(domain)
                    if domain == .travelPlan && self.pendingTravelPlanResync {
                        self.pendingTravelPlanResync = false
                        Task { @MainActor [weak self] in
                            guard let self, self.vehicleContextEpoch == contextEpoch else { return }
                            _ = self.pruneAndSyncFutureTrips(forcePush: false)
                        }
                    }
                }
            }
            guard !Task.isCancelled, self.vehicleContextEpoch == contextEpoch else { return }
            if VehicleCommandReconciliation.shouldSerializeDomain(domain),
               self.domainCommandSequences[domain] != domainToken {
                return
            }
            do {
                let result: (state: VehicleState, receipt: CommandReceipt)
                do {
                    result = try await self.activeClient.sendCommand(command, vin: targetVIN)
                } catch ZeekrAPIError.sessionExpired where isAsyncCloudCar && (self.connectionProfile.hasCredentials || !(self.activeSession?.refreshToken.isEmpty ?? true)) {
                    _ = try await self.reauthenticateIfNeeded()
                    guard !Task.isCancelled,
                          self.vehicleContextEpoch == contextEpoch,
                          self.domainCommandSequences[domain] == domainToken
                    else { return }
                    result = try await self.activeClient.sendCommand(command, vin: targetVIN)
                }
                guard !Task.isCancelled,
                      self.vehicleContextEpoch == contextEpoch,
                      self.activeVIN == targetVIN
                else { return }
                self.lastConnectionError = nil

                let isLatestForDomain = (self.domainCommandSequences[domain] == domainToken)

                if isAsyncCloudCar {
                    guard isLatestForDomain else { return }
                    await onAccepted?(result.state, sequenceToken, domainToken)
                    if !usesCustomReconciliation {
                        if case .setSentry = command {
                            if case .setSentry(armed: false) = command {
                                self.recordManualSentryDisarmEpisodeIfNeeded(for: self.state, vin: targetVIN)
                            }
                            self.scheduleSentryReconciliation(
                                for: command,
                                targetVIN: targetVIN,
                                contextEpoch: contextEpoch,
                                sentryDomainToken: domainToken,
                                sequenceToken: sequenceToken,
                                animation: animation
                            )
                        } else if self.commandSequence == sequenceToken {
                            self.schedulePostCommandReconciliation(
                                for: command,
                                targetVIN: targetVIN,
                                contextEpoch: contextEpoch,
                                sequenceToken: sequenceToken,
                                animation: animation
                            )
                        }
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
                            VehicleCommandReconciliation.applyDomainState(domain, to: &self.state, from: result.state)
                        }
                        if case .setSentry(armed: false) = command, !result.state.isSentryArmed {
                            self.recordManualSentryDisarmEpisodeIfNeeded(for: self.state, vin: targetVIN)
                        }
                        if command == .setLocked(true) || command == .setLocked(false) {
                            self.evaluateAutoSentryIfNeeded(for: self.state, hasFreshTelemetry: self.state.isFreshTelemetry)
                        }
                    }
                    if isLatestForDomain {
                        await onAccepted?(result.state, sequenceToken, domainToken)
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                guard self.vehicleContextEpoch == contextEpoch,
                      self.domainCommandSequences[domain] == domainToken
                else { return }
                if case .setTravelPlan = command {
                    self.hasPendingAppOwnedTravelPlan = previousHadAppOwnedPlan
                }
                withAnimation(animation) {
                    VehicleCommandReconciliation.applyDomainState(domain, to: &self.state, from: previousState)
                    if case .setLocked(false) = command,
                       (self.domainCommandSequences[.sentry] ?? 0) == sentryTokenAtDispatch,
                       !self.inFlightDomains.contains(.sentry) {
                        self.state.isSentryArmed = previousState.isSentryArmed
                    }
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

        if VehicleCommandReconciliation.shouldSerializeDomain(domain) {
            let task = enqueueDomainOperation(for: domain, operation: work)
            inFlightDispatchTasks[dispatchID] = task
        } else {
            let task = Task { @MainActor in
                await work()
            }
            inFlightDispatchTasks[dispatchID] = task
        }
    }

    private func scheduleSentryReconciliation(
        for command: VehicleCommand,
        targetVIN: String,
        contextEpoch: UInt64,
        sentryDomainToken: UInt64,
        sequenceToken: UInt64,
        animation: Animation
    ) {
        sentryReconciliationTask?.cancel()
        let delays = reconciliationDelaysNanosecondsOverride ?? [3_000_000_000, 6_000_000_000, 10_000_000_000]

        sentryReconciliationTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.vehicleContextEpoch == contextEpoch,
                   self.domainCommandSequences[.sentry] == sentryDomainToken {
                    self.sentryReconciliationTask = nil
                }
            }
            for (index, delayNs) in delays.enumerated() {
                try? await Task.sleep(nanoseconds: delayNs)
                guard !Task.isCancelled,
                      self.vehicleContextEpoch == contextEpoch,
                      self.activeVIN == targetVIN,
                      self.domainCommandSequences[.sentry] == sentryDomainToken
                else { return }

                let isFinalAttempt = (index == delays.count - 1)
                self.activeBackgroundPollCount += 1
                let fetched: VehicleState?
                do {
                    fetched = try await self.fetchCurrentVehicleStatus(vin: targetVIN, forceFresh: true)
                } catch {
                    fetched = nil
                }
                if self.vehicleContextEpoch == contextEpoch {
                    self.activeBackgroundPollCount = max(0, self.activeBackgroundPollCount - 1)
                }

                guard !Task.isCancelled,
                      self.vehicleContextEpoch == contextEpoch,
                      self.activeVIN == targetVIN,
                      self.domainCommandSequences[.sentry] == sentryDomainToken
                else { return }

                guard let latest = fetched else {
                    if isFinalAttempt { return }
                    continue
                }

                let converged = VehicleCommandReconciliation.stateMatchesCommand(latest, command: command)
                if converged || isFinalAttempt {
                    var resolvedLatest = latest
                    self.applyCachedLocalityAndResolveIfNeeded(to: &resolvedLatest)
                    self.applyPendingTargetTempIfNeeded(to: &resolvedLatest)
                    if self.commandSequence == sequenceToken {
                        self.preserveInFlightDomains(into: &resolvedLatest, excluding: .sentry)
                        let previous = self.state
                        withAnimation(animation) {
                            self.state = resolvedLatest
                            self.syncCameraAngleIfNeeded(for: resolvedLatest, previous: previous)
                        }
                        self.lastSyncedAt = Date()
                    } else {
                        withAnimation(animation) {
                            VehicleCommandReconciliation.applyDomainState(.sentry, to: &self.state, from: resolvedLatest)
                        }
                    }
                    if case .setSentry(armed: false) = command, !resolvedLatest.isSentryArmed {
                        self.recordManualSentryDisarmEpisodeIfNeeded(for: resolvedLatest, vin: targetVIN)
                    }
                    if converged {
                        self.showToast("Synced with Zeekr 7X")
                    }
                    return
                }
            }
        }
    }

    private func preserveInFlightDomains(into candidate: inout VehicleState, excluding completedDomain: CommandDomain?) {
        for domain in inFlightDomains where domain != completedDomain {
            VehicleCommandReconciliation.applyDomainState(domain, to: &candidate, from: state)
        }
        if completedDomain != .climate && pendingClimateNotificationTargetTempC != nil {
            VehicleCommandReconciliation.applyDomainState(.climate, to: &candidate, from: state)
        }
        if pendingAutoBatteryPreconditioning {
            candidate.isBatteryPreconditioningActive = state.isBatteryPreconditioningActive
        }
    }

    private func scheduleClimateChainReconciliation(
        targetTempC: Double,
        startToken: UInt64,
        contextEpoch: UInt64,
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
                guard !Task.isCancelled,
                      self.climateStartSequence == startToken,
                      self.vehicleContextEpoch == contextEpoch,
                      self.activeVIN == targetVIN
                else { return }

                let isFinalAttempt = (index == delays.count - 1)
                self.activeBackgroundPollCount += 1
                let fetched: VehicleState?
                do {
                    fetched = try await self.fetchCurrentVehicleStatus(vin: targetVIN, forceFresh: true)
                } catch {
                    fetched = nil
                }
                if self.vehicleContextEpoch == contextEpoch {
                    self.activeBackgroundPollCount = max(0, self.activeBackgroundPollCount - 1)
                }

                guard !Task.isCancelled,
                      self.climateStartSequence == startToken,
                      self.vehicleContextEpoch == contextEpoch,
                      self.activeVIN == targetVIN
                else { return }
                guard let latest = fetched else {
                    if isFinalAttempt {
                        self.pendingClimateNotificationTargetTempC = nil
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

                    let pendingNotifyTemp = self.pendingClimateNotificationTargetTempC
                    self.pendingClimateNotificationTargetTempC = nil

                    let noConcurrentCommands = (self.commandSequence == sequenceToken)
                    if noConcurrentCommands {
                        self.preserveInFlightDomains(into: &resolvedLatest, excluding: .climate)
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
                                VehicleCommandReconciliation.applyDomainState(.climate, to: &self.state, from: resolvedLatest)
                            }
                            if batteryMatchesToken {
                                VehicleCommandReconciliation.applyDomainState(.batteryPreconditioning, to: &self.state, from: resolvedLatest)
                            }
                        }
                        self.lastSyncedAt = Date()
                    }

                    if let notifyTemp = pendingNotifyTemp {
                        let notifySnapshot = noConcurrentCommands ? resolvedLatest : self.state
                        if notifySnapshot.isClimateActive {
                            await self.postClimateNotificationIfAuthorized(for: notifySnapshot, targetTempC: notifyTemp)
                        }
                    }
                    if noConcurrentCommands && self.activeVIN == targetVIN {
                        self.evaluateAutoSentryIfNeeded(for: resolvedLatest, hasFreshTelemetry: resolvedLatest.isFreshTelemetry)
                    }
                    return
                }
            }
        }
    }

    private func schedulePostCommandReconciliation(
        for command: VehicleCommand,
        targetVIN: String,
        contextEpoch: UInt64,
        sequenceToken: UInt64,
        animation: Animation
    ) {
        postCommandSyncTask?.cancel()
        let defaultDelays: [UInt64]
        if VehicleCommandReconciliation.isOneShotCommand(command) {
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
                guard !Task.isCancelled,
                      self.vehicleContextEpoch == contextEpoch,
                      self.activeVIN == targetVIN,
                      self.commandSequence == sequenceToken
                else { return }

                let isFinalAttempt = (index == delays.count - 1)
                self.activeBackgroundPollCount += 1
                let fetched: VehicleState?
                do {
                    fetched = try await self.fetchCurrentVehicleStatus(vin: targetVIN, forceFresh: true)
                } catch {
                    fetched = nil
                }
                if self.vehicleContextEpoch == contextEpoch {
                    self.activeBackgroundPollCount = max(0, self.activeBackgroundPollCount - 1)
                }

                guard !Task.isCancelled,
                      self.vehicleContextEpoch == contextEpoch,
                      self.activeVIN == targetVIN,
                      self.commandSequence == sequenceToken
                else { return }
                guard let latest = fetched else {
                    if isFinalAttempt { return }
                    continue
                }

                let converged = VehicleCommandReconciliation.stateMatchesCommand(latest, command: command)
                if converged || isFinalAttempt {
                    var resolvedLatest = latest
                    self.applyCachedLocalityAndResolveIfNeeded(to: &resolvedLatest)
                    self.applyPendingTargetTempIfNeeded(to: &resolvedLatest)
                    self.preserveInFlightDomains(into: &resolvedLatest, excluding: command.domain)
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
                    self.updateConfirmedCarTripSyncFromTelemetry(latest)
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

    private func syncCameraAngleIfNeeded(for latest: VehicleState, previous: VehicleState) {
        let transition = VehicleStateMachine.transition(
            from: previous,
            currentAngle: cameraAngle,
            event: .telemetryReceived(latest),
            hasSyncedBefore: lastSyncedAt != nil
        )
        cameraAngle = transition.nextCameraAngle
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
