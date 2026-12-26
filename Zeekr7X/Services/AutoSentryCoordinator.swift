import Foundation

// MARK: - Shared Per-VIN Auto-Sentry Coordinator

/// Serializes Shortcut/AppIntent Auto-Sentry checks per VIN so concurrent invocations cannot
/// both read the same unhandled lock episode and send duplicate arm commands or notifications.
public actor AutoSentryCoordinator {
    public static let shared = AutoSentryCoordinator()

    public static let defaultCooldownSeconds: TimeInterval = 60

    public enum Outcome: Equatable, Sendable {
        case disabled
        case demoMode
        case missingSigningKeys
        case signedOut
        case missingVIN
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

    private var inFlightVINs: Set<String> = []
    private var waitersByVIN: [String: [CheckedContinuation<Void, Never>]] = [:]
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
        let settings = AutomationSettings.load(from: defaults)
        guard settings.autoSentryEnabled else {
            return .disabled
        }

        let loadedProfile: ZeekrConnectionProfile
        switch keychain.loadProfileResult() {
        case .success(let maybeProfile):
            loadedProfile = maybeProfile ?? ZeekrConnectionProfile()
        case .failure:
            // Fail closed on Keychain read error without overwriting saved credentials.
            return .signedOut
        }

        guard loadedProfile.mode == .liveEU else {
            return .demoMode
        }
        guard loadedProfile.hasSigningKeys else {
            return .missingSigningKeys
        }

        var session: ZeekrSession?
        switch keychain.loadSessionResult() {
        case .success(let loaded):
            session = loaded
        case .failure:
            return .signedOut
        }

        let client: any ZeekrAPIClientProtocol
        if let clientFactory {
            client = clientFactory(loadedProfile, session)
        } else {
            client = ZeekrEUTSPClient(
                configuration: ZeekrEUConfiguration(
                    baseURL: loadedProfile.gatewayURL,
                    authBaseURL: loadedProfile.authGatewayURL
                ),
                secrets: loadedProfile.toSigningSecrets(),
                session: session,
                isLiveNetworkEnabled: true,
                keychain: keychain
            )
        }

        // Authenticate via refresh token first; respect explicit sign-out (no saved password).
        if session == nil || (session?.isExpired ?? true) {
            if let existing = session, !existing.refreshToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                do {
                    let refreshed = try await client.refreshSession(existing)
                    session = refreshed
                    try? keychain.saveSession(refreshed)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    session = nil
                }
            }
            if session == nil || (session?.isExpired ?? true) {
                guard loadedProfile.hasCredentials else {
                    return .signedOut
                }
                let authenticated = try await client.authenticate(
                    credentials: ZeekrCredentials(
                        email: loadedProfile.email,
                        password: loadedProfile.password,
                        countryCode: loadedProfile.countryCode
                    )
                )
                session = authenticated
                try? keychain.saveSession(authenticated)
            }
        }

        var resolvedVIN = loadedProfile.vin.trimmingCharacters(in: .whitespacesAndNewlines)
        if resolvedVIN.isEmpty {
            let vehicles = try await fetchWithSessionRetry(
                client: client,
                profile: loadedProfile,
                keychain: keychain,
                session: &session
            ) {
                try await client.fetchVehicleList()
            }
            if let first = vehicles.first {
                resolvedVIN = first.vin
                var updatedProfile = loadedProfile
                updatedProfile.vin = first.vin
                try? keychain.saveProfile(updatedProfile)
            }
        }
        guard !resolvedVIN.isEmpty else {
            return .missingVIN
        }

        let normalizedVIN = resolvedVIN.uppercased()
        // Wait for any in-flight evaluation for the same VIN to finish before checking episode/cooldown.
        await beginSerialized(forVIN: normalizedVIN)
        defer { endSerialized(forVIN: normalizedVIN) }
        try Task.checkCancellation()

        let now = nowProvider()
        if let last = lastInvocationByVIN[normalizedVIN],
           now.timeIntervalSince(last) < cooldownSeconds {
            return .cooldownActive
        }
        lastInvocationByVIN[normalizedVIN] = now

        try Task.checkCancellation()
        var latest = try await fetchWithSessionRetry(
            client: client,
            profile: loadedProfile,
            keychain: keychain,
            session: &session
        ) {
            try await client.fetchVehicleStatus(vin: resolvedVIN, forceFresh: true)
        }

        if latest.hasConfirmedLockStatus && !latest.isLocked {
            SentryLockEpisode.save(nil, forVIN: resolvedVIN, to: defaults)
            try await sleepIfNeeded(lockRetryDelayNanoseconds)
            latest = try await fetchWithSessionRetry(
                client: client,
                profile: loadedProfile,
                keychain: keychain,
                session: &session
            ) {
                try await client.fetchVehicleStatus(vin: resolvedVIN, forceFresh: true)
            }
        } else if !latest.hasConfirmedLockStatus {
            try await sleepIfNeeded(lockRetryDelayNanoseconds)
            latest = try await fetchWithSessionRetry(
                client: client,
                profile: loadedProfile,
                keychain: keychain,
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

        // Reload episode *inside* the serialized per-VIN critical section.
        let latestSettings = AutomationSettings.load(from: defaults)
        let episode = SentryLockEpisode.load(forVIN: resolvedVIN, from: defaults)
        let decision = VehicleAutomationPolicy.evaluateAutoSentry(
            state: latest,
            settings: latestSettings,
            previousEpisode: episode,
            hasFreshTelemetry: latest.isFreshTelemetry,
            now: nowProvider()
        )

        if decision.consumesEpisode && decision != .arm {
            SentryLockEpisode.save(
                SentryLockEpisode(
                    latitude: latest.location.latitude,
                    longitude: latest.location.longitude,
                    odometerKm: latest.odometerKm,
                    handledAt: nowProvider()
                ),
                forVIN: resolvedVIN,
                to: defaults
            )
        }

        switch decision {
        case .skipDisabled: return .disabled
        case .skipLockStatusUnavailable: return .lockStatusUnavailable
        case .skipUnlocked: return .unlocked
        case .skipLocationUnavailable: return .locationUnavailable
        case .skipAlreadyHandled: return .alreadyHandled
        case .skipAlreadyArmed: return .alreadyArmed
        case .skipInsideTrustedZone: return .insideTrustedZone
        case .arm:
            _ = try await fetchWithSessionRetry(
                client: client,
                profile: loadedProfile,
                keychain: keychain,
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
                    handledAt: nowProvider()
                ),
                forVIN: resolvedVIN,
                to: defaults
            )

            for delay in armPollDelaysNanoseconds {
                try await sleepIfNeeded(delay)
                let polled: VehicleState
                do {
                    polled = try await fetchWithSessionRetry(
                        client: client,
                        profile: loadedProfile,
                        keychain: keychain,
                        session: &session
                    ) {
                        try await client.fetchVehicleStatus(vin: resolvedVIN, forceFresh: true)
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    continue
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
    }

    public func resetCooldown(forVIN vin: String) {
        lastInvocationByVIN.removeValue(forKey: vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
    }

    private func sleepIfNeeded(_ nanoseconds: UInt64) async throws {
        guard nanoseconds > 0 else {
            try Task.checkCancellation()
            return
        }
        try await Task.sleep(nanoseconds: nanoseconds)
    }

    private func beginSerialized(forVIN normalizedVIN: String) async {
        if inFlightVINs.contains(normalizedVIN) {
            await withCheckedContinuation { continuation in
                waitersByVIN[normalizedVIN, default: []].append(continuation)
            }
        } else {
            inFlightVINs.insert(normalizedVIN)
        }
    }

    private func endSerialized(forVIN normalizedVIN: String) {
        if var waiters = waitersByVIN[normalizedVIN], !waiters.isEmpty {
            let next = waiters.removeFirst()
            if waiters.isEmpty {
                waitersByVIN.removeValue(forKey: normalizedVIN)
            } else {
                waitersByVIN[normalizedVIN] = waiters
            }
            next.resume()
        } else {
            inFlightVINs.remove(normalizedVIN)
        }
    }

    private func fetchWithSessionRetry<T>(
        client: any ZeekrAPIClientProtocol,
        profile: ZeekrConnectionProfile,
        keychain: any ZeekrKeychainStoring,
        session: inout ZeekrSession?,
        operation: () async throws -> T
    ) async throws -> T {
        do {
            return try await operation()
        } catch ZeekrAPIError.sessionExpired {
            if let existing = session, !existing.refreshToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                do {
                    let refreshed = try await client.refreshSession(existing)
                    session = refreshed
                    try? keychain.saveSession(refreshed)
                    return try await operation()
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    // Fall through to credential login if permitted.
                }
            }
            guard profile.hasCredentials else {
                throw ZeekrAPIError.sessionExpired
            }
            let authenticated = try await client.authenticate(
                credentials: ZeekrCredentials(
                    email: profile.email,
                    password: profile.password,
                    countryCode: profile.countryCode
                )
            )
            session = authenticated
            try? keychain.saveSession(authenticated)
            return try await operation()
        }
    }
}
