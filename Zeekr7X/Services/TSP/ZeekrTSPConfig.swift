import Foundation

// MARK: - Zeekr EU TSP Architecture Overview
//
// Remote cloud telemetry and telematics command layer targeting the two-host Zeekr Europe
// Telematics Service Provider (TSP) protocol:
//   - Auth / Account Host:  https://gateway-pub-azure.zeekr.eu
//   - Vehicle API Gateway:  https://eu-snc-tsp-api-gw.zeekrlife.com
//
// Secret Hygiene:
// HMAC signing secrets (`ZEEKR_APP_ID`, `ZEEKR_HMAC_ACCESS_KEY`, `ZEEKR_HMAC_SECRET_KEY`,
// `ZEEKR_PROD_SECRET`, `ZEEKR_PASSWORD_PUBLIC_KEY`, `ZEEKR_VIN_KEY`, `ZEEKR_VIN_IV`)
// must never be hardcoded or committed to git.

// MARK: - Connection Mode

/// Transport mode selecting between the offline 2026 Zeekr 7X simulator
/// and the live EU TSP cloud.
public enum ConnectionMode: String, CaseIterable, Codable, Sendable {
    case demo = "Demo (Offline)"
    case liveEU = "Live EU Cloud"

    public var shortLabel: String {
        switch self {
        case .demo: "Demo"
        case .liveEU: "EU Cloud"
        }
    }
}

// MARK: - Connection Profile

