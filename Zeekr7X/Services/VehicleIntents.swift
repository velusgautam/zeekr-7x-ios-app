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
        let outcome = try await AutoSentryCoordinator.shared.runWalkAwayCheck()
        switch outcome {
        case .disabled:
            return .result(dialog: "Auto-Sentry is turned off in Zeekr 7X.")
        case .demoMode:
            return .result(dialog: "Switch Zeekr 7X to Live EU Cloud mode to auto-arm Sentry.")
        case .missingSigningKeys:
            return .result(dialog: "Zeekr EU signing keys are not configured.")
        case .signedOut:
            return .result(dialog: "Sign in to Zeekr 7X first to auto-arm Sentry.")
        case .missingVIN:
            return .result(dialog: "No vehicle VIN configured in Zeekr 7X.")
        case .vehicleChanged:
            return .result(dialog: "Selected vehicle changed; Sentry not armed.")
        case .cooldownActive:
            return .result(dialog: "Auto-Sentry check skipped (recently evaluated).")
        case .unlocked:
            return .result(dialog: "Vehicle is unlocked; Sentry not armed.")
        case .lockStatusUnavailable:
            return .result(dialog: "Vehicle lock status unavailable; Sentry not armed.")
        case .locationUnavailable:
            return .result(dialog: "Car location unavailable; Sentry not armed.")
        case .alreadyHandled:
            return .result(dialog: "Sentry was already evaluated for this parking.")
        case .alreadyArmed:
            return .result(dialog: "Sentry Mode is already armed.")
        case .insideTrustedZone:
            // Avoid disclosing trusted zone names on the lock screen.
            return .result(dialog: "Parked in a trusted zone; Sentry skipped.")
        case .armedAndConfirmed:
            return .result(dialog: "Sentry Mode armed outside trusted zones.")
        case .commandSentPendingConfirmation:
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
