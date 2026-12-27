import Foundation
import Security

// MARK: - Keychain Error

public enum ZeekrKeychainError: Error, LocalizedError, Equatable, Sendable {
    case encodingFailed(String)
    case decodingFailed(String)
    case unhandledStatus(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .encodingFailed(let detail):
            return "Failed to encode Keychain item: \(detail)"
        case .decodingFailed(let detail):
            return "Failed to decode Keychain item: \(detail)"
        case .unhandledStatus(let status):
            if let message = SecCopyErrorMessageString(status, nil) as String? {
                return "Keychain error (\(status)): \(message)"
            }
            return "Keychain error (\(status))"
        }
    }
}

// MARK: - Keychain Protocol & Store

public enum KeychainReadResult: Equatable, Sendable {
    case found(Data)
    case notFound
    case error(OSStatus)
}

public protocol ZeekrKeychainStoring: Sendable {
    func loadProfile() -> ZeekrConnectionProfile
    func loadProfileResult() -> Result<ZeekrConnectionProfile?, ZeekrKeychainError>
    func saveProfile(_ profile: ZeekrConnectionProfile) throws
    func loadSession() -> ZeekrSession?
    func loadSessionResult() -> Result<ZeekrSession?, ZeekrKeychainError>
    func saveSession(_ session: ZeekrSession) throws
    func clearSession()
    func clearSessionThrowing() throws
    func clearAll()
    func clearAllThrowing() throws
    func loadOrCreateDeviceId() -> String
}

public extension ZeekrKeychainStoring {
    func loadSessionResult() -> Result<ZeekrSession?, ZeekrKeychainError> {
        .success(loadSession())
    }

    func clearSessionThrowing() throws {
        clearSession()
    }

    func clearAll() {
        clearSession()
    }

    func clearAllThrowing() throws {
        clearAll()
    }
}

/// Secure device-only Keychain persistence for the Zeekr EU connection profile and bearer session.
public struct ZeekrKeychainStore: ZeekrKeychainStoring, Sendable {
    public static let shared = ZeekrKeychainStore()

    private static let deviceIdLock = NSLock()

    private enum Account {
        static let profile = "zeekr.connection.profile"
        static let session = "zeekr.connection.session"
        static let deviceId = "zeekr.connection.deviceId"
    }

    private let service: String

    public init(service: String = "com.nordic.zeekr7x.connection") {
        self.service = service
    }

    // MARK: Profile

    public func loadProfileResult() -> Result<ZeekrConnectionProfile?, ZeekrKeychainError> {
        switch readDataResult(account: Account.profile) {
        case .found(let data):
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            guard let profile = try? decoder.decode(ZeekrConnectionProfile.self, from: data) else {
                return .failure(.decodingFailed("Corrupted connection profile data"))
            }
            return .success(profile)
        case .notFound:
            return .success(nil)
        case .error(let status):
            return .failure(.unhandledStatus(status))
        }
    }

    public func loadProfile() -> ZeekrConnectionProfile {
        switch loadProfileResult() {
        case .success(let profile):
            return profile ?? ZeekrConnectionProfile()
        case .failure:
            return ZeekrConnectionProfile()
        }
    }

    public func saveProfile(_ profile: ZeekrConnectionProfile) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data: Data
        do {
            data = try encoder.encode(profile)
        } catch {
            throw ZeekrKeychainError.encodingFailed(error.localizedDescription)
        }
        try upsertData(data, account: Account.profile)
    }

    // MARK: Session

    public func loadSessionResult() -> Result<ZeekrSession?, ZeekrKeychainError> {
        switch readDataResult(account: Account.session) {
        case .found(let data):
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            guard let session = try? decoder.decode(ZeekrSession.self, from: data) else {
                return .failure(.decodingFailed("Corrupted session data"))
            }
            return .success(session)
        case .notFound:
            return .success(nil)
        case .error(let status):
            return .failure(.unhandledStatus(status))
        }
    }

    public func loadSession() -> ZeekrSession? {
        switch loadSessionResult() {
        case .success(let session):
            return session
        case .failure:
            return nil
        }
    }

    public func saveSession(_ session: ZeekrSession) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data: Data
        do {
            data = try encoder.encode(session)
        } catch {
            throw ZeekrKeychainError.encodingFailed(error.localizedDescription)
        }
        try upsertData(data, account: Account.session)
    }

    public func clearSession() {
        try? deleteItem(account: Account.session)
    }

    public func clearSessionThrowing() throws {
        try deleteItem(account: Account.session)
    }

    public func clearAll() {
        try? deleteItem(account: Account.profile)
        try? deleteItem(account: Account.session)
    }

    public func clearAllThrowing() throws {
        var firstError: Error?
        do {
            try deleteItem(account: Account.profile)
        } catch {
            firstError = error
        }
        do {
            try deleteItem(account: Account.session)
        } catch {
            if firstError == nil {
                firstError = error
            }
        }
        if let firstError {
            throw firstError
        }
    }

    /// Loads or creates a persistent per-install device UUID.
    /// Never overwrites Keychain on transient read errors (only generates and persists on `.notFound`).
    public func loadOrCreateDeviceId() -> String {
        Self.deviceIdLock.withLock {
            switch readDataResult(account: Account.deviceId) {
            case .found(let data):
                if let existing = String(data: data, encoding: .utf8), !existing.isEmpty {
                    return existing
                }
                // Corrupted empty data: replace only if explicitly present as empty/corrupt.
                let created = UUID().uuidString.lowercased()
                try? upsertData(Data(created.utf8), account: Account.deviceId)
                return created
            case .notFound:
                let created = UUID().uuidString.lowercased()
                try? upsertData(Data(created.utf8), account: Account.deviceId)
                return created
            case .error:
                // Transient Keychain failure (e.g. locked device): return ephemeral ID without overwriting Keychain.
                return UUID().uuidString.lowercased()
            }
        }
    }

    // MARK: Security.framework Primitives

    private func baseQuery(account: String) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrSynchronizable: kCFBooleanFalse as Any
        ]
    }

    private func readDataResult(account: String) -> KeychainReadResult {
        var query = baseQuery(account: account)
        query[kSecReturnData] = kCFBooleanTrue
        query[kSecMatchLimit] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return .notFound
        }
        guard status == errSecSuccess, let data = result as? Data else {
            return .error(status)
        }
        return .found(data)
    }

    private func upsertData(_ data: Data, account: String) throws {
        var addQuery = baseQuery(account: account)
        addQuery[kSecValueData] = data
        addQuery[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        if addStatus == errSecSuccess {
            return
        }

        if addStatus == errSecDuplicateItem {
            let updateQuery = baseQuery(account: account)
            let attributesToUpdate: [CFString: Any] = [
                kSecValueData: data,
                kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            ]
            let updateStatus = SecItemUpdate(
                updateQuery as CFDictionary,
                attributesToUpdate as CFDictionary
            )
            if updateStatus == errSecSuccess {
                return
            }
            if updateStatus == errSecItemNotFound {
                // Handle concurrent delete between SecItemAdd and SecItemUpdate by retrying add once.
                let retryStatus = SecItemAdd(addQuery as CFDictionary, nil)
                guard retryStatus == errSecSuccess else {
                    throw ZeekrKeychainError.unhandledStatus(retryStatus)
                }
                return
            }
            throw ZeekrKeychainError.unhandledStatus(updateStatus)
        }

        throw ZeekrKeychainError.unhandledStatus(addStatus)
    }

    private func deleteItem(account: String) throws {
        let query = baseQuery(account: account)
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ZeekrKeychainError.unhandledStatus(status)
        }
    }
}
