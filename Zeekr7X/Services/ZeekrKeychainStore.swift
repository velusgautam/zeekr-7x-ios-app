import Foundation
import Security

// MARK: - Connection Mode

/// Transport mode selecting between the offline 2026 Zeekr 7X simulator, Home Assistant bridge,
/// and the live EU TSP cloud.
public enum ConnectionMode: String, CaseIterable, Codable, Sendable {
    case demo = "Demo (Offline)"
    case homeAssistant = "Home Assistant"
    case liveEU = "Live EU Cloud"

    public var shortLabel: String {
        switch self {
        case .demo: "Demo"
        case .homeAssistant: "Home Asst"
        case .liveEU: "EU Cloud"
        }
    }
}

// MARK: - Connection Profile

/// Persisted connection configuration for Home Assistant and EU TSP cloud credentials/signing keys.
///
/// Stored exclusively in the iOS Keychain via `ZeekrKeychainStore` using
/// `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`.
public struct ZeekrConnectionProfile: Equatable, Codable, Sendable {
    public var mode: ConnectionMode
    public var authGatewayHost: String
    public var gatewayHost: String
    public var email: String
    public var password: String
    public var countryCode: String
    public var vin: String
    public var appId: String
    public var hmacAccessKey: String
    public var hmacSecretKey: String
    public var prodSecret: String
    public var passwordPublicKey: String
    public var vinKey: String
    public var vinIV: String
    public var homeAssistantURL: String
    public var homeAssistantToken: String
    public var homeAssistantEntityPrefix: String

    public init(
        mode: ConnectionMode = .liveEU,
        authGatewayHost: String = "gateway-pub-azure.zeekr.eu",
        gatewayHost: String = "eu-snc-tsp-api-gw.zeekrlife.com",
        email: String = "",
        password: String = "",
        countryCode: String = "SE",
        vin: String = "",
        appId: String = "",
        hmacAccessKey: String = "",
        hmacSecretKey: String = "",
        prodSecret: String = "",
        passwordPublicKey: String = "",
        vinKey: String = "",
        vinIV: String = "",
        homeAssistantURL: String = "",
        homeAssistantToken: String = "",
        homeAssistantEntityPrefix: String = "zeekr_7x"
    ) {
        self.mode = mode
        self.authGatewayHost = authGatewayHost
        self.gatewayHost = gatewayHost
        self.email = email
        self.password = password
        self.countryCode = countryCode
        self.vin = vin
        self.appId = appId
        self.hmacAccessKey = hmacAccessKey
        self.hmacSecretKey = hmacSecretKey
        self.prodSecret = prodSecret
        self.passwordPublicKey = passwordPublicKey
        self.vinKey = vinKey
        self.vinIV = vinIV
        self.homeAssistantURL = homeAssistantURL
        self.homeAssistantToken = homeAssistantToken
        self.homeAssistantEntityPrefix = homeAssistantEntityPrefix
    }

    private enum CodingKeys: String, CodingKey {
        case mode
        case authGatewayHost
        case gatewayHost
        case email
        case password
        case countryCode
        case vin
        case appId
        case hmacAccessKey
        case hmacSecretKey
        case prodSecret
        case passwordPublicKey
        case vinKey
        case vinIV
        case homeAssistantURL
        case homeAssistantToken
        case homeAssistantEntityPrefix
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedMode = try container.decodeIfPresent(ConnectionMode.self, forKey: .mode) ?? .liveEU
        self.mode = (decodedMode == .liveEU) ? .liveEU : .liveEU
        self.authGatewayHost = try container.decodeIfPresent(String.self, forKey: .authGatewayHost) ?? "gateway-pub-azure.zeekr.eu"
        self.gatewayHost = try container.decodeIfPresent(String.self, forKey: .gatewayHost) ?? "eu-snc-tsp-api-gw.zeekrlife.com"
        self.email = try container.decodeIfPresent(String.self, forKey: .email) ?? ""
        self.password = try container.decodeIfPresent(String.self, forKey: .password) ?? ""
        self.countryCode = try container.decodeIfPresent(String.self, forKey: .countryCode) ?? "SE"
        self.vin = try container.decodeIfPresent(String.self, forKey: .vin) ?? ""
        self.appId = try container.decodeIfPresent(String.self, forKey: .appId) ?? ""
        self.hmacAccessKey = try container.decodeIfPresent(String.self, forKey: .hmacAccessKey) ?? ""
        self.hmacSecretKey = try container.decodeIfPresent(String.self, forKey: .hmacSecretKey) ?? ""
        self.prodSecret = try container.decodeIfPresent(String.self, forKey: .prodSecret) ?? ""
        self.passwordPublicKey = try container.decodeIfPresent(String.self, forKey: .passwordPublicKey) ?? ""
        self.vinKey = try container.decodeIfPresent(String.self, forKey: .vinKey) ?? ""
        self.vinIV = try container.decodeIfPresent(String.self, forKey: .vinIV) ?? ""
        self.homeAssistantURL = try container.decodeIfPresent(String.self, forKey: .homeAssistantURL) ?? ""
        self.homeAssistantToken = try container.decodeIfPresent(String.self, forKey: .homeAssistantToken) ?? ""
        self.homeAssistantEntityPrefix = try container.decodeIfPresent(String.self, forKey: .homeAssistantEntityPrefix) ?? "zeekr_7x"
    }