/// Persisted connection configuration for EU TSP cloud credentials and signing keys.
///
/// Stored exclusively in the iOS Keychain via `ZeekrKeychainStore` using
/// `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`.
public struct ZeekrConnectionProfile: Equatable, Codable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public static let defaultAuthGatewayHost = "gateway-pub-azure.zeekr.eu"
    public static let defaultGatewayHost = "eu-snc-tsp-api-gw.zeekrlife.com"

    private static let allowedHostSuffixes = ["zeekr.eu", "zeekrlife.com"]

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

    public init(
        mode: ConnectionMode = .liveEU,
        authGatewayHost: String = ZeekrConnectionProfile.defaultAuthGatewayHost,
        gatewayHost: String = ZeekrConnectionProfile.defaultGatewayHost,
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
        vinIV: String = ""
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
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.mode = (try? container.decodeIfPresent(ConnectionMode.self, forKey: .mode)) ?? .liveEU
        self.authGatewayHost = try container.decodeIfPresent(String.self, forKey: .authGatewayHost) ?? Self.defaultAuthGatewayHost
        self.gatewayHost = try container.decodeIfPresent(String.self, forKey: .gatewayHost) ?? Self.defaultGatewayHost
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
    }

    public var description: String {
        "ZeekrConnectionProfile(mode: \(mode.rawValue), authGatewayHost: \(authGatewayHost), gatewayHost: \(gatewayHost), countryCode: \(countryCode), hasCredentials: \(hasCredentials), hasSigningKeys: \(hasSigningKeys), hasVIN: \(!vin.isEmpty))"
    }

    public var debugDescription: String { description }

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

    /// Validates and resolves an HTTPS gateway host against the Zeekr EU domain allowlist.
    /// Rejects non-HTTPS schemes, credentials, paths, queries, fragments, custom ports,
    /// bare hostnames, IP literals, and non-Zeekr domains.
    public static func resolveHTTPSURL(from hostInput: String) -> URL? {
        var trimmed = hostInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }

        if trimmed.lowercased().hasPrefix("https://") {
            trimmed = String(trimmed.dropFirst("https://".count))
        } else if trimmed.lowercased().hasPrefix("http://") {
            return nil
        } else if trimmed.contains("://") {
            return nil
        }

        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }

        guard
            !trimmed.isEmpty,
            !trimmed.contains("@"),
            !trimmed.contains("?"),
            !trimmed.contains("#"),
            !trimmed.contains("/"),
            !trimmed.contains("\\"),
            !trimmed.contains(":"),
            let components = URLComponents(string: "https://\(trimmed)"),
            components.scheme?.lowercased() == "https",
            let host = components.host?.lowercased(),
            !host.isEmpty,
            components.port == nil,
            components.user == nil,
            components.password == nil,
            components.query == nil,
            components.fragment == nil,
            components.path.isEmpty || components.path == "/",
            isAllowlistedHost(host),
            let url = components.url
        else {
            return nil
        }

        return url
    }

    public static func isAllowlistedHost(_ host: String) -> Bool {
        let lower = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty,
              !lower.contains(".."),
              lower.unicodeScalars.allSatisfy({ scalar in
                  let v = scalar.value
                  return (v >= 0x30 && v <= 0x39)
                      || (v >= 0x61 && v <= 0x7A)
                      || v == 0x2D
                      || v == 0x2E
              })
        else {
            return false
        }
        let labels = lower.split(separator: ".", omittingEmptySubsequences: false)
        let labelsValid = !labels.isEmpty && labels.allSatisfy { label in
            guard !label.isEmpty, label.count <= 63,
                  let first = label.unicodeScalars.first?.value,
                  let last = label.unicodeScalars.last?.value
            else { return false }
            let isAlnum: (UInt32) -> Bool = { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x7A) }
            return isAlnum(first) && isAlnum(last)
        }
        guard labelsValid else { return false }
        return allowedHostSuffixes.contains { suffix in
            lower == suffix || lower.hasSuffix(".\(suffix)")
        }
    }

    private static func resolveHTTPSURL(from hostInput: String, fallback: URL) -> URL {
        resolveHTTPSURL(from: hostInput) ?? fallback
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

// MARK: - Configuration

/// Configuration for the two-host Zeekr Europe TSP architecture.
public struct ZeekrEUConfiguration: Equatable, Sendable {
    public let baseURL: URL
    public let authBaseURL: URL
    public let regionCode: String
    public let apiSignatureVersion: String
    public let requestTimeout: TimeInterval

    private static let defaultBaseURL: URL = {
        var components = URLComponents()
        components.scheme = "https"
        components.host = ZeekrConnectionProfile.defaultGatewayHost
        return components.url ?? URL(fileURLWithPath: "/")
    }()

    private static let defaultAuthBaseURL: URL = {
        var components = URLComponents()
        components.scheme = "https"
        components.host = ZeekrConnectionProfile.defaultAuthGatewayHost
        return components.url ?? URL(fileURLWithPath: "/")
    }()

    public init(
        baseURL: URL? = nil,
        authBaseURL: URL? = nil,
        regionCode: String = "EU",
        apiSignatureVersion: String = "2.1",
        requestTimeout: TimeInterval = 20
    ) {
        self.baseURL = baseURL ?? Self.defaultBaseURL
        self.authBaseURL = authBaseURL ?? Self.defaultAuthBaseURL
        self.regionCode = regionCode
        self.apiSignatureVersion = apiSignatureVersion
        self.requestTimeout = requestTimeout
    }

    public static let productionEU = ZeekrEUConfiguration()
}

// MARK: - Signing Secrets

/// Local HMAC-SHA256 signing and transport encryption credentials extracted via
/// `Wysie/zeekr_key_extractor`.
public struct ZeekrSigningSecrets: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let appId: String
    public let hmacAccessKey: String
    public let hmacSecretKey: String
    public let prodSecret: String
    public let passwordPublicKey: String
    public let vinKey: String
    public let vinIV: String

    public init(
        appId: String,
        hmacAccessKey: String,
        hmacSecretKey: String,
        prodSecret: String = "",
        passwordPublicKey: String = "",
        vinKey: String = "",
        vinIV: String = ""
    ) {
        self.appId = appId
        self.hmacAccessKey = hmacAccessKey
        self.hmacSecretKey = hmacSecretKey
        self.prodSecret = prodSecret
        self.passwordPublicKey = passwordPublicKey
        self.vinKey = vinKey
        self.vinIV = vinIV
    }

    public var description: String {
        "ZeekrSigningSecrets(appId: \(appId), hasHMAC: \(!hmacAccessKey.isEmpty && !hmacSecretKey.isEmpty), hasProdSecret: \(!prodSecret.isEmpty), hasPasswordKey: \(!passwordPublicKey.isEmpty), hasVINKey: \(!vinKey.isEmpty && !vinIV.isEmpty))"
    }

    public var debugDescription: String { description }

    /// Loads signing secrets from environment variables, `Info.plist`, or bundled `zeekr_secrets.json`
    /// in Debug builds only. Release builds never auto-ingest bundled or environment secrets.
    public static func loadDefaultDebugSecrets() -> ZeekrSigningSecrets? {
        #if DEBUG
        return loadFromEnvironmentOrBundle()
        #else
        return nil
        #endif
    }

    /// Loads signing secrets from supplied environment variables, `infoDictionary`, or `bundle`.
    /// Gated behind `#if DEBUG` so Release builds never auto-ingest bundled or environment secrets.
    public static func loadFromEnvironmentOrBundle(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        infoDictionary: [String: Any]? = Bundle.main.infoDictionary,
        bundle: Bundle = .main
    ) -> ZeekrSigningSecrets? {
        #if DEBUG
        func resolve(_ key: String) -> String? {
            let envValue = environment[key]
            let bundleValue = infoDictionary?[key] as? String
            let candidate = (envValue?.isEmpty == false ? envValue : bundleValue)?
                .trimmingCharacters(in: .whitespacesAndNewlines)

            guard let value = candidate, !value.isEmpty, !isPlaceholder(value) else {
                return nil
            }
            return value
        }

        if let accessKey = resolve("ZEEKR_HMAC_ACCESS_KEY"),
           let secretKey = resolve("ZEEKR_HMAC_SECRET_KEY")
        {
            let appId = resolve("ZEEKR_APP_ID") ?? accessKey
            return ZeekrSigningSecrets(
                appId: appId,
                hmacAccessKey: accessKey,
                hmacSecretKey: secretKey,
                prodSecret: resolve("ZEEKR_PROD_SECRET") ?? "",
                passwordPublicKey: resolve("ZEEKR_PASSWORD_PUBLIC_KEY") ?? "",
                vinKey: resolve("ZEEKR_VIN_KEY") ?? "",
                vinIV: resolve("ZEEKR_VIN_IV") ?? ""
            )
        }

        return loadFromBundledSecretsJSON(bundle: bundle)
        #else
        return nil
        #endif
    }

    /// Loads signing secrets from a local gitignored `zeekr_secrets.json` inside `bundle` (Debug only).
    public static func loadFromBundledSecretsJSON(bundle: Bundle = .main) -> ZeekrSigningSecrets? {
        #if DEBUG
        var candidateURLs: [URL] = []
        if let bundleURL = bundle.url(forResource: "zeekr_secrets", withExtension: "json") {
            candidateURLs.append(bundleURL)
        }
        #if os(macOS)
        let cwdURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Zeekr7X/Config/zeekr_secrets.json")
        candidateURLs.append(cwdURL)
        #endif

        for url in candidateURLs where FileManager.default.fileExists(atPath: url.path) {
            guard
                let data = try? Data(contentsOf: url),
                let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else {
                continue
            }

            func jsonString(_ keys: [String]) -> String {
                for key in keys {
                    if let raw = dict[key] as? String {
                        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty, !isPlaceholder(trimmed) {
                            return trimmed
                        }
                    }
                }
                return ""
            }

            let accessKey = jsonString(["hmac_access_key", "hmacAccessKey"])
            let secretKey = jsonString(["hmac_secret_key", "hmacSecretKey"])
            guard !accessKey.isEmpty, !secretKey.isEmpty else {
                continue
            }

            let appId = jsonString(["app_id", "appId"])
            return ZeekrSigningSecrets(
                appId: appId.isEmpty ? accessKey : appId,
                hmacAccessKey: accessKey,
                hmacSecretKey: secretKey,
                prodSecret: jsonString(["prod_secret", "prodSecret"]),
                passwordPublicKey: jsonString(["password_public_key", "passwordPublicKey"]),
                vinKey: jsonString(["vin_key", "vinKey"]),
                vinIV: jsonString(["vin_iv", "vinIV"])
            )
        }

        return nil
        #else
        return nil
        #endif
    }

    private static func isPlaceholder(_ value: String) -> Bool {
        let upper = value.uppercased()
        return upper.hasPrefix("YOUR_")
            || upper.contains("PLACEHOLDER")
            || upper.contains("CHANGE_ME")
            || upper.contains("CHANGEME")
            || value.contains("$(")
    }
}

