import Foundation

#if canImport(AppIntents)
import AppIntents

/// Background Shortcut intent designed to be attached to an iOS Personal Automation
/// ("When CarPlay disconnects" or "When Bluetooth disconnects from Zeekr 7X") so Sentry
/// auto-arms after walk-away lock outside trusted zones.
@available(iOS 17.0, macOS 14.0, *)
public struct AutoArmSentryIntent: AppIntent {
    public static var title: LocalizedStringResource = "Auto-Arm Sentry Outside Trusted Zones"
    public static var description = IntentDescription(
        "Checks whether your Zeekr 7X is parked and locked outside trusted zones and arms Sentry Mode."
    )
    public static var openAppWhenRun: Bool = false

    public init() {}

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let settings = AutomationSettings.load()
        guard settings.autoSentryEnabled else {
            return .result(dialog: "Auto-Sentry is turned off in Zeekr 7X.")
        }

        let profile = ZeekrKeychainStore.shared.loadProfile()
        guard profile.mode == .liveEU else {
            return .result(dialog: "Switch Zeekr 7X to Live EU Cloud mode to auto-arm Sentry.")
        }
        guard profile.hasSigningKeys else {
            return .result(dialog: "Zeekr EU signing keys are not configured.")
        }

        var session = ZeekrKeychainStore.shared.loadSession()
        let client = ZeekrEUTSPClient(
            configuration: ZeekrEUConfiguration(
                baseURL: profile.gatewayURL,
                authBaseURL: profile.authGatewayURL
            ),
            secrets: profile.toSigningSecrets(),
            session: session,
            isLiveNetworkEnabled: true
        )

        if session == nil || (session?.isExpired ?? true) {
            guard profile.hasCredentials else {
                return .result(dialog: "Sign in to Zeekr 7X first to auto-arm Sentry.")
            }
            let authenticated = try await client.authenticate(
                credentials: ZeekrCredentials(
                    email: profile.email,
                    password: profile.password,
                    countryCode: profile.countryCode
                )
            )
            session = authenticated
            try? ZeekrKeychainStore.shared.saveSession(authenticated)
        }

        var resolvedVIN = profile.vin.trimmingCharacters(in: .whitespacesAndNewlines)
        if resolvedVIN.isEmpty {
            let vehicles = try await client.fetchVehicleList()
            if let first = vehicles.first {
                resolvedVIN = first.vin
                var updatedProfile = profile
                updatedProfile.vin = first.vin
                try? ZeekrKeychainStore.shared.saveProfile(updatedProfile)
            }
        }
        guard !resolvedVIN.isEmpty else {
            return .result(dialog: "No vehicle VIN configured in Zeekr 7X.")
        }

        var latest = try await client.fetchVehicleStatus(vin: resolvedVIN, forceFresh: true)
        if latest.hasConfirmedLockStatus && !latest.isLocked {
            SentryLockEpisode.save(nil, forVIN: resolvedVIN)
            // Give walk-away lock a moment to engage after CarPlay / Bluetooth disconnect.
            try await Task.sleep(for: .seconds(8))
            latest = try await client.fetchVehicleStatus(vin: resolvedVIN, forceFresh: true)
        } else if !latest.hasConfirmedLockStatus {
            // Wait briefly for lock telemetry to arrive without clearing an existing episode.
            try await Task.sleep(for: .seconds(8))
            latest = try await client.fetchVehicleStatus(vin: resolvedVIN, forceFresh: true)
        }

        if latest.hasConfirmedLockStatus && !latest.isLocked {
            SentryLockEpisode.save(nil, forVIN: resolvedVIN)
            return .result(dialog: "Vehicle is unlocked; Sentry not armed.")
        }
        if !latest.hasConfirmedLockStatus {
            return .result(dialog: "Vehicle lock status unavailable; Sentry not armed.")
        }

        let episode = SentryLockEpisode.load(forVIN: resolvedVIN)
        let decision = VehicleAutomationPolicy.evaluateAutoSentry(
            state: latest,
            settings: settings,
            previousEpisode: episode,
            hasFreshTelemetry: latest.isFreshTelemetry
        )

        if decision.consumesEpisode && decision != .arm {
            SentryLockEpisode.save(
                SentryLockEpisode(
                    latitude: latest.location.latitude,
                    longitude: latest.location.longitude,
                    odometerKm: latest.odometerKm
                ),
                forVIN: resolvedVIN
            )
        }

        switch decision {
        case .skipDisabled:
            return .result(dialog: "Auto-Sentry is turned off in Zeekr 7X.")
        case .skipLockStatusUnavailable:
            return .result(dialog: "Vehicle lock status unavailable; Sentry not armed.")
        case .skipUnlocked:
            return .result(dialog: "Vehicle is unlocked; Sentry not armed.")
        case .skipLocationUnavailable:
            return .result(dialog: "Car location unavailable; Sentry not armed.")
        case .skipAlreadyHandled:
            return .result(dialog: "Sentry was already evaluated for this parking.")
        case .skipAlreadyArmed:
            return .result(dialog: "Sentry Mode is already armed.")
        case .skipInsideTrustedZone(let name):
            return .result(dialog: "Parked in trusted zone (\(name)); Sentry skipped.")
        case .arm:
            _ = try await client.sendCommand(.setSentry(armed: true), vin: resolvedVIN)
            let delaysSeconds: [Int] = [3, 5, 8]
            for delaySeconds in delaysSeconds {
                try await Task.sleep(for: .seconds(delaySeconds))
                if let polled = try? await client.fetchVehicleStatus(vin: resolvedVIN, forceFresh: true),
                   polled.isSentryArmed {
                    SentryLockEpisode.save(
                        SentryLockEpisode(
                            latitude: polled.location.latitude,
                            longitude: polled.location.longitude,
                            odometerKm: polled.odometerKm
                        ),
                        forVIN: resolvedVIN
                    )
                    let resolvedLocality: String
                    if let geocoded = await VehicleLocationResolver.reverseGeocode(
                        latitude: polled.location.latitude,
                        longitude: polled.location.longitude
                    ), !geocoded.isEmpty {
                        resolvedLocality = geocoded
                    } else if !polled.location.locality.isEmpty {
                        resolvedLocality = polled.location.locality
                    } else if !latest.location.locality.isEmpty {
                        resolvedLocality = latest.location.locality
                    } else {
                        resolvedLocality = polled.location.formattedCoordinates
                    }
                    if settings.notificationsEnabled {
                        AutomationNotifier.shared.post(
                            title: "Sentry Mode Auto-Armed",
                            lines: [
                                "Sentry Mode: Armed (360° Active)",
                                "Vehicle: Parked & Locked",
                                "Location: \(resolvedLocality) (outside trusted zones)"
                            ],
                            identifier: "zeekr7x.sentry.intent.\(UUID().uuidString)"
                        )
                    }
                    return .result(dialog: "Sentry Mode armed outside trusted zones.")
                }
            }
            return .result(dialog: "Sentry command sent, but arming could not be confirmed yet.")
        }
    }
}

@available(iOS 17.0, macOS 14.0, *)
public struct Zeekr7XShortcutsProvider: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AutoArmSentryIntent(),
            phrases: [
                "Auto-arm Sentry on \(.applicationName)",
                "Arm Sentry outside trusted zones on \(.applicationName)"
            ],
            shortTitle: "Auto-Arm Sentry",
            systemImageName: "shield.lefthalf.filled"
        )
    }
}
#endif
