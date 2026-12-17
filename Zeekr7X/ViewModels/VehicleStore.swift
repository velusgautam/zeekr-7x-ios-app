import Foundation
import Observation
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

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
    private var toastDismissTask: Task<Void, Never>?
    private var postCommandSyncTask: Task<Void, Never>?
    private var geocodeTask: Task<Void, Never>?
    private var resolvedLocalityCache: [String: String] = [:]
    private var commandSequence: UInt64 = 0
    private var pendingAutoBatteryPreconditioning: Bool = false

    private static let maxDiagnosticsCount = 50
    private static let persistedThemeKey = "zeekr7x.selectedThemeMode"
    private static let futureTripsStorageKey = "zeekr7x.futureTripSchedules"
    private static let futureTripsMasterKey = "zeekr7x.futureTripsMasterEnabled"
    private static let lastSyncedCarTripSignatureKey = "zeekr7x.lastSyncedCarTripSignature"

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
        initialState: VehicleState = .defaultMock
    ) {
        self.state = initialState
        self.mockClient = MockZeekrAPIClient(initialState: initialState)
        self.injectedClient = apiClient

        if apiClient == nil {
            if let savedRaw = UserDefaults.standard.string(forKey: Self.persistedThemeKey),
               let savedTheme = NordicThemeMode(rawValue: savedRaw)
            {
                self.themeMode = savedTheme
                self.hasManualThemeOverride = true
            } else {
                #if canImport(UIKit)
                let isLightSystem = UITraitCollection.current.userInterfaceStyle == .light
                self.themeMode = isLightSystem ? .frost : .night
                #endif
            }

            var loadedProfile = ZeekrKeychainStore.shared.loadProfile()
            var profileNeedsSave = false
            if loadedProfile.mode != .liveEU {
                loadedProfile.mode = .liveEU
                profileNeedsSave = true
            }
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
                try? ZeekrKeychainStore.shared.saveProfile(loadedProfile)
            }
            self.connectionProfile = loadedProfile
            self.activeSession = ZeekrKeychainStore.shared.loadSession()
            self.futureTripsMasterEnabled = UserDefaults.standard.object(forKey: Self.futureTripsMasterKey) as? Bool ?? true
            self.futureTrips = Self.loadAndPrunePersistedFutureTrips()
            self.automationSettings = AutomationSettings.load()
            self.sentryLockEpisode = SentryLockEpisode.load()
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
        connectionProfile = profile
        persistProfile(profile)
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

        let credentials = ZeekrCredentials(
            email: connectionProfile.email.trimmingCharacters(in: .whitespacesAndNewlines),
            password: connectionProfile.password,
            countryCode: {
                let code = connectionProfile.countryCode
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .uppercased()
                return code.isEmpty ? "SE" : code
            }()
        )

        Task { [weak self] in
            guard let self else { return }
            defer { self.isAuthenticating = false }

            do {
                let client = self.activeClient
                let session = try await client.authenticate(credentials: credentials)
                self.activeSession = session
                do {
                    try ZeekrKeychainStore.shared.saveSession(session)
                } catch {
                    self.lastConnectionError = error.localizedDescription
                }
                self.rebuildClients()

                let authedClient = self.activeClient
                let vehicles = try await authedClient.fetchVehicleList()
                self.discoveredVehicles = vehicles

                if self.connectionProfile.vin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   let firstVehicle = vehicles.first {
                    self.connectionProfile.vin = firstVehicle.vin
                    self.persistProfile(self.connectionProfile)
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

    public func signOut() {
        triggerLightHaptic()
        postCommandSyncTask?.cancel()
        postCommandSyncTask = nil
        pendingAutoBatteryPreconditioning = false
        geocodeTask?.cancel()
        geocodeTask = nil
        activeSession = nil
        discoveredVehicles = []
        lastConnectionError = nil
        sentryLockEpisode = nil
        if injectedClient == nil {
            SentryLockEpisode.save(nil)
        }
        ZeekrKeychainStore.shared.clearSession()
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
        guard injectedClient == nil else { return }
        do {
            try ZeekrKeychainStore.shared.saveProfile(profile)
        } catch {
            lastConnectionError = error.localizedDescription
        }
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
        UserDefaults.standard.set(mode.rawValue, forKey: Self.persistedThemeKey)
        withAnimation(NordicAnimation.themeTransition) {
            themeMode = mode
        }
        showToast("\(mode.rawValue) Theme")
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
            do {
                var latest = try await self.fetchCurrentVehicleStatus(forceFresh: false)
                self.applyCachedLocalityAndResolveIfNeeded(to: &latest)
                let previous = self.state
                self.state = latest
                self.syncCameraAngleIfNeeded(for: latest, previous: previous)
                self.lastSyncedAt = Date()
                self.lastConnectionError = nil
                self.evaluateAutoSentryIfNeeded(for: latest, hasFreshTelemetry: true)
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
            do {
                let session = try await client.authenticate(
                    credentials: ZeekrCredentials(
                        email: self.connectionProfile.email,
                        password: self.connectionProfile.password,
                        countryCode: self.connectionProfile.countryCode
                    )
                )
                self.activeSession = session
                try? ZeekrKeychainStore.shared.saveSession(session)

                self.initialLoadStatus = "Syncing Zeekr 7X Telemetry…"
                if self.connectionProfile.vin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let vehicles = try await client.fetchVehicleList()
                    self.discoveredVehicles = vehicles
                    if let first = vehicles.first {
                        self.connectionProfile.vin = first.vin
                        self.persistProfile(self.connectionProfile)
                    }
                }
                var latest = try await client.fetchVehicleStatus(vin: self.activeVIN, forceFresh: false)
                self.applyCachedLocalityAndResolveIfNeeded(to: &latest)
                let previous = self.state
                self.state = latest
                self.syncCameraAngleIfNeeded(for: latest, previous: previous)
                self.lastSyncedAt = Date()
                self.lastConnectionError = nil
                self.evaluateAutoSentryIfNeeded(for: latest, hasFreshTelemetry: true)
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
        guard !isSyncing else { return }
        isSyncing = true
        if !silent {
            triggerLightHaptic()
        }
        let shouldForceFresh = forceFresh ?? !silent

        Task { [weak self] in
            guard let self else { return }
            defer { self.isSyncing = false }
            do {
                var latest = try await self.fetchCurrentVehicleStatus(forceFresh: shouldForceFresh)
                self.applyCachedLocalityAndResolveIfNeeded(to: &latest)
                let previous = self.state
                withAnimation(NordicAnimation.nordicEase(duration: 0.35)) {
                    self.state = latest
                    self.syncCameraAngleIfNeeded(for: latest, previous: previous)
                }
                self.lastSyncedAt = Date()
                self.lastConnectionError = nil
                if !silent {
                    self.showToast("Telemetry Synced")
                }
                self.evaluateAutoSentryIfNeeded(for: latest, hasFreshTelemetry: true)
            } catch {
                switch self.connectionProfile.mode {
                case .liveEU:
                    self.lastConnectionError = error.localizedDescription
                    if !silent {
                        self.showToast("EU Sync Failed · Check Diagnostics")
                    }
                case .demo:
                    if !silent {
                        self.showToast("Sync Failed · Using Cached Telemetry")
                    }
                }
            }
        }
    }

    /// Async refresh helper suitable for SwiftUI `.refreshable` pull-to-refresh gestures.
    public func refreshStatusAsync(forceFresh: Bool = true) async {
        guard !isSyncing else { return }
        isSyncing = true
        triggerLightHaptic()
        defer { isSyncing = false }

        do {
            var latest = try await fetchCurrentVehicleStatus(forceFresh: forceFresh)
            applyCachedLocalityAndResolveIfNeeded(to: &latest)
            let previous = state
            withAnimation(NordicAnimation.nordicEase(duration: 0.35)) {
                state = latest
                syncCameraAngleIfNeeded(for: latest, previous: previous)
            }
            lastSyncedAt = Date()
            lastConnectionError = nil
            showToast("Telemetry Synced")
            evaluateAutoSentryIfNeeded(for: latest, hasFreshTelemetry: true)
        } catch {
            if connectionProfile.mode != .demo {
                lastConnectionError = error.localizedDescription
            }
            showToast("Sync Failed · Check Diagnostics")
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
        let nextLocked = !state.isLocked
        triggerMediumHaptic()
        focusCameraAngle(.front34)
        triggerDRLFlash()

        dispatch(
            .setLocked(nextLocked),
            optimisticToast: nextLocked ? "Zeekr 7X Locked" : "Zeekr 7X Unlocked"
        ) { state in
            state.isLocked = nextLocked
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
        let nextArmed = !state.isSentryArmed
        if nextArmed && !state.isLocked {
            triggerLightHaptic()
            showToast("Lock Zeekr 7X first to arm Sentry Mode")
            return
        }
        triggerMediumHaptic()
        focusCameraAngle(.front34)

        dispatch(
            .setSentry(armed: nextArmed),
            optimisticToast: nextArmed ? "Sentry Mode Armed · 360° Active" : "Sentry Mode Disarmed"
        ) { state in
            state.isSentryArmed = nextArmed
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
            let hasFresh = (lastSyncedAt != nil || connectionProfile.mode == .demo || injectedClient != nil)
            evaluateAutoSentryIfNeeded(for: state, hasFreshTelemetry: hasFresh)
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
        guard injectedClient == nil else { return }
        for zone in automationSettings.trustedZones where zone.address == nil {
            resolveAddressForTrustedZone(id: zone.id, latitude: zone.latitude, longitude: zone.longitude)
        }
    }

    private func resolveAddressForTrustedZone(id: UUID, latitude: Double, longitude: Double) {
        guard injectedClient == nil,
              VehicleAutomationPolicy.isValidCoordinate(latitude: latitude, longitude: longitude)
        else {
            return
        }
        Task { [weak self] in
            guard let resolved = await VehicleLocationResolver.reverseGeocode(
                latitude: latitude,
                longitude: longitude
            ) else {
                return
            }
            guard let self,
                  let index = self.automationSettings.trustedZones.firstIndex(where: { $0.id == id })
            else {
                return
            }
            let current = self.automationSettings.trustedZones[index]
            guard abs(current.latitude - latitude) < 1e-6,
                  abs(current.longitude - longitude) < 1e-6,
                  current.address == nil
            else {
                return
            }
            self.automationSettings.trustedZones[index].address = resolved
            self.persistAutomationSettingsIfNeeded()
        }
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
        guard injectedClient == nil else { return }
        automationSettings.save()
    }

    private func persistSentryLockEpisodeIfNeeded(_ episode: SentryLockEpisode?) {
        sentryLockEpisode = episode
        guard injectedClient == nil else { return }
        SentryLockEpisode.save(episode)
    }

    private func maybeAutoPreconditionBatteryAndNotify(
        targetTempC: Double,
        extraEnabledItems: [String] = []
    ) {
        let hasFresh = (lastSyncedAt != nil || connectionProfile.mode == .demo || injectedClient != nil)
        let shouldPreheat = VehicleAutomationPolicy.shouldAutoPreconditionBattery(
            state: state,
            settings: automationSettings,
            hasFreshTelemetry: hasFresh
        )

        var enabledItems: [String] = ["Cabin Climate (\(String(format: "%.1f", targetTempC))°C)"]
        for item in extraEnabledItems where !enabledItems.contains(item) {
            enabledItems.append(item)
        }
        if state.isDefrostActive && !enabledItems.contains("Front & Mirror Defrost") {
            enabledItems.append("Front & Mirror Defrost")
        }
        if state.steeringWheelHeatLevel > 0 {
            let wheelItem = "Steering Wheel Heat (L\(state.steeringWheelHeatLevel))"
            if !enabledItems.contains(wheelItem) {
                enabledItems.append(wheelItem)
            }
        }
        for zone in SeatZone.allCases {
            let comfort = state.seatComfort(for: zone)
            if comfort != .off {
                let seatItem = "\(zone.displayName) Seat (\(comfort.displayLabel))"
                if !enabledItems.contains(seatItem) {
                    enabledItems.append(seatItem)
                }
            }
        }

        if shouldPreheat {
            let thresholdInt = Int(automationSettings.batteryPreconditioningThresholdC.rounded())
            let outsideFormatted = String(format: "%.1f", state.exteriorTempC)
            enabledItems.append("Battery Preconditioning (Outside \(outsideFormatted)°C < \(thresholdInt)°C)")
            state.isBatteryPreconditioningActive = true
            pendingAutoBatteryPreconditioning = true
            showToast("Climate + Battery Preconditioning On")

            let sequenceToken = commandSequence
            let isAsyncCloudCar = (injectedClient == nil && connectionProfile.mode == .liveEU)
            Task { [weak self] in
                guard let self else { return }
                do {
                    let result = try await self.activeClient.sendCommand(.setBatteryPreconditioning(true), vin: self.activeVIN)
                    if !isAsyncCloudCar {
                        self.state.isBatteryPreconditioningActive = result.state.isBatteryPreconditioningActive
                    }
                } catch {
                    self.pendingAutoBatteryPreconditioning = false
                    if self.commandSequence == sequenceToken {
                        self.state.isBatteryPreconditioningActive = false
                    }
                    if self.connectionProfile.mode == .liveEU {
                        self.lastConnectionError = error.localizedDescription
                    }
                }
            }
        }

        if automationSettings.notificationsEnabled {
            AutomationNotifier.shared.post(
                title: shouldPreheat ? "Climate & Battery Preconditioning On" : "Zeekr 7X Climate Enabled",
                lines: enabledItems,
                identifier: "zeekr7x.climate.\(UUID().uuidString)"
            )
        }
    }

    private func evaluateAutoSentryIfNeeded(for latest: VehicleState, hasFreshTelemetry: Bool) {
        if !latest.isLocked {
            if sentryLockEpisode != nil {
                persistSentryLockEpisodeIfNeeded(nil)
            }
            return
        }
        guard !isAutoArmingSentry else { return }

        let decision = VehicleAutomationPolicy.evaluateAutoSentry(
            state: latest,
            settings: automationSettings,
            previousEpisode: sentryLockEpisode,
            hasFreshTelemetry: hasFreshTelemetry
        )

        if decision.consumesEpisode {
            let episode = SentryLockEpisode(
                latitude: latest.location.latitude,
                longitude: latest.location.longitude
            )
            persistSentryLockEpisodeIfNeeded(episode)
        }

        guard decision == .arm else { return }

        isAutoArmingSentry = true
        state.isSentryArmed = true
        showToast("Sentry Mode Auto-Armed")

        let isAsyncCloudCar = (injectedClient == nil && connectionProfile.mode == .liveEU)
        let locality = latest.location.locality
        let notify = automationSettings.notificationsEnabled

        Task { [weak self] in
            guard let self else { return }
            defer { self.isAutoArmingSentry = false }
            do {
                let result = try await self.activeClient.sendCommand(.setSentry(armed: true), vin: self.activeVIN)
                if !isAsyncCloudCar {
                    self.state.isSentryArmed = result.state.isSentryArmed
                }
                if notify {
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
            } catch {
                self.persistSentryLockEpisodeIfNeeded(nil)
                self.state.isSentryArmed = false
                if self.connectionProfile.mode == .liveEU {
                    self.lastConnectionError = error.localizedDescription
                }
            }
        }
    }

    // MARK: - Climate & Cabin Comfort

    public func toggleClimate() {
        let nextActive = !state.isClimateActive
        let targetTemp = min(28.0, max(16.0, (state.driverTempC * 2.0).rounded() / 2.0))
        triggerMediumHaptic()
        focusCameraAngle(.front34)

        let command: VehicleCommand = nextActive
            ? .setTargetTemperature(celsius: targetTemp)
            : .setClimate(false)

        dispatch(
            command,
            optimisticToast: nextActive ? "Climate Preconditioning Active" : "Climate Off"
        ) { state in
            state.isClimateActive = nextActive
            if nextActive {
                state.driverTempC = targetTemp
                state.passengerTempC = targetTemp
                state.rearTempC = targetTemp
            }
        }

        if nextActive {
            maybeAutoPreconditionBatteryAndNotify(targetTempC: targetTemp)
        }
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
            withAnimation(NordicAnimation.nordicEase(duration: 0.2)) {
                state.driverTempC = clamped
                state.passengerTempC = clamped
                state.rearTempC = clamped
            }
            showToast("Cabin Target \(formatted)°C")
            return
        }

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
        let nextOpen = !state.isFrunkOpen
        triggerMediumHaptic()
        focusCameraAngle(.front34)

        dispatch(
            .setFrunk(open: nextOpen),
            optimisticToast: nextOpen ? "42 L Frunk Unlatched" : "Frunk Closed"
        ) { state in
            state.isFrunkOpen = nextOpen
        }
    }

    public func toggleTailgate() {
        let nextOpen = !state.isTailgateOpen
        triggerMediumHaptic()
        focusCameraAngle(.rear34)

        dispatch(
            .setTailgate(open: nextOpen),
            optimisticToast: nextOpen ? "539 L Power Tailgate Opening" : "Tailgate Closing"
        ) { state in
            state.isTailgateOpen = nextOpen
        }
    }

    public func toggleWindowsVented() {
        let nextVented = !state.isWindowsVented
        triggerLightHaptic()
        focusCameraAngle(nextVented ? .side : .front34)

        dispatch(
            .setWindowsVented(nextVented),
            optimisticToast: nextVented ? "Windows Vented 15%" : "All Windows Closed"
        ) { state in
            state.isWindowsVented = nextVented
        }
    }

    public func togglePanoramicSunshade() {
        let nextClosed = !state.isPanoramicSunshadeClosed
        triggerLightHaptic()
        focusCameraAngle(.rear34)

        dispatch(
            .setPanoramicSunshade(closed: nextClosed),
            optimisticToast: nextClosed ? "Panoramic Sunshade Closing" : "Panoramic Sunshade Opening"
        ) { state in
            state.isPanoramicSunshadeClosed = nextClosed
        }
    }

    // MARK: - 800V Charging & Energy

    public func toggleChargePort() {
        let nextOpen = !state.isChargePortOpen
        triggerLightHaptic()

        if nextOpen {
            withAnimation(NordicAnimation.nordicEase(duration: 0.32)) {
                cameraAngle = .rear34
            }
        }

        dispatch(
            .setChargePort(open: nextOpen),
            optimisticToast: nextOpen ? "Charge Port Opened" : "Charge Port Closed"
        ) { state in
            state.isChargePortOpen = nextOpen
        }
    }

    public func toggleCharging() {
        let nextActive = !state.isCharging
        triggerMediumHaptic()

        if nextActive {
            withAnimation(NordicAnimation.nordicEase(duration: 0.32)) {
                cameraAngle = .rear34
            }
        }

        let toast: String
        if nextActive {
            toast = state.isPluggedIn ? "Restarting Charge Session" : "Starting Charge Session"
        } else {
            toast = "Stopping Charge Session"
        }

        dispatch(
            .setCharging(active: nextActive),
            optimisticToast: toast
        ) { state in
            state.isCharging = nextActive
            if nextActive {
                state.isPluggedIn = true
                state.isChargePortOpen = true
            }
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

    public func setTravelPlan(_ plan: TravelSchedulePlan) {
        triggerSelectionHaptic()

        dispatch(
            .setTravelPlan(plan),
            optimisticToast: plan.isEnabled
                ? "Scheduled Trip: \(plan.dayLabel) \(plan.departureTime)"
                : "Scheduled Trip Off"
        ) { state in
            state.travelPlan = plan
        }
    }

    // MARK: - Unlimited Future Trip Queue + Rolling 7-Day Car Promotion

    public var hasPendingFutureTrips: Bool {
        !futureTrips.isEmpty
    }

    public var nextUpcomingTrip: FutureTripSchedule? {
        let now = Date()
        return futureTrips
            .filter { $0.isEnabled && !$0.isExpired(relativeTo: now) }
            .sorted { $0.nextOccurrence(relativeTo: now) < $1.nextOccurrence(relativeTo: now) }
            .first
    }

    public func isTripArmedOnCar(_ trip: FutureTripSchedule, now: Date = Date()) -> Bool {
        guard futureTripsMasterEnabled,
              trip.isEnabled,
              !trip.isExpired(relativeTo: now),
              trip.isWithinCarWindow(relativeTo: now)
        else {
            return false
        }

        let inWindowSorted = futureTrips
            .filter { $0.isEnabled && !$0.isExpired(relativeTo: now) && $0.isWithinCarWindow(relativeTo: now) }
            .sorted { $0.nextOccurrence(relativeTo: now) < $1.nextOccurrence(relativeTo: now) }

        guard let winnerForWeekday = inWindowSorted.first(where: { $0.isoWeekdayString == trip.isoWeekdayString }) else {
            return false
        }
        return winnerForWeekday.id == trip.id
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

        let didPush = pruneAndSyncFutureTrips(forcePush: true)
        if !didPush && !entry.isWithinCarWindow() {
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
        UserDefaults.standard.set(enabled, forKey: Self.futureTripsMasterKey)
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
        let lastSignature = UserDefaults.standard.string(forKey: Self.lastSyncedCarTripSignatureKey)

        guard let plan else {
            return false
        }

        if forcePush || signature != lastSignature {
            UserDefaults.standard.set(signature, forKey: Self.lastSyncedCarTripSignatureKey)
            setTravelPlan(plan)
            return true
        }
        return false
    }

    public func runBackgroundTripSync() async {
        let now = Date()
        let beforeCount = futureTrips.count
        futureTrips.removeAll { $0.isExpired(relativeTo: now) }
        futureTrips.sort { $0.nextOccurrence(relativeTo: now) < $1.nextOccurrence(relativeTo: now) }
        if futureTrips.count != beforeCount {
            persistFutureTrips()
        }

        let (plan, signature) = buildCarTravelPlanFromQueue(now: now)
        let lastSignature = UserDefaults.standard.string(forKey: Self.lastSyncedCarTripSignatureKey)
        guard let plan, signature != lastSignature else { return }

        if injectedClient == nil, connectionProfile.mode == .liveEU {
            if activeSession == nil || (activeSession?.isExpired ?? true) {
                guard connectionProfile.hasCredentials && connectionProfile.hasSigningKeys else { return }
                rebuildClients()
                guard let client = liveClient else { return }
                guard let session = try? await client.authenticate(
                    credentials: ZeekrCredentials(
                        email: connectionProfile.email,
                        password: connectionProfile.password,
                        countryCode: connectionProfile.countryCode
                    )
                ) else {
                    return
                }
                activeSession = session
                try? ZeekrKeychainStore.shared.saveSession(session)
            }
        }

        do {
            let result = try await activeClient.sendCommand(.setTravelPlan(plan), vin: activeVIN)
            state = result.state
            UserDefaults.standard.set(signature, forKey: Self.lastSyncedCarTripSignatureKey)
        } catch {
            // Leave signature unchanged so the next refresh or foreground pass retries automatically.
        }
    }

    private func buildCarTravelPlanFromQueue(now: Date = Date()) -> (plan: TravelSchedulePlan?, signature: String) {
        let hadArmedPlan = !(UserDefaults.standard.string(forKey: Self.lastSyncedCarTripSignatureKey) ?? "").isEmpty
            && UserDefaults.standard.string(forKey: Self.lastSyncedCarTripSignatureKey) != "OFF"

        let inWindowSorted = futureTrips
            .filter { $0.isEnabled && !$0.isExpired(relativeTo: now) && $0.isWithinCarWindow(relativeTo: now) }
            .sorted { $0.nextOccurrence(relativeTo: now) < $1.nextOccurrence(relativeTo: now) }

        guard futureTripsMasterEnabled, let soonest = inWindowSorted.first else {
            if hadArmedPlan || futureTrips.isEmpty && !futureTripsMasterEnabled {
                var offPlan = state.travelPlan
                offPlan.isEnabled = false
                offPlan.scheduleList = []
                offPlan.scheduledTimeMs = ""
                return (offPlan, "OFF")
            }
            if !futureTrips.isEmpty {
                var offPlan = state.travelPlan
                offPlan.isEnabled = false
                offPlan.scheduleList = []
                offPlan.scheduledTimeMs = ""
                return (offPlan, "OFF")
            }
            return (nil, "OFF")
        }

        // Deduplicate by ISO weekday ("1"..."7"), preserving the soonest departure per weekday.
        var seenDays = Set<String>()
        var slots: [TravelScheduleSlot] = []
        for trip in inWindowSorted {
            let day = trip.isoWeekdayString
            guard !seenDays.contains(day) else { continue }
            seenDays.insert(day)
            slots.append(
                TravelScheduleSlot(
                    day: day,
                    startTime: trip.timeHHMM,
                    timerActivation: "1"
                )
            )
        }

        let hasAnyOption = soonest.batteryPreconditioning || soonest.acPreconditioning || soonest.steeringWheelHeating
        let soonestOccurrence = soonest.nextOccurrence(relativeTo: now)
        let soonestMs = String(Int64(soonestOccurrence.timeIntervalSince1970 * 1000.0))

        let plan = TravelSchedulePlan(
            isEnabled: hasAnyOption,
            dayLabel: soonest.formattedDateLabel,
            departureTime: soonest.timeHHMM,
            scheduledTimeMs: soonestMs,
            batteryPreconditioning: soonest.batteryPreconditioning,
            acPreconditioning: soonest.acPreconditioning,
            steeringWheelHeating: soonest.steeringWheelHeating,
            scheduleList: slots,
            timerId: state.travelPlan.timerId.isEmpty ? "4" : state.travelPlan.timerId
        )

        let slotSig = slots.map { "\($0.day)@\($0.startTime)" }.joined(separator: ",")
        let sig = "\(plan.isEnabled)|\(slotSig)|b\(plan.batteryPreconditioning)|a\(plan.acPreconditioning)|w\(plan.steeringWheelHeating)"
        return (plan, sig)
    }

    private func persistFutureTrips() {
        guard injectedClient == nil else { return }
        if let data = try? JSONEncoder().encode(futureTrips) {
            UserDefaults.standard.set(data, forKey: Self.futureTripsStorageKey)
        }
    }

    private static func loadAndPrunePersistedFutureTrips() -> [FutureTripSchedule] {
        guard let data = UserDefaults.standard.data(forKey: Self.futureTripsStorageKey),
              let decoded = try? JSONDecoder().decode([FutureTripSchedule].self, from: data)
        else {
            return []
        }
        let now = Date()
        let active = decoded
            .filter { !$0.isExpired(relativeTo: now) }
            .sorted { $0.nextOccurrence(relativeTo: now) < $1.nextOccurrence(relativeTo: now) }
        if active.count != decoded.count, let reencoded = try? JSONEncoder().encode(active) {
            UserDefaults.standard.set(reencoded, forKey: Self.futureTripsStorageKey)
        }
        return active
    }

    // MARK: - Command Dispatch Pipeline

    private func dispatch(
        _ command: VehicleCommand,
        animation: Animation = NordicAnimation.nordicEase(duration: 0.3),
        optimisticToast: String,
        optimisticMutation: (inout VehicleState) -> Void
    ) {
        let previousState = state
        commandSequence &+= 1
        let sequenceToken = commandSequence
        postCommandSyncTask?.cancel()
        postCommandSyncTask = nil
        pendingAutoBatteryPreconditioning = false

        withAnimation(animation) {
            optimisticMutation(&state)
        }
        showToast(optimisticToast)

        let isAsyncCloudCar = (injectedClient == nil && connectionProfile.mode == .liveEU)

        Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await self.activeClient.sendCommand(command, vin: self.activeVIN)
                guard self.commandSequence == sequenceToken else { return }
                self.lastConnectionError = nil

                if isAsyncCloudCar {
                    // Keep optimistic UI while the vehicle TCU wakes, executes, and pushes
                    // updated telemetry back to Zeekr EU cloud; reconcile on a short backoff.
                    self.schedulePostCommandReconciliation(
                        for: command,
                        sequenceToken: sequenceToken,
                        animation: animation
                    )
                } else {
                    withAnimation(animation) {
                        self.state = result.state
                    }
                    self.lastSyncedAt = Date()
                    if !result.receipt.message.isEmpty && result.receipt.message != optimisticToast {
                        self.showToast(result.receipt.message)
                    }
                    if command == .setLocked(true) || command == .setLocked(false) {
                        self.evaluateAutoSentryIfNeeded(for: result.state, hasFreshTelemetry: true)
                    }
                }
            } catch {
                guard self.commandSequence == sequenceToken else { return }
                withAnimation(animation) {
                    self.state = previousState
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
    }

    /// Polls live vehicle telemetry after an accepted cloud command using short backoff
    /// intervals (`3s -> 6s -> 10s`), stopping early as soon as the vehicle reports the
    /// expected post-command state, or reconciling to true vehicle state on the final attempt.
    private func schedulePostCommandReconciliation(
        for command: VehicleCommand,
        sequenceToken: UInt64,
        animation: Animation
    ) {
        postCommandSyncTask?.cancel()
        let delaysSeconds: [UInt64] = Self.isOneShotCommand(command) ? [3] : [3, 6, 10]

        postCommandSyncTask = Task { [weak self] in
            guard let self else { return }
            for (index, delaySeconds) in delaysSeconds.enumerated() {
                try? await Task.sleep(nanoseconds: delaySeconds * 1_000_000_000)
                guard !Task.isCancelled, self.commandSequence == sequenceToken else { return }

                let isFinalAttempt = (index == delaysSeconds.count - 1)
                self.isSyncing = true
                let fetched: VehicleState?
                do {
                    fetched = try await self.fetchCurrentVehicleStatus(forceFresh: true)
                } catch {
                    fetched = nil
                }
                self.isSyncing = false

                guard !Task.isCancelled, self.commandSequence == sequenceToken else { return }
                guard let latest = fetched else {
                    if isFinalAttempt { return }
                    continue
                }

                let batteryConverged = !self.pendingAutoBatteryPreconditioning || latest.isBatteryPreconditioningActive
                let converged = Self.stateMatchesCommand(latest, command: command) && batteryConverged
                if converged || isFinalAttempt {
                    self.pendingAutoBatteryPreconditioning = false
                    var resolvedLatest = latest
                    self.applyCachedLocalityAndResolveIfNeeded(to: &resolvedLatest)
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
                    self.evaluateAutoSentryIfNeeded(for: resolvedLatest, hasFreshTelemetry: true)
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
        if state.isTailgateOpen {
            return .rear34
        }
        if state.isCharging || state.isPluggedIn || state.isChargePortOpen {
            return .rear34
        }
        if state.isFrunkOpen {
            return .front34
        }
        if state.isWindowsVented {
            return .side
        }
        if state.isPanoramicSunshadeClosed {
            return .rear34
        }
        return .front34
    }

    private func syncCameraAngleIfNeeded(for latest: VehicleState, previous: VehicleState) {
        if lastSyncedAt == nil {
            cameraAngle = Self.bestCameraAngle(for: latest)
            return
        }

        let wasShowingPort = previous.isCharging || previous.isPluggedIn || previous.isChargePortOpen
        let nowShowingPort = latest.isCharging || latest.isPluggedIn || latest.isChargePortOpen
        if nowShowingPort && !wasShowingPort {
            cameraAngle = .rear34
        } else if latest.isTailgateOpen != previous.isTailgateOpen {
            cameraAngle = latest.isTailgateOpen ? .rear34 : Self.bestCameraAngle(for: latest)
        } else if latest.isFrunkOpen != previous.isFrunkOpen {
            cameraAngle = latest.isFrunkOpen ? .front34 : Self.bestCameraAngle(for: latest)
        } else if latest.isWindowsVented != previous.isWindowsVented {
            cameraAngle = latest.isWindowsVented ? .side : Self.bestCameraAngle(for: latest)
        } else if latest.isPanoramicSunshadeClosed != previous.isPanoramicSunshadeClosed {
            cameraAngle = latest.isPanoramicSunshadeClosed ? .rear34 : Self.bestCameraAngle(for: latest)
        } else if !nowShowingPort && wasShowingPort {
            cameraAngle = Self.bestCameraAngle(for: latest)
        }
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
            return state.chargingPlan.isEnabled == plan.isEnabled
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
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
        #endif
    }

    private func triggerMediumHaptic() {
        #if canImport(UIKit)
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
        #endif
    }

    private func triggerSelectionHaptic() {
        #if canImport(UIKit)
        let generator = UISelectionFeedbackGenerator()
        generator.selectionChanged()
        #endif
    }
}
