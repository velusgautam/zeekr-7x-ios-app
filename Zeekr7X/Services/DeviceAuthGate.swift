import Foundation
import LocalAuthentication

// MARK: - Biometric / Device Passcode Gate

/// Abstraction over `LocalAuthentication` protecting sensitive physical vehicle actions
/// (unlocking doors, opening frunk/tailgate, venting windows, disarming Sentry Mode).
public protocol DeviceAuthenticating: Sendable {
    func authenticate(reason: String) async -> Bool
}

public struct LocalAuthenticationGate: DeviceAuthenticating, Sendable {
    public static let shared = LocalAuthenticationGate()

    public init() {}

    public func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        var authError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            // Devices without a passcode enrolled (e.g. fresh Simulator) allow the action after confirmation dialog.
            return true
        }
        return await withCheckedContinuation { continuation in
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in
                continuation.resume(returning: success)
            }
        }
    }
}

public struct AutoApproveDeviceAuthGate: DeviceAuthenticating, Sendable {
    public let shouldApprove: Bool

    public init(shouldApprove: Bool = true) {
        self.shouldApprove = shouldApprove
    }

    public func authenticate(reason: String) async -> Bool {
        shouldApprove
    }
}
