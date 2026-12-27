import Foundation
import LocalAuthentication

// MARK: - Biometric / Device Passcode Gate

/// Abstraction over `LocalAuthentication` protecting sensitive physical vehicle actions
/// (unlocking doors, opening frunk/tailgate, venting windows, disarming Sentry Mode).
public protocol DeviceAuthenticating: Sendable {
    func canEvaluate() -> Bool
    func authenticate(reason: String) async -> Bool
}

public extension DeviceAuthenticating {
    func canEvaluate() -> Bool { true }
}

public struct LocalAuthenticationGate: DeviceAuthenticating, Sendable {
    public static let shared = LocalAuthenticationGate()

    public init() {}

    public func canEvaluate() -> Bool {
        let context = LAContext()
        return context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    public func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        var authError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            // Fail closed whenever device authentication is unavailable (including no passcode).
            // Tests and previews inject `AutoApproveDeviceAuthGate` explicitly.
            return false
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

    public func canEvaluate() -> Bool { true }

    public func authenticate(reason: String) async -> Bool {
        shouldApprove
    }
}