// MARK: - Credentials & Session

/// Zeekr EU account credentials.
public struct ZeekrCredentials: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let email: String
    public let password: String
    public let countryCode: String

    public init(email: String, password: String, countryCode: String = "SE") {
        self.email = email
        self.password = password
        self.countryCode = countryCode
    }

    public var description: String {
        "ZeekrCredentials(countryCode: \(countryCode), hasEmail: \(!email.isEmpty), hasPassword: \(!password.isEmpty))"
    }

    public var debugDescription: String { description }
}

/// Authenticated EU TSP bearer session.
public struct ZeekrSession: Codable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let accessToken: String
    public let refreshToken: String
    public let userId: String
    public let expiresAt: Date

    public init(accessToken: String, refreshToken: String, userId: String, expiresAt: Date) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.userId = userId
        self.expiresAt = expiresAt
    }

    public var isExpired: Bool {
        isExpired(at: Date())
    }

    public func isExpired(at referenceDate: Date) -> Bool {
        referenceDate >= expiresAt
    }

    public var description: String {
        "ZeekrSession(hasAccessToken: \(!accessToken.isEmpty), hasRefreshToken: \(!refreshToken.isEmpty), expiresAt: \(expiresAt))"
    }

    public var debugDescription: String { description }
}

// MARK: - Discovered Vehicles

