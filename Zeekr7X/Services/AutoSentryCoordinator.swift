import Foundation

// MARK: - Shared Per-VIN Auto-Sentry Coordinator

/// Serializes Shortcut/AppIntent Auto-Sentry checks per VIN (and serializes auth/VIN discovery)
/// so concurrent invocations cannot double-login, race on rotating refresh tokens, or both read
/// the same unhandled lock episode and send duplicate arm commands or notifications.
public actor AutoSentryCoordinator {
    public static let shared = AutoSentryCoordinator()

    public static let defaultCooldownSeconds: TimeInterval = 60
    public static let accountContextGenerationKey = "zeekr7x.accountContextGeneration"

    public static func currentAccountContextGeneration(in defaults: UserDefaults = .standard) -> Int {
        defaults.integer(forKey: accountContextGenerationKey)
    }

    public static func bumpAccountContextGeneration(in defaults: UserDefaults = .standard) {
        let next = defaults.integer(forKey: accountContextGenerationKey) &+ 1
        defaults.set(next, forKey: accountContextGenerationKey)
    }

    public enum Outcome: Equatable, Sendable {
        case disabled
        case demoMode
        case missingSigningKeys
        case signedOut
        case missingVIN
        case vehicleChanged
        case cooldownActive
        case unlocked
        case lockStatusUnavailable
        case locationUnavailable
        case alreadyHandled
        case alreadyArmed
        case insideTrustedZone
        case armedAndConfirmed
        case commandSentPendingConfirmation
    }

    private struct AccountContextInvalidatedError: Error {}

    private enum BootstrapResult {
        case early(Outcome)
        case ready(
            vin: String,
            profile: ZeekrConnectionProfile,
            session: ZeekrSession?,
            client: any ZeekrAPIClientProtocol,
            accountGeneration: Int
        )
    }

    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, Error>
    }

    private var authInFlight = false
    private var authWaiters: [Waiter] = []
    private var inFlightVINs: Set<String> = []
    private var waitersByVIN: [String: [Waiter]] = [:]
    private var lastInvocationByVIN: [String: Date] = [:]
    private let cooldownSeconds: TimeInterval
    private let lockRetryDelayNanoseconds: UInt64
    private let armPollDelaysNanoseconds: [UInt64]

    public init(
        cooldownSeconds: TimeInterval = AutoSentryCoordinator.defaultCooldownSeconds,
        lockRetryDelayNanoseconds: UInt64 = 5_000_000_000,
        armPollDelaysNanoseconds: [UInt64] = [2_000_000_000, 4_000_000_000]
    ) {
        self.cooldownSeconds = cooldownSeconds
        self.lockRetryDelayNanoseconds = lockRetryDelayNanoseconds
        self.armPollDelaysNanoseconds = armPollDelaysNanoseconds
    }

    /// Runs a walk-away Auto-Sentry evaluation serialized per VIN.
    public func runWalkAwayCheck(
        keychain: any ZeekrKeychainStoring = ZeekrKeychainStore.shared,
        defaults: UserDefaults = .standard,
        notifier: any AutomationNotifying = AutomationNotifier.shared,
        clientFactory: (@Sendable (ZeekrConnectionProfile, ZeekrSession?) -> any ZeekrAPIClientProtocol)? = nil,
        nowProvider: @Sendable () -> Date = { Date() }
    ) async throws -> Outcome {
        let initialSettings = AutomationSettings.load(from: defaults)
        guard initialSettings.autoSentryEnabled else {
            return .disabled
        }

        // Phase 1: Serialize auth, token refresh, and VIN discovery globally so concurrent
        // AppIntent invocations never race on rotating refresh tokens or double-login.
        let initialVIN: String
        let bootstrappedProfile: ZeekrConnectionProfile
        let bootstrappedSession: ZeekrSession?
        let bootstrappedClient: any ZeekrAPIClientProtocol
        let initialAuthGeneration: Int
        switch try await bootstrapAuthAndVIN(keychain: keychain, defaults: defaults, clientFactory: clientFactory) {
        case .early(let outcome):
            return outcome
        case .ready(let vin, let profile, let session, let client, let accountGeneration):
            initialVIN = vin
            bootstrappedProfile = profile
            bootstrappedSession = session
            bootstrappedClient = client
            initialAuthGeneration = accountGeneration
        }

        let normalizedVIN = initialVIN.uppercased()
        // Phase 2: Wait for any in-flight evaluation for the same VIN (cancellation-aware).
        try await beginSerialized(forVIN: normalizedVIN)
        defer { endSerialized(forVIN: normalizedVIN) }
        try Task.checkCancellation()

        guard Self.currentAccountContextGeneration(in: defaults) == initialAuthGeneration else {
            return .signedOut
        }

        // Reload settings, profile, and session *inside* the serialized per-VIN critical section.
        let latestSettings = AutomationSettings.load(from: defaults)
        guard latestSettings.autoSentryEnabled else {
            return .disabled
        }
        let activeProfile: ZeekrConnectionProfile
        switch keychain.loadProfileResult() {
        case .success(let maybeProfile):
            activeProfile = maybeProfile ?? ZeekrConnectionProfile()
        case .failure:
            return .signedOut
        }
        guard activeProfile.mode == .liveEU else {
            return .demoMode
        }
        guard activeProfile.hasSigningKeys else {
            return .missingSigningKeys
        }
        var session: ZeekrSession?
        switch keychain.loadSessionResult() {
        case .success(let loaded):
            session = loaded
        case .failure:
            return .signedOut
        }
        if session == nil && !activeProfile.hasCredentials {
            return .signedOut
        }

        let reloadedVIN = activeProfile.vin.trimmingCharacters(in: .whitespacesAndNewlines)
        if !reloadedVIN.isEmpty && reloadedVIN.uppercased() != normalizedVIN {
            return .vehicleChanged
        }
        let resolvedVIN = initialVIN

        let client: any ZeekrAPIClientProtocol
        if session == bootstrappedSession && activeProfile == bootstrappedProfile {
            client = bootstrappedClient
        } else {
            client = makeClient(profile: activeProfile, session: session, keychain: keychain, clientFactory: clientFactory)
        }

        let now = nowProvider()
        if let last = lastInvocationByVIN[normalizedVIN] {
            let elapsed = now.timeIntervalSince(last)
            if elapsed >= 0 && elapsed < cooldownSeconds {
                return .cooldownActive
            }
        }

        do {
            try Task.checkCancellation()
            var latest = try await fetchWithSessionRetry(
                client: client,
                profile: activeProfile,
                keychain: keychain,
                defaults: defaults,
                expectedAccountGeneration: initialAuthGeneration,
                session: &session
            ) {
                try await client.fetchVehicleStatus(vin: resolvedVIN, forceFresh: true)
            }

            if latest.hasConfirmedLockStatus && !latest.isLocked {
                SentryLockEpisode.save(nil, forVIN: resolvedVIN, to: defaults)
                try await sleepIfNeeded(lockRetryDelayNanoseconds)
                latest = try await fetchWithSessionRetry(
                    client: client,
                    profile: activeProfile,
                    keychain: keychain,
                    defaults: defaults,
                    expectedAccountGeneration: initialAuthGeneration,
                    session: &session
                ) {
                    try await client.fetchVehicleStatus(vin: resolvedVIN, forceFresh: true)
                }
            } else if !latest.hasConfirmedLockStatus {
                try await sleepIfNeeded(lockRetryDelayNanoseconds)
                latest = try await fetchWithSessionRetry(
                    client: client,
                    profile: activeProfile,
                    keychain: keychain,
                    defaults: defaults,
                    expectedAccountGeneration: initialAuthGeneration,
                    session: &session
                ) {
                    try await client.fetchVehicleStatus(vin: resolvedVIN, forceFresh: true)
                }
            }

            if latest.hasConfirmedLockStatus && !latest.isLocked {
                SentryLockEpisode.save(nil, forVIN: resolvedVIN, to: defaults)
                return .unlocked
            }
            if !latest.hasConfirmedLockStatus {
                return .lockStatusUnavailable
            }

            let episode = SentryLockEpisode.load(forVIN: resolvedVIN, from: defaults)
            let evalNow = nowProvider()
            let decision = VehicleAutomationPolicy.evaluateAutoSentry(
                state: latest,
                settings: latestSettings,
                previousEpisode: episode,
                hasFreshTelemetry: latest.isFreshTelemetry,
                now: evalNow
            )

            if decision.consumesEpisode && decision != .arm {
                SentryLockEpisode.save(
                    SentryLockEpisode(
                        latitude: latest.location.latitude,
                        longitude: latest.location.longitude,
                        odometerKm: latest.odometerKm,
                        handledAt: evalNow
                    ),
                    forVIN: resolvedVIN,
                    to: defaults
                )
            }

            switch decision {
            case .skipDisabled:
                return .disabled
            case .skipLockStatusUnavailable:
                return .lockStatusUnavailable
            case .skipUnlocked:
                return .unlocked
            case .skipLocationUnavailable:
                lastInvocationByVIN[normalizedVIN] = evalNow
                return .locationUnavailable
            case .skipAlreadyHandled:
                lastInvocationByVIN[normalizedVIN] = evalNow
                return .alreadyHandled
            case .skipAlreadyArmed:
                lastInvocationByVIN[normalizedVIN] = evalNow
                return .alreadyArmed
            case .skipInsideTrustedZone:
                lastInvocationByVIN[normalizedVIN] = evalNow
                return .insideTrustedZone
            case .arm:
                guard Self.currentAccountContextGeneration(in: defaults) == initialAuthGeneration else {
                    return .signedOut
                }
                _ = try await fetchWithSessionRetry(
                    client: client,
                    profile: activeProfile,
                    keychain: keychain,
                    defaults: defaults,
                    expectedAccountGeneration: initialAuthGeneration,
                    session: &session
                ) {
                    try await client.sendCommand(.setSentry(armed: true), vin: resolvedVIN)
                }

                // Persist the episode as soon as the arm command is accepted so a concurrent
                // invocation never sends a second arm command while polling confirmation.
                SentryLockEpisode.save(
                    SentryLockEpisode(
                        latitude: latest.location.latitude,
                        longitude: latest.location.longitude,
                        odometerKm: latest.odometerKm,
                        handledAt: evalNow
                    ),
                    forVIN: resolvedVIN,
                    to: defaults
                )
                lastInvocationByVIN[normalizedVIN] = evalNow

                for delay in armPollDelaysNanoseconds {
                    try await sleepIfNeeded(delay)
                    let polled: VehicleState
                    do {
                        polled = try await fetchWithSessionRetry(
                            client: client,
                            profile: activeProfile,
                            keychain: keychain,
                            defaults: defaults,
                            expectedAccountGeneration: initialAuthGeneration,
                            session: &session
                        ) {
                            try await client.fetchVehicleStatus(vin: resolvedVIN, forceFresh: true)
                        }
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch let urlError as URLError where urlError.code == .cancelled {
                        throw CancellationError()
                    } catch is AccountContextInvalidatedError {
                        return .signedOut
                    } catch {
                        continue
                    }

                    if polled.hasConfirmedLockStatus && !polled.isLocked {
                        SentryLockEpisode.save(nil, forVIN: resolvedVIN, to: defaults)
                        return .unlocked
                    }

                    if polled.isSentryArmed {
                        if latestSettings.notificationsEnabled {
                            // Redact exact street address from lock-screen notifications.
                            await notifier.postAsync(
                                title: "Sentry Mode Auto-Armed",
                                lines: [
                                    "Sentry Mode: Armed (360° Active)",
                                    "Vehicle: Parked & Locked",
                                    "Location: Outside trusted zones"
                                ],
                                identifier: "zeekr7x.sentry.intent.\(UUID().uuidString)"
                            )
                        }
                        return .armedAndConfirmed
                    }
                }
                return .commandSentPendingConfirmation
            }
        } catch is AccountContextInvalidatedError {
            return .signedOut
        }
    }

    private func bootstrapAuthAndVIN(
        keychain: any ZeekrKeychainStoring,
        defaults: UserDefaults,
        clientFactory: (@Sendable (ZeekrConnectionProfile, ZeekrSession?) -> any ZeekrAPIClientProtocol)?
    ) async throws -> BootstrapResult {
        try await beginAuthLock()
        defer { endAuthLock() }

        let accountGeneration = Self.currentAccountContextGeneration(in: defaults)
        let loadedProfile: ZeekrConnectionProfile
        switch keychain.loadProfileResult() {
        case .success(let maybeProfile):
            loadedProfile = maybeProfile ?? ZeekrConnectionProfile()
        case .failure:
            return .early(.signedOut)
        }

        guard loadedProfile.mode == .liveEU else {
            return .early(.demoMode)
        }
        guard loadedProfile.hasSigningKeys else {
            return .early(.missingSigningKeys)
        }

        var session: ZeekrSession?
        switch keychain.loadSessionResult() {
        case .success(let loaded):
            session = loaded
        case .failure:
            return .early(.signedOut)
        }

        let client = makeClient(profile: loadedProfile, session: session, keychain: keychain, clientFactory: clientFactory)

        if session == nil || (session?.isExpired ?? true) {
            if let existing = session, !existing.refreshToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                do {
                    let refreshed = try await client.refreshSession(existing)
                    guard Self.currentAccountContextGeneration(in: defaults) == accountGeneration else {
                        return .early(.signedOut)
                    }
                    session = refreshed
                    try? keychain.saveSession(refreshed)
                } catch is CancellationError {
                    throw CancellationError()
                } catch let urlError as URLError where urlError.code == .cancelled {
                    throw CancellationError()
                } catch {
                    session = nil
                }
            }
            if session == nil || (session?.isExpired ?? true) {
                guard Self.currentAccountContextGeneration(in: defaults) == accountGeneration else {
                    return .early(.signedOut)
                }
                guard loadedProfile.hasCredentials else {
                    return .early(.signedOut)
                }
                let authenticated = try await client.authenticate(
                    credentials: ZeekrCredentials(
                        email: loadedProfile.email,
                        password: loadedProfile.password,
                        countryCode: loadedProfile.countryCode
                    )
                )
                guard Self.currentAccountContextGeneration(in: defaults) == accountGeneration else {
                    return .early(.signedOut)
                }
                session = authenticated
                try? keychain.saveSession(authenticated)
            }
        }

        var resolvedVIN = loadedProfile.vin.trimmingCharacters(in: .whitespacesAndNewlines)
        if resolvedVIN.isEmpty {
            let vehicles: [DiscoveredVehicle]
            do {
                vehicles = try await fetchWithSessionRetry(
                    client: client,
                    profile: loadedProfile,
                    keychain: keychain,
                    defaults: defaults,
                    expectedAccountGeneration: accountGeneration,
                    holdsAuthLock: true,
                    session: &session
                ) {
                    try await client.fetchVehicleList()
                }
            } catch is AccountContextInvalidatedError {
                return .early(.signedOut)
            }
            guard Self.currentAccountContextGeneration(in: defaults) == accountGeneration else {
                return .early(.signedOut)
            }
            if let first = vehicles.first {
                resolvedVIN = first.vin
                // Re-read Keychain immediately before saving `.vin` so a concurrent
                // sign-out's cleared password is never resurrected.
                if case .success(let latestProfile?) = keychain.loadProfileResult(),
                   latestProfile.mode == .liveEU {
                    var updatedProfile = latestProfile
                    updatedProfile.vin = first.vin
                    try? keychain.saveProfile(updatedProfile)
                }
            }
        }
        guard Self.currentAccountContextGeneration(in: defaults) == accountGeneration else {
            return .early(.signedOut)
        }
        guard !resolvedVIN.isEmpty else {
            return .early(.missingVIN)
        }

        return .ready(
            vin: resolvedVIN,
            profile: loadedProfile,
            session: session,
            client: client,
            accountGeneration: accountGeneration
        )
    }

    public func resetCooldown(forVIN vin: String) {
        lastInvocationByVIN.removeValue(forKey: vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
    }

    private func makeClient(
        profile: ZeekrConnectionProfile,
        session: ZeekrSession?,
        keychain: any ZeekrKeychainStoring,
        clientFactory: (@Sendable (ZeekrConnectionProfile, ZeekrSession?) -> any ZeekrAPIClientProtocol)?
    ) -> any ZeekrAPIClientProtocol {
        if let clientFactory {
            return clientFactory(profile, session)
        }
        return ZeekrEUTSPClient(
            configuration: ZeekrEUConfiguration(
                baseURL: profile.gatewayURL,
                authBaseURL: profile.authGatewayURL
            ),
            secrets: profile.toSigningSecrets(),
            session: session,
            isLiveNetworkEnabled: true,
            keychain: keychain
        )
    }

    private func sleepIfNeeded(_ nanoseconds: UInt64) async throws {
        guard nanoseconds > 0 else {
            try Task.checkCancellation()
            return
        }
        try await Task.sleep(nanoseconds: nanoseconds)
    }

    // MARK: - Cancellation-Aware Actor Locks

    private func beginAuthLock() async throws {
        try Task.checkCancellation()
        if !authInFlight {
            authInFlight = true
            return
        }
        let waiterID = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if !authInFlight {
                    authInFlight = true
                    continuation.resume()
                    return
                }
                authWaiters.append(Waiter(id: waiterID, continuation: continuation))
            }
        } onCancel: {
            Task { await self.cancelAuthWaiter(id: waiterID) }
        }
    }

    private func cancelAuthWaiter(id: UUID) {
        guard let index = authWaiters.firstIndex(where: { $0.id == id }) else { return }
        let waiter = authWaiters.remove(at: index)
        waiter.continuation.resume(throwing: CancellationError())
    }

    private func endAuthLock() {
        if !authWaiters.isEmpty {
            let next = authWaiters.removeFirst()
            next.continuation.resume()
        } else {
            authInFlight = false
        }
    }

    private func beginSerialized(forVIN normalizedVIN: String) async throws {
        try Task.checkCancellation()
        if !inFlightVINs.contains(normalizedVIN) {
            inFlightVINs.insert(normalizedVIN)
            return
        }
        let waiterID = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if !inFlightVINs.contains(normalizedVIN) {
                    inFlightVINs.insert(normalizedVIN)
                    continuation.resume()
                    return
                }
                waitersByVIN[normalizedVIN, default: []].append(Waiter(id: waiterID, continuation: continuation))
            }
        } onCancel: {
            Task { await self.cancelVINWaiter(forVIN: normalizedVIN, id: waiterID) }
        }
    }

    private func cancelVINWaiter(forVIN normalizedVIN: String, id: UUID) {
        guard var waiters = waitersByVIN[normalizedVIN],
              let index = waiters.firstIndex(where: { $0.id == id })
        else { return }
        let waiter = waiters.remove(at: index)
        if waiters.isEmpty {
            waitersByVIN.removeValue(forKey: normalizedVIN)
        } else {
            waitersByVIN[normalizedVIN] = waiters
        }
        waiter.continuation.resume(throwing: CancellationError())
    }

    private func endSerialized(forVIN normalizedVIN: String) {
        if var waiters = waitersByVIN[normalizedVIN], !waiters.isEmpty {
            let next = waiters.removeFirst()
            if waiters.isEmpty {
                waitersByVIN.removeValue(forKey: normalizedVIN)
            } else {
                waitersByVIN[normalizedVIN] = waiters
            }
            next.continuation.resume()
        } else {
            inFlightVINs.remove(normalizedVIN)
        }
    }

    private func fetchWithSessionRetry<T>(
        client: any ZeekrAPIClientProtocol,
        profile: ZeekrConnectionProfile,
        keychain: any ZeekrKeychainStoring,
        defaults: UserDefaults,
        expectedAccountGeneration: Int,
        holdsAuthLock: Bool = false,
        session: inout ZeekrSession?,
        operation: () async throws -> T
    ) async throws -> T {
        do {
            return try await operation()
        } catch ZeekrAPIError.sessionExpired {
            let recovered = try await recoverSessionLocked(
                client: client,
                fallbackProfile: profile,
                keychain: keychain,
                defaults: defaults,
                expectedAccountGeneration: expectedAccountGeneration,
                holdsAuthLock: holdsAuthLock,
                failedSession: session
            )
            session = recovered
            await client.updateSession(recovered)
            guard Self.currentAccountContextGeneration(in: defaults) == expectedAccountGeneration else {
                throw AccountContextInvalidatedError()
            }
            return try await operation()
        }
    }

    private func recoverSessionLocked(
        client: any ZeekrAPIClientProtocol,
        fallbackProfile: ZeekrConnectionProfile,
        keychain: any ZeekrKeychainStoring,
        defaults: UserDefaults,
        expectedAccountGeneration: Int,
        holdsAuthLock: Bool,
        failedSession: ZeekrSession?
    ) async throws -> ZeekrSession {
        if !holdsAuthLock {
            try await beginAuthLock()
        }
        defer {
            if !holdsAuthLock {
                endAuthLock()
            }
        }

        guard Self.currentAccountContextGeneration(in: defaults) == expectedAccountGeneration else {
            throw AccountContextInvalidatedError()
        }

        var currentSession = failedSession
        switch keychain.loadSessionResult() {
        case .success(let persisted):
            if let persisted, persisted != failedSession, !persisted.isExpired {
                return persisted
            }
            if let persisted {
                currentSession = persisted
            }
        case .failure:
            throw AccountContextInvalidatedError()
        }

        let latestProfile: ZeekrConnectionProfile
        switch keychain.loadProfileResult() {
        case .success(let loaded):
            latestProfile = loaded ?? fallbackProfile
        case .failure:
            throw AccountContextInvalidatedError()
        }
        guard latestProfile.mode == .liveEU, latestProfile.hasSigningKeys else {
            throw AccountContextInvalidatedError()
        }

        if let existing = currentSession, !existing.refreshToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            do {
                let refreshed = try await client.refreshSession(existing)
                guard Self.currentAccountContextGeneration(in: defaults) == expectedAccountGeneration else {
                    throw AccountContextInvalidatedError()
                }
                try? keychain.saveSession(refreshed)
                return refreshed
            } catch is CancellationError {
                throw CancellationError()
            } catch let urlError as URLError where urlError.code == .cancelled {
                throw CancellationError()
            } catch is AccountContextInvalidatedError {
                throw AccountContextInvalidatedError()
            } catch {
                // Fall through to credential login if permitted.
            }
        }

        guard Self.currentAccountContextGeneration(in: defaults) == expectedAccountGeneration else {
            throw AccountContextInvalidatedError()
        }
        guard latestProfile.hasCredentials else {
            throw ZeekrAPIError.sessionExpired
        }
        let authenticated = try await client.authenticate(
            credentials: ZeekrCredentials(
                email: latestProfile.email,
                password: latestProfile.password,
                countryCode: latestProfile.countryCode
            )
        )
        guard Self.currentAccountContextGeneration(in: defaults) == expectedAccountGeneration else {
            throw AccountContextInvalidatedError()
        }
        try? keychain.saveSession(authenticated)
        return authenticated
    }
}