    /// Trims whitespace and trailing slashes and validates an `http://` or `https://` Home Assistant base URL.
    public var parsedHomeAssistantURL: URL? {
        var trimmed = homeAssistantURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard !trimmed.isEmpty else {
            return nil
        }

        if !trimmed.contains("://") {
            trimmed = "http://\(trimmed)"
        }

        guard
            let components = URLComponents(string: trimmed),
            let scheme = components.scheme?.lowercased(),
            scheme == "http" || scheme == "https",
            let host = components.host,
            !host.isEmpty,
            let url = components.url
        else {
            return nil
        }

        return url
    }

    public var hasHomeAssistantConfig: Bool {
        parsedHomeAssistantURL != nil
            && !homeAssistantToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Safely constructs `https://\(authGatewayHost)`, falling back to `ZeekrEUConfiguration.productionEU.authBaseURL`.
    public var authGatewayURL: URL {
        Self.resolveHTTPSURL(
            from: authGatewayHost,
            fallback: ZeekrEUConfiguration.productionEU.authBaseURL
        )
    }

    /// Safely constructs `https://\(gatewayHost)`, falling back to `ZeekrEUConfiguration.productionEU.baseURL`.
    public var gatewayURL: URL {
        Self.resolveHTTPSURL(
            from: gatewayHost,
            fallback: ZeekrEUConfiguration.productionEU.baseURL
        )
    }

    private static func resolveHTTPSURL(from hostInput: String, fallback: URL) -> URL {
        var trimmed = hostInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return fallback
        }

        if trimmed.lowercased().hasPrefix("https://") {
            trimmed = String(trimmed.dropFirst("https://".count))
        } else if trimmed.lowercased().hasPrefix("http://") {
            trimmed = String(trimmed.dropFirst("http://".count))
        }
        trimmed = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        guard
            !trimmed.isEmpty,
            let url = URL(string: "https://\(trimmed)"),
            url.scheme == "https",
            let host = url.host,
            !host.isEmpty
        else {
            return fallback
        }

        return url
    }

    public var hasCredentials: Bool {
        !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
    }

    public var hasSigningKeys: Bool {
        !hmacAccessKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !hmacSecretKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func toSigningSecrets() -> ZeekrSigningSecrets? {
        guard hasSigningKeys else { return nil }
        let trimmedAccessKey = hmacAccessKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAppId = appId.trimmingCharacters(in: .whitespacesAndNewlines)
        return ZeekrSigningSecrets(
            appId: trimmedAppId.isEmpty ? trimmedAccessKey : trimmedAppId,
            hmacAccessKey: trimmedAccessKey,
            hmacSecretKey: hmacSecretKey.trimmingCharacters(in: .whitespacesAndNewlines),
            prodSecret: prodSecret.trimmingCharacters(in: .whitespacesAndNewlines),
            passwordPublicKey: passwordPublicKey.trimmingCharacters(in: .whitespacesAndNewlines),
            vinKey: vinKey.trimmingCharacters(in: .whitespacesAndNewlines),
            vinIV: vinIV.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
}

// MARK: - Keychain Error

public enum ZeekrKeychainError: Error, LocalizedError, Equatable, Sendable {
    case encodingFailed(String)
    case unhandledStatus(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .encodingFailed(let detail):
            return "Failed to encode Keychain item: \(detail)"
        case .unhandledStatus(let status):
            if let message = SecCopyErrorMessageString(status, nil) as String? {
                return "Keychain error (\(status)): \(message)"
            }
            return "Keychain error (\(status))"
        }
    }
}

// MARK: - Keychain Store

/// Secure device-only Keychain persistence for the Zeekr EU connection profile and bearer session.
public struct ZeekrKeychainStore: Sendable {
    public static let shared = ZeekrKeychainStore()

    private enum Account {
        static let profile = "zeekr.connection.profile"
        static let session = "zeekr.connection.session"
    }

    private let service: String

    public init(service: String = "com.nordic.zeekr7x.connection") {
        self.service = service
    }

    // MARK: Profile

    public func loadProfile() -> ZeekrConnectionProfile {
        guard let data = readData(account: Account.profile) else {
            return ZeekrConnectionProfile()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(ZeekrConnectionProfile.self, from: data)) ?? ZeekrConnectionProfile()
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

    public func loadSession() -> ZeekrSession? {
        guard let data = readData(account: Account.session) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ZeekrSession.self, from: data)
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
        deleteItem(account: Account.session)
    }

    public func clearAll() {
        deleteItem(account: Account.profile)
        deleteItem(account: Account.session)
    }

    // MARK: Security.framework Primitives

    private func baseQuery(account: String) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account
        ]
    }

    private func readData(account: String) -> Data? {
        var query = baseQuery(account: account)
        query[kSecReturnData] = kCFBooleanTrue
        query[kSecMatchLimit] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return data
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
            guard updateStatus == errSecSuccess else {
                throw ZeekrKeychainError.unhandledStatus(updateStatus)
            }
            return
        }

        throw ZeekrKeychainError.unhandledStatus(addStatus)
    }

    private func deleteItem(account: String) {
        let query = baseQuery(account: account)
        _ = SecItemDelete(query as CFDictionary)
    }
}