/// Vehicle metadata discovered from `GET /vehicle/list` on the Zeekr EU TSP account.
public struct DiscoveredVehicle: Identifiable, Equatable, Codable, Sendable {
    public var id: String { vin }
    public let vin: String
    public let modelName: String
    public let plateNumber: String?
    public let series: String?
    public let osVersion: String?

    public init(
        vin: String,
        modelName: String,
        plateNumber: String? = nil,
        series: String? = nil,
        osVersion: String? = nil
    ) {
        self.vin = vin
        self.modelName = modelName
        self.plateNumber = plateNumber
        self.series = series
        self.osVersion = osVersion
    }
}

// MARK: - API Errors

/// Errors raised by the Zeekr EU TSP API client.
public enum ZeekrAPIError: Error, LocalizedError, Equatable, Sendable {
    case missingSigningSecrets
    case passwordEncryptionFailed
    case vinEncryptionFailed
    case invalidVIN
    case unauthenticated
    case sessionExpired
    case invalidURL
    case httpStatus(Int, String)
    case encodingFailed(String)
    case decodingFailed(String)
    case commandRejected(code: String, reason: String)
    case stubNotConfiguredForLiveNetwork

    public var errorDescription: String? {
        switch self {
        case .missingSigningSecrets:
            return "Zeekr EU TSP signing secrets are missing. Populate your HMAC and Prod Secret keys in EU Cloud settings."
        case .passwordEncryptionFailed:
            return "Password RSA encryption failed. Verify your extracted Password Public Key in EU Cloud settings."
        case .vinEncryptionFailed:
            return "VIN AES encryption failed. Verify your extracted VIN AES Key and IV in EU Cloud settings."
        case .invalidVIN:
            return "Invalid vehicle identification number (VIN)."
        case .unauthenticated:
            return "No active Zeekr EU TSP session. Authenticate with a secondary shared Zeekr account first."
        case .sessionExpired:
            return "Zeekr EU TSP session has expired. Refresh the session token and retry."
        case .invalidURL:
            return "Unable to construct a valid Zeekr EU TSP endpoint URL."
        case .httpStatus(let code, let body):
            return "Zeekr EU TSP returned HTTP \(code): \(body)"
        case .encodingFailed(let detail):
            return "Failed to encode Zeekr EU TSP request payload: \(detail)"
        case .decodingFailed(let detail):
            return "Failed to decode Zeekr EU TSP response payload: \(detail)"
        case .commandRejected(let code, let reason):
            return "Vehicle telematics command rejected (\(code)): \(reason)"
        case .stubNotConfiguredForLiveNetwork:
            return "ZeekrEUTSPClient is running in safe stub mode. Enable live network mode after configuring EU Cloud credentials and keys."
        }
    }
}
