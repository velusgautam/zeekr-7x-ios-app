import CommonCrypto
import CryptoKit
import Foundation
import Security

// MARK: - Zeekr EU TSP Architecture Overview
//
// This module implements the remote cloud telemetry and telematics command layer targeting
// the two-host Zeekr Europe Telematics Service Provider (TSP) protocol:
//   - Auth / Account Host:  https://gateway-pub-azure.zeekr.eu
//   - Vehicle API Gateway:  https://eu-snc-tsp-api-gw.zeekrlife.com
//
// Protocol references:
// - Community reverse-engineered EU TSP REST & telematics schemas:
//   `Fryyyyy/zeekr_ev_api` and `borconi/openzeekr`
// - Local HMAC signing key extraction utility:
//   `Wysie/zeekr_key_extractor`
//
// Operational & Security Notes:
// 1. Secondary Shared Account:
//    The official Zeekr EU mobile app enforces single-session authentication and will sign out
//    if the same credentials authenticate from another client. Create a secondary Zeekr account
//    and share vehicle access to it from the primary owner account.
// 2. Offline Digital Key Scope:
//    Proximity unlock and offline driving are handled natively by Apple Wallet Car Key
//    (Zeekr OS 2.1+). This client focuses strictly on remote cloud telemetry, telematics
//    commands, Home Screen widgets, and charging/climate Live Activities.
// 3. Secret Hygiene:
//    HMAC signing secrets (`ZEEKR_APP_ID`, `ZEEKR_HMAC_ACCESS_KEY`, `ZEEKR_HMAC_SECRET_KEY`,
//    and optional `ZEEKR_PROD_SECRET`, `ZEEKR_PASSWORD_PUBLIC_KEY`, `ZEEKR_VIN_KEY`, `ZEEKR_VIN_IV`)
//    must NEVER be hardcoded or committed to git. Populate them locally in gitignored
//    `Zeekr7X/Config/Secrets.xcconfig`, Keychain, or runtime environment variables.

// MARK: - Configuration

/// Configuration for the two-host Zeekr Europe TSP architecture
/// (`gateway-pub-azure.zeekr.eu` for account auth and `eu-snc-tsp-api-gw.zeekrlife.com` for vehicle APIs).
public struct ZeekrEUConfiguration: Equatable, Sendable {
    public let baseURL: URL
    public let authBaseURL: URL
    public let regionCode: String
    public let apiSignatureVersion: String
    public let requestTimeout: TimeInterval

    public init(
        baseURL: URL = URL(string: "https://eu-snc-tsp-api-gw.zeekrlife.com")!,
        authBaseURL: URL = URL(string: "https://gateway-pub-azure.zeekr.eu")!,
        regionCode: String = "EU",
        apiSignatureVersion: String = "2.1",
        requestTimeout: TimeInterval = 20
    ) {
        self.baseURL = baseURL
        self.authBaseURL = authBaseURL
        self.regionCode = regionCode
        self.apiSignatureVersion = apiSignatureVersion
        self.requestTimeout = requestTimeout
    }

    public static let productionEU = ZeekrEUConfiguration()
}

// MARK: - Signing Secrets

/// Local HMAC-SHA256 signing and transport encryption credentials extracted via
/// `Wysie/zeekr_key_extractor`.
///
/// Secrets are loaded strictly from Keychain, runtime environment variables, or local gitignored
/// `Secrets.xcconfig` values exposed through `Info.plist`. They are never hardcoded.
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

    /// Loads signing secrets from environment variables, `Bundle.main.infoDictionary`, or a local
    /// gitignored `zeekr_secrets.json` resource bundled in the app.
    ///
    /// Returns `nil` cleanly if required keys are missing, blank, or still contain template placeholders.
    public static func loadFromEnvironmentOrBundle(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        infoDictionary: [String: Any]? = Bundle.main.infoDictionary,
        bundle: Bundle = .main
    ) -> ZeekrSigningSecrets? {
        func resolve(_ key: String) -> String? {
            let envValue = environment[key]
            let bundleValue = infoDictionary?[key] as? String
            let candidate = (envValue?.isEmpty == false ? envValue : bundleValue)?
                .trimmingCharacters(in: .whitespacesAndNewlines)

            guard let value = candidate, !value.isEmpty else {
                return nil
            }
            if isPlaceholder(value) {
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
    }

    /// Loads signing secrets from a local gitignored `zeekr_secrets.json` bundled with the app.
    public static func loadFromBundledSecretsJSON(bundle: Bundle = .main) -> ZeekrSigningSecrets? {
        var candidateURLs: [URL] = []
        if let bundleURL = bundle.url(forResource: "zeekr_secrets", withExtension: "json") {
            candidateURLs.append(bundleURL)
        }
        #if DEBUG && os(macOS)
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
///
/// Recommendation: authenticate using a secondary Zeekr account that has been granted shared
/// vehicle access so the official Zeekr app on the primary account is not signed out.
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

// MARK: - Diagnostics & Discovered Vehicles

/// Structured diagnostic record emitted for every live EU TSP HTTP request/response cycle.
/// Sensitive headers (`Authorization`) and credential values are never recorded.
public struct APIDiagnosticEntry: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let method: String
    public let path: String
    public let statusCode: Int?
    public let durationMs: Int
    public let isSuccess: Bool
    public let summary: String
    public let responsePreview: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        method: String,
        path: String,
        statusCode: Int?,
        durationMs: Int,
        isSuccess: Bool,
        summary: String,
        responsePreview: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.method = method
        self.path = path
        self.statusCode = statusCode
        self.durationMs = durationMs
        self.isSuccess = isSuccess
        self.summary = summary
        self.responsePreview = responsePreview
    }
}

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

// MARK: - Cryptography Helpers

/// Native cryptographic helpers (CryptoKit, Security, CommonCrypto) for EU TSP request signing,
/// RSA password encryption, and AES-128-CBC VIN header encryption.
public enum ZeekrCrypto {
    /// Returns the lowercase 32-character hexadecimal MD5 digest of `data`.
    public static func md5Hex(_ data: Data) -> String {
        let digest = Insecure.MD5.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Encrypts `password` using RSA PKCS#1 v1.5 with an X.509 SPKI or PKCS#1 public key
    /// provided in PEM or raw Base64 DER format, returning a Base64 ciphertext string.
    public static func encryptPasswordRSA(_ password: String, publicKeyPEMOrBase64: String) -> String? {
        let stripped = publicKeyPEMOrBase64
            .replacingOccurrences(of: "-----BEGIN PUBLIC KEY-----", with: "")
            .replacingOccurrences(of: "-----END PUBLIC KEY-----", with: "")
            .replacingOccurrences(of: "-----BEGIN RSA PUBLIC KEY-----", with: "")
            .replacingOccurrences(of: "-----END RSA PUBLIC KEY-----", with: "")
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()

        guard
            !stripped.isEmpty,
            let keyData = Data(base64Encoded: stripped, options: [.ignoreUnknownCharacters]),
            !keyData.isEmpty
        else {
            return nil
        }

        guard let secKey = createRSAPublicSecKey(from: keyData) else {
            return nil
        }

        let plaintext = Data(password.utf8) as CFData
        var error: Unmanaged<CFError>?
        guard let encrypted = SecKeyCreateEncryptedData(
            secKey,
            .rsaEncryptionPKCS1,
            plaintext,
            &error
        ) else {
            _ = error?.takeRetainedValue()
            return nil
        }

        return (encrypted as Data).base64EncodedString()
    }

    /// Encrypts `vin` using AES-128-CBC with PKCS#7 padding and a 16-byte key and IV,
    /// returning a Base64 ciphertext string.
    public static func encryptVINAES128CBC(_ vin: String, key: String, iv: String) -> String? {
        guard
            let keyData = resolveAES128Bytes(key),
            let ivData = resolveAES128Bytes(iv)
        else {
            return nil
        }

        let plaintext = Data(vin.utf8)
        let bufferSize = plaintext.count + kCCBlockSizeAES128
        var buffer = Data(count: bufferSize)
        var numBytesEncrypted: size_t = 0

        let status: CCCryptorStatus = buffer.withUnsafeMutableBytes { outBytes in
            plaintext.withUnsafeBytes { inBytes in
                keyData.withUnsafeBytes { keyBytes in
                    ivData.withUnsafeBytes { ivBytes in
                        CCCrypt(
                            CCOperation(kCCEncrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyBytes.baseAddress,
                            kCCKeySizeAES128,
                            ivBytes.baseAddress,
                            inBytes.baseAddress,
                            plaintext.count,
                            outBytes.baseAddress,
                            bufferSize,
                            &numBytesEncrypted
                        )
                    }
                }
            }
        }

        guard status == kCCSuccess else {
            return nil
        }

        buffer.removeSubrange(numBytesEncrypted..<buffer.count)
        return buffer.base64EncodedString()
    }

    // MARK: Private Crypto Helpers

    private static func createRSAPublicSecKey(from derData: Data) -> SecKey? {
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPublic
        ]

        var error: Unmanaged<CFError>?
        if let key = SecKeyCreateWithData(derData as CFData, attributes as CFDictionary, &error) {
            return key
        }
        _ = error?.takeRetainedValue()
        error = nil

        // Fallback: unwrap X.509 SubjectPublicKeyInfo (SPKI) RSA OID header to PKCS#1 DER.
        guard let unwrapped = stripRSASPKIHeader(from: derData) else {
            return nil
        }
        guard let fallbackKey = SecKeyCreateWithData(unwrapped as CFData, attributes as CFDictionary, &error) else {
            _ = error?.takeRetainedValue()
            return nil
        }
        return fallbackKey
    }

    private static func stripRSASPKIHeader(from spki: Data) -> Data? {
        guard spki.first == 0x30 else {
            return nil
        }
        // ASN.1 OID 1.2.840.113549.1.1.1 (rsaEncryption) + NULL
        let rsaOIDAndNull: [UInt8] = [
            0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01,
            0x05, 0x00
        ]
        guard let oidRange = spki.range(of: Data(rsaOIDAndNull)) else {
            return nil
        }

        var index = oidRange.upperBound
        // Expect BIT STRING tag (0x03)
        guard index < spki.endIndex, spki[index] == 0x03 else {
            return nil
        }
        index += 1
        guard index < spki.endIndex else { return nil }

        // Parse DER length (reject indefinite length 0x80 and oversized length-of-length)
        let lengthByte = spki[index]
        index += 1
        let bitStringLength: Int
        if (lengthByte & 0x80) == 0 {
            bitStringLength = Int(lengthByte)
        } else {
            let count = Int(lengthByte & 0x7F)
            guard count > 0, count <= 4, index + count <= spki.endIndex else { return nil }
            var length = 0
            for offset in 0..<count {
                length = (length << 8) | Int(spki[index + offset])
            }
            index += count
            bitStringLength = length
        }

        guard bitStringLength >= 2, index + bitStringLength <= spki.endIndex else {
            return nil
        }
        let bitStringEnd = index + bitStringLength

        // Skip leading unused-bits byte (0x00) in BIT STRING
        guard index < bitStringEnd, spki[index] == 0x00 else {
            return nil
        }
        index += 1
        guard index < bitStringEnd else { return nil }

        return Data(spki[index..<bitStringEnd])
    }

    private static func resolveAES128Bytes(_ input: String) -> Data? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let utf8 = Data(trimmed.utf8)
        if utf8.count == kCCKeySizeAES128 {
            return utf8
        }

        // Support 32-char hexadecimal encoded 16-byte material
        if trimmed.count == kCCKeySizeAES128 * 2, let hexData = decodeHex(trimmed), hexData.count == kCCKeySizeAES128 {
            return hexData
        }

        // Support Base64 encoded 16-byte material
        if let b64 = Data(base64Encoded: trimmed), b64.count == kCCKeySizeAES128 {
            return b64
        }

        return nil
    }

    private static func decodeHex(_ hex: String) -> Data? {
        let chars = Array(hex)
        guard chars.count % 2 == 0 else { return nil }
        var bytes = Data(capacity: chars.count / 2)
        var i = 0
        while i < chars.count {
            guard let byte = UInt8(String(chars[i...i + 1]), radix: 16) else {
                return nil
            }
            bytes.append(byte)
            i += 2
        }
        return bytes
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
    case decodingFailed(String)
    case commandRejected(code: String, reason: String)
    case stubNotConfiguredForLiveNetwork

    public var errorDescription: String? {
        switch self {
        case .missingSigningSecrets:
            return "Zeekr EU TSP HMAC signing secrets are missing. Populate gitignored Secrets.xcconfig via Wysie/zeekr_key_extractor."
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
        case .decodingFailed(let detail):
            return "Failed to decode Zeekr EU TSP response payload: \(detail)"
        case .commandRejected(let code, let reason):
            return "Vehicle telematics command rejected (\(code)): \(reason)"
        case .stubNotConfiguredForLiveNetwork:
            return "ZeekrEUTSPClient is running in safe stub mode. Enable live network mode after verifying local Secrets.xcconfig and EU TSP DTO mappings."
        }
    }
}

// MARK: - EU TSP Endpoints

/// Zeekr Europe TSP REST endpoints across the Auth/Account host (`gateway-pub-azure.zeekr.eu`)
/// and the Vehicle API Gateway (`eu-snc-tsp-api-gw.zeekrlife.com`).
public enum ZeekrEUTSPEndpoint: Equatable, Sendable {
    public enum HostTarget: Equatable, Sendable {
        case auth
        case vehicleGateway
    }

    // Auth / Account Host (gateway-pub-azure.zeekr.eu)
    case loginByEmailEncrypt
    case checkUserV2
    case userInfo
    case tspCode
    case regionURL

    // Vehicle API Gateway (eu-snc-tsp-api-gw.zeekrlife.com)
    case login
    case refreshToken
    case vehicleList
    case vehicleStatus(vin: String, latest: Bool = false)
    case remoteControlState(vin: String)
    case remoteCommand(vin: String, serviceId: String)
    case ecarxControl(vin: String)
    case appHeartbeat(vin: String? = nil)
    case chargingControl(vin: String)
    case chargingStatusQRVS(vin: String)
    case latestSoc(vin: String)
    case getChargingPlan(vin: String)
    case setChargingPlan(vin: String)
    case getLatestTravelPlan(vin: String)
    case setTravelPlan(vin: String)
    case tripList(vin: String, page: Int, pageSize: Int)
    case tripTrackpoints(vin: String, tripId: String)

    public var hostTarget: HostTarget {
        switch self {
        case .loginByEmailEncrypt, .checkUserV2, .userInfo, .tspCode, .regionURL:
            return .auth
        case .login,
             .refreshToken,
             .vehicleList,
             .vehicleStatus,
             .remoteControlState,
             .remoteCommand,
             .ecarxControl,
             .appHeartbeat,
             .chargingControl,
             .chargingStatusQRVS,
             .latestSoc,
             .getChargingPlan,
             .setChargingPlan,
             .getLatestTravelPlan,
             .setTravelPlan,
             .tripList,
             .tripTrackpoints:
            return .vehicleGateway
        }
    }

    public var httpMethod: String {
        switch self {
        case .loginByEmailEncrypt,
             .checkUserV2,
             .userInfo,
             .login,
             .refreshToken,
             .remoteCommand,
             .appHeartbeat,
             .chargingControl,
             .setChargingPlan,
             .setTravelPlan:
            return "POST"
        case .ecarxControl:
            return "PUT"
        case .tspCode,
             .regionURL,
             .vehicleList,
             .vehicleStatus,
             .remoteControlState,
             .chargingStatusQRVS,
             .latestSoc,
             .getChargingPlan,
             .getLatestTravelPlan,
             .tripList,
             .tripTrackpoints:
            return "GET"
        }
    }

    public var path: String {
        switch self {
        case .loginByEmailEncrypt:
            return "/zeekr-cuc-idaas/auth/loginByEmailEncrypt"
        case .checkUserV2:
            return "/zeekr-cuc-idaas/auth/checkUserV2"
        case .userInfo:
            return "/zeekr-cuc-idaas/user/info"
        case .tspCode:
            return "/zeekr-cuc-idaas/user/tspCode"
        case .regionURL:
            return "/overseas-app/region/url"
        case .login, .refreshToken:
            return "/ms-user-auth/v1.0/auth/login"
        case .vehicleList:
            return "/ms-app-bff/api/v4.0/veh/vehicle-list"
        case .vehicleStatus:
            return "/ms-vehicle-status/api/v1.0/vehicle/status/latest"
        case .remoteControlState:
            return "/ms-app-bff/api/v1.0/remoteControl/getVehicleState"
        case .remoteCommand:
            return "/ms-remote-control/v1.0/remoteControl/control"
        case .ecarxControl(let vin):
            return "/remote-control/vehicle/telematics/\(vin)"
        case .appHeartbeat(let vin):
            let _ = vin
            return "/ms-app-online-manager/api/v1.0/app/hb"
        case .chargingControl:
            return "/ms-charge-manage/api/v1.0/charge/control"
        case .chargingStatusQRVS:
            return "/ms-vehicle-status/api/v1.0/vehicle/status/qrvs"
        case .latestSoc:
            return "/ms-charge-manage/api/v1.0/charge/getLatestSoc"
        case .getChargingPlan:
            return "/ms-charge-manage/api/v1.0/charge/getChargingPlan"
        case .setChargingPlan:
            return "/ms-charge-manage/api/v1.0/charge/setChargingPlan"
        case .getLatestTravelPlan:
            return "/ms-charge-manage/api/v1.0/charge/getLatestTravelPlan"
        case .setTravelPlan:
            return "/ms-charge-manage/api/v1.0/charge/setTravelPlan"
        case .tripList:
            return "/ms-vehicle-trail/v1.0/journalLog/trip/listForPage"
        case .tripTrackpoints:
            return "/ms-vehicle-trail/v1.0/journalLog/trackpoint/list"
        }
    }

    public var queryItems: [URLQueryItem] {
        switch self {
        case .tspCode:
            return [
                URLQueryItem(
                    name: "tspClientId",
                    value: "1JwLroFkFFIpgFGdTRrm4_nzkkwDkfHj7RxJQb7J8tc"
                )
            ]
        case .vehicleList:
            return [URLQueryItem(name: "needSharedCar", value: "true")]
        case .vehicleStatus(_, let latest):
            return [
                URLQueryItem(name: "latest", value: latest ? "true" : "false"),
                URLQueryItem(name: "target", value: "new")
            ]
        case .tripList(_, let page, let pageSize):
            return [
                URLQueryItem(name: "page", value: String(page)),
                URLQueryItem(name: "pageSize", value: String(pageSize))
            ]
        case .tripTrackpoints(_, let tripId):
            return [URLQueryItem(name: "tripId", value: tripId)]
        case .loginByEmailEncrypt,
             .checkUserV2,
             .userInfo,
             .regionURL,
             .login,
             .refreshToken,
             .remoteControlState,
             .remoteCommand,
             .ecarxControl,
             .appHeartbeat,
             .chargingControl,
             .chargingStatusQRVS,
             .latestSoc,
             .getChargingPlan,
             .setChargingPlan,
             .getLatestTravelPlan,
             .setTravelPlan:
            return []
        }
    }

    public var requiresAuthentication: Bool {
        switch self {
        case .loginByEmailEncrypt, .checkUserV2, .regionURL, .login, .refreshToken:
            return false
        case .userInfo,
             .tspCode,
             .vehicleList,
             .vehicleStatus,
             .remoteControlState,
             .remoteCommand,
             .ecarxControl,
             .appHeartbeat,
             .chargingControl,
             .chargingStatusQRVS,
             .latestSoc,
             .getChargingPlan,
             .setChargingPlan,
             .getLatestTravelPlan,
             .setTravelPlan,
             .tripList,
             .tripTrackpoints:
            return true
        }
    }

    /// Returns the VIN for VIN-scoped endpoints so `buildSignedRequest` attaches
    /// `X-VIN` (AES-128-CBC encrypted when `vinKey`/`vinIV` are configured).
    public var vinForHeader: String? {
        switch self {
        case .loginByEmailEncrypt,
             .checkUserV2,
             .userInfo,
             .tspCode,
             .regionURL,
             .login,
             .refreshToken,
             .vehicleList:
            return nil
        case .appHeartbeat(let vin):
            return vin
        case .vehicleStatus(let vin, _),
             .remoteControlState(let vin),
             .remoteCommand(let vin, _),
             .ecarxControl(let vin),
             .chargingControl(let vin),
             .chargingStatusQRVS(let vin),
             .latestSoc(let vin),
             .getChargingPlan(let vin),
             .setChargingPlan(let vin),
             .getLatestTravelPlan(let vin),
             .setTravelPlan(let vin),
             .tripList(let vin, _, _),
             .tripTrackpoints(let vin, _):
            return vin
        }
    }

    public var vin: String? {
        vinForHeader
    }
}

// MARK: - HMAC-SHA256 Request Signer

/// Computes deterministic HMAC-SHA256 `X-SIGNATURE` headers for Zeekr EU TSP requests.
public struct ZeekrRequestSigner: Sendable {
    public let secrets: ZeekrSigningSecrets
    public let signatureVersion: String

    public init(secrets: ZeekrSigningSecrets, signatureVersion: String = "1.0") {
        self.secrets = secrets
        self.signatureVersion = signatureVersion
    }

    /// Builds the legacy deterministic canonical signing string:
    /// `"\(method)\n\(path)\n\(query)\n\(bodySHA256Base64)\n\(timestampMs)\n\(nonce)"`
    public func canonicalString(
        method: String,
        path: String,
        query: String = "",
        body: Data? = nil,
        timestampMs: Int64,
        nonce: String
    ) -> String {
        let bodyDigest = SHA256.hash(data: body ?? Data())
        let bodySHA256Base64 = Data(bodyDigest).base64EncodedString()
        return "\(method.uppercased())\n\(path)\n\(query)\n\(bodySHA256Base64)\n\(timestampMs)\n\(nonce)"
    }

    /// Builds the `openzeekr` / `zeekr_ev_api` canonical signing payload used when `prodSecret` is set:
    /// sorted lowercased `x-api*` headers + query + MD5 hex body hash + HTTP method + path.
    public func openZeekrCanonicalString(
        method: String,
        path: String,
        query: String = "",
        body: Data? = nil,
        timestampMs: Int64,
        nonce: String,
        extraHeaders: [String: String] = [:]
    ) -> String {
        var apiHeaders: [String: String] = [
            "x-api-signature-nonce": nonce,
            "x-api-signature-version": signatureVersion
        ]
        for (key, value) in extraHeaders {
            let lower = key.lowercased()
            if lower.hasPrefix("x-api") {
                apiHeaders[lower] = value
            }
        }

        let sortedXApiHeaders = apiHeaders
            .keys
            .sorted()
            .map { "\($0):\(apiHeaders[$0] ?? "")" }
            .joined(separator: "\n")

        let bodyMD5Hex = ZeekrCrypto.md5Hex(body ?? Data())
        return "\(sortedXApiHeaders)\n\n\(query)\n\(bodyMD5Hex)\n\(timestampMs)\n\(method.uppercased())\n\(path)"
    }

    /// Computes signed Zeekr EU TSP HTTP headers deterministically.
    public func sign(
        method: String,
        path: String,
        query: String = "",
        body: Data? = nil,
        timestampMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        nonce: String = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(),
        accessToken: String? = nil,
        vin: String? = nil
    ) -> [String: String] {
        let signatureBase64: String
        if !secrets.prodSecret.isEmpty {
            let canonical = openZeekrCanonicalString(
                method: method,
                path: path,
                query: query,
                body: body,
                timestampMs: timestampMs,
                nonce: nonce
            )
            let key = SymmetricKey(data: Data(secrets.prodSecret.utf8))
            let authenticationCode = HMAC<SHA256>.authenticationCode(
                for: Data(canonical.utf8),
                using: key
            )
            signatureBase64 = Data(authenticationCode).base64EncodedString()
        } else {
            let canonical = canonicalString(
                method: method,
                path: path,
                query: query,
                body: body,
                timestampMs: timestampMs,
                nonce: nonce
            )
            let key = SymmetricKey(data: Data(secrets.hmacSecretKey.utf8))
            let authenticationCode = HMAC<SHA256>.authenticationCode(
                for: Data(canonical.utf8),
                using: key
            )
            signatureBase64 = Data(authenticationCode).base64EncodedString()
        }

        var headers: [String: String] = [
            "X-APP-ID": secrets.appId,
            "X-HMAC-ACCESS-KEY": secrets.hmacAccessKey,
            "X-API-SIGNATURE-VERSION": signatureVersion,
            "X-API-SIGNATURE-NONCE": nonce,
            "X-TIMESTAMP": String(timestampMs),
            "X-SIGNATURE": signatureBase64,
            "X-OPERATOR-CODE": "ZEEKR_EU",
            "Content-Type": "application/json"
        ]

        if let token = accessToken, !token.isEmpty {
            headers["Authorization"] = "Bearer \(token)"
        }

        if let vin, !vin.isEmpty {
            let identifier: String
            if !secrets.vinKey.isEmpty,
               !secrets.vinIV.isEmpty,
               let encryptedVIN = ZeekrCrypto.encryptVINAES128CBC(
                   vin,
                   key: secrets.vinKey,
                   iv: secrets.vinIV
               ) {
                identifier = encryptedVIN
            } else {
                identifier = vin
            }
            headers["X-VEHICLE-IDENTIFIER"] = identifier
            headers["X-VEHICLE-SERIES"] = "7X"
        }

        return headers
    }

    /// Applies signed Zeekr EU TSP headers directly to a `URLRequest`.
    public func applyHeaders(
        to request: inout URLRequest,
        timestampMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        nonce: String = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(),
        accessToken: String? = nil,
        vin: String? = nil
    ) {
        let method = request.httpMethod ?? "GET"
        let components = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        let path = components?.percentEncodedPath ?? request.url?.path ?? "/"
        let query = components?.percentEncodedQuery ?? ""

        let headers = sign(
            method: method,
            path: path,
            query: query,
            body: request.httpBody,
            timestampMs: timestampMs,
            nonce: nonce,
            accessToken: accessToken,
            vin: vin
        )

        for (headerField, value) in headers {
            request.setValue(value, forHTTPHeaderField: headerField)
        }
    }

    // MARK: Host 1 Signing (zeekr_hmac.py exact 1:1 port)

    private static let gmtDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter
    }()

    /// Applies Host 1 (`gateway-pub-azure.zeekr.eu`) default headers and HMAC-SHA256 signing
    /// headers matching `zeekr_ev_api/zeekr_hmac.py` 1:1.
    public static func applyHost1HMACHeaders(
        to request: inout URLRequest,
        accessKey: String,
        secretKey: String,
        countryCode: String = "SE",
        authToken: String? = nil,
        gmtDate: String? = nil
    ) {
        let defaultHeaders: [(String, String)] = [
            ("accept-encoding", "gzip"),
            ("accept-language", "en-AU"),
            ("app-authorization", "1003"),
            ("app-code", "32816dbd-ff17-47b7-e250-5dae7d9f8cd4"),
            ("appcode", "eu-app"),
            ("appid", "TSP"),
            ("appsecret", "zeekr_tis"),
            ("appversion", "1.4.1"),
            ("call-source", "android"),
            ("client-id", "1JwLroFkFFIpgFGdTRrm4_nzkkwDkfHj7RxJQb7J8tc"),
            ("Content-Type", "application/json; charset=UTF-8"),
            ("country", countryCode),
            ("device-name", "SM-A525F"),
            ("device-type", "app"),
            ("language", "en"),
            ("msgappid", "11002"),
            ("msgclientid", "1003"),
            ("registcountry", countryCode),
            ("tmp-tenant-code", "3300743799505195008"),
            ("user-agent", "Device/samsungAppName/com.zeekr.overseasAppVersion/3.0.6Platform/androidOSVersion/14Ditto/true")
        ]
        for (field, value) in defaultHeaders {
            request.setValue(value, forHTTPHeaderField: field)
        }
        if let authToken, !authToken.isEmpty {
            request.setValue(authToken, forHTTPHeaderField: "authorization")
        }

        let resolvedDate: String
        if let gmtDate, !gmtDate.isEmpty {
            resolvedDate = gmtDate
        } else {
            resolvedDate = gmtDateFormatter.string(from: Date())
        }

        let components = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        let rawPath = components?.percentEncodedPath ?? request.url?.path ?? ""
        let pathSegments = rawPath.split(separator: "/").map(String.init)
        let canonicalPath = pathSegments.isEmpty ? "/" : "/" + pathSegments.joined(separator: "/")

        let rawQuery = components?.percentEncodedQuery ?? request.url?.query ?? ""
        let canonicalQuery: String
        if rawQuery.isEmpty {
            canonicalQuery = ""
        } else {
            var pairs: [(key: String, value: String)] = []
            for part in rawQuery.split(separator: "&", omittingEmptySubsequences: true) {
                if let eqIndex = part.firstIndex(of: "=") {
                    let key = String(part[..<eqIndex])
                    let value = String(part[part.index(after: eqIndex)...])
                    pairs.append((key: key, value: value))
                } else {
                    pairs.append((key: String(part), value: ""))
                }
            }
            pairs.sort { lhs, rhs in
                let lhsLower = lhs.key.lowercased()
                let rhsLower = rhs.key.lowercased()
                if lhsLower != rhsLower {
                    return lhsLower < rhsLower
                }
                return lhs.key < rhs.key
            }
            canonicalQuery = pairs.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
        }

        let method = (request.httpMethod ?? "GET").uppercased()
        let signString = "\(method)\n\(canonicalPath)\n\(canonicalQuery)\n\(accessKey)\n\(resolvedDate)\n"

        let symmetricKey = SymmetricKey(data: Data(secretKey.utf8))
        let signatureCode = HMAC<SHA256>.authenticationCode(
            for: Data(signString.utf8),
            using: symmetricKey
        )
        let signatureBase64 = Data(signatureCode).base64EncodedString()

        let bodyUTF8Data: Data
        if let httpBody = request.httpBody, !httpBody.isEmpty {
            if let bodyString = String(data: httpBody, encoding: .utf8) {
                bodyUTF8Data = Data(bodyString.utf8)
            } else {
                bodyUTF8Data = httpBody
            }
        } else {
            bodyUTF8Data = Data()
        }
        let digestCode = HMAC<SHA256>.authenticationCode(
            for: bodyUTF8Data,
            using: symmetricKey
        )
        let digestBase64 = Data(digestCode).base64EncodedString()

        request.setValue(signatureBase64, forHTTPHeaderField: "X-HMAC-SIGNATURE")
        request.setValue(digestBase64, forHTTPHeaderField: "X-HMAC-DIGEST")
        request.setValue("hmac-sha256", forHTTPHeaderField: "X-HMAC-ALGORITHM")
        request.setValue(accessKey, forHTTPHeaderField: "X-HMAC-ACCESS-KEY")
        request.setValue(resolvedDate, forHTTPHeaderField: "X-DATE")
    }

    // MARK: Host 2 Signing (zeekr_app_sig.py exact 1:1 port)

    /// Applies Host 2 (`eu-snc-tsp-api-gw.zeekrlife.com`) Vehicle API Gateway headers and
    /// `X-SIGNATURE` matching `zeekr_ev_api/zeekr_app_sig.py` 1:1.
    public static func applyHost2AppSigHeaders(
        to request: inout URLRequest,
        prodSecret: String,
        appId: String = "ZEEKRCNCH001M0001",
        bearerToken: String? = nil,
        encryptedVIN: String? = nil,
        deviceId: String,
        timestampMs: Int64,
        nonce: String
    ) {
        let trimmedAppId = appId.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedAppId = trimmedAppId.isEmpty ? "ZEEKRCNCH001M0001" : trimmedAppId
        let baseHeaders: [(String, String)] = [
            ("Accept-Encoding", "gzip"),
            ("ACCEPT-LANGUAGE", "en-AU"),
            ("AppId", "ONEX97FB91F061405"),
            ("Content-Type", "application/json; charset=UTF-8"),
            ("user-agent", "okhttp/4.12.0"),
            ("X-API-SIGNATURE-VERSION", "2.0"),
            ("X-APP-ID", resolvedAppId),
            ("x-app-os-version", ""),
            ("x-device-id", deviceId),
            ("x-p", "Android"),
            ("X-PLATFORM", "APP"),
            ("X-PROJECT-ID", "ZEEKR_EU"),
            ("X-API-SIGNATURE-NONCE", nonce),
            ("X-TIMESTAMP", String(timestampMs))
        ]
        for (field, value) in baseHeaders {
            request.setValue(value, forHTTPHeaderField: field)
        }
        if let bearerToken, !bearerToken.isEmpty {
            request.setValue(bearerToken, forHTTPHeaderField: "authorization")
        }
        if let encryptedVIN, !encryptedVIN.isEmpty {
            request.setValue(encryptedVIN, forHTTPHeaderField: "X-VIN")
        }

        let allowedHeaders: Set<String> = [
            "x-app-id",
            "content-type",
            "x-api-signature-nonce",
            "x-timestamp",
            "x-api-signature-version",
            "x-project-id",
            "authorization",
            "accept-language",
            "x-vin",
            "x-device-id",
            "x-platform"
        ]

        var lowerHeaders: [String: String] = [:]
        for (key, value) in request.allHTTPHeaderFields ?? [:] {
            let lower = key.lowercased()
            guard allowedHeaders.contains(lower) else { continue }
            if (lower == "x-vin" || lower == "authorization"), value.isEmpty {
                continue
            }
            lowerHeaders[lower] = value
        }

        var sigBaseString = ""
        for key in lowerHeaders.keys.sorted() {
            if let value = lowerHeaders[key] {
                sigBaseString += "\(key):\(value)\n"
            }
        }

        let components = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        if let queryItems = components?.queryItems, !queryItems.isEmpty {
            let sortedItems = queryItems.sorted { lhs, rhs in
                if lhs.name != rhs.name {
                    return lhs.name < rhs.name
                }
                return (lhs.value ?? "") < (rhs.value ?? "")
            }
            let canonicalQuery = sortedItems.map { item in
                let encodedKey = encodeAppSigQueryComponent(item.name)
                let encodedValue = encodeAppSigQueryComponent(item.value ?? "")
                return "\(encodedKey)=\(encodedValue)"
            }.joined(separator: "&")
            if !canonicalQuery.isEmpty {
                sigBaseString += canonicalQuery + "\n"
            }
        }

        let contentType = lowerHeaders["content-type"]?.lowercased() ?? ""
        if contentType.contains("application/json"),
           let body = request.httpBody,
           !body.isEmpty
        {
            let canonicalBodyData: Data
            if let jsonObject = try? JSONSerialization.jsonObject(with: body, options: [.fragmentsAllowed]),
               JSONSerialization.isValidJSONObject(jsonObject),
               let canonical = try? JSONSerialization.data(
                   withJSONObject: jsonObject,
                   options: [.sortedKeys, .withoutEscapingSlashes]
               )
            {
                canonicalBodyData = canonical
                request.httpBody = canonical
            } else {
                canonicalBodyData = body
            }
            let md5Digest = Insecure.MD5.hash(data: canonicalBodyData)
            let bodyHashBase64 = Data(md5Digest).base64EncodedString()
            sigBaseString += bodyHashBase64 + "\n"
        }

        let method = (request.httpMethod ?? "GET").uppercased()
        let path = components?.percentEncodedPath ?? request.url?.path ?? ""
        sigBaseString += "\(method)\n\(path)"

        let key = SymmetricKey(data: Data(prodSecret.utf8))
        let authenticationCode = HMAC<SHA256>.authenticationCode(
            for: Data(sigBaseString.utf8),
            using: key
        )
        let signatureBase64 = Data(authenticationCode).base64EncodedString()
        request.setValue(signatureBase64, forHTTPHeaderField: "X-SIGNATURE")
    }

    private static func encodeAppSigQueryComponent(_ string: String) -> String {
        let unreserved = CharacterSet(
            charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
        )
        let encoded = string.addingPercentEncoding(withAllowedCharacters: unreserved) ?? string
        return encoded
            .replacingOccurrences(of: "%2F", with: "/")
            .replacingOccurrences(of: "%3F", with: "?")
    }
}

// MARK: - Telematics Command Payload

/// Single `{ "key": "...", "value": "..." }` entry inside Zeekr EU TSP's
/// `setting.serviceParameters` array.
public struct ZeekrServiceParameter: Codable, Equatable, Sendable {
    public let key: String
    public let value: String

    public init(key: String, value: String) {
        self.key = key
        self.value = value
    }
}

/// Wire `setting` container required by Zeekr EU TSP remote control and charging endpoints:
/// `{"serviceParameters":[{"key":"...","value":"..."}]}`.
public struct ZeekrCommandSetting: Codable, Equatable, Sendable {
    public let serviceParameters: [ZeekrServiceParameter]

    public init(serviceParameters: [ZeekrServiceParameter]) {
        self.serviceParameters = serviceParameters
    }
}

/// Wire payload sent to Zeekr EU TSP telematics and charging control endpoints.
public struct ZeekrCommandPayload: Codable, Equatable, Sendable {
    public let serviceId: String
    public let command: String
    public let serviceParameters: [ZeekrServiceParameter]

    public init(
        serviceId: String,
        command: String,
        serviceParameters: [ZeekrServiceParameter] = []
    ) {
        self.serviceId = serviceId
        self.command = command
        self.serviceParameters = serviceParameters
    }

    /// Convenience initializer accepting a dictionary of parameters, deterministically sorted by key.
    public init(
        serviceId: String,
        command: String,
        parameters: [String: String]
    ) {
        self.serviceId = serviceId
        self.command = command
        self.serviceParameters = parameters
            .sorted { $0.key < $1.key }
            .map { ZeekrServiceParameter(key: $0.key, value: $0.value) }
    }

    /// Wire `setting` payload structure matching `zeekr_ev_api` (`client.py`) and EU TSP validation.
    public var setting: ZeekrCommandSetting {
        ZeekrCommandSetting(serviceParameters: serviceParameters)
    }

    /// Maps a strongly typed `VehicleCommand` to its Zeekr EU TSP `serviceId`, `"start"`/`"stop"`
    /// `command`, and `[{"key": ..., "value": ...}]` `serviceParameters` array.
    public static func from(_ command: VehicleCommand) -> ZeekrCommandPayload {
        switch command {
        case .setLocked(let locked):
            return ZeekrCommandPayload(
                serviceId: locked ? "RDL" : "RDU",
                command: "start",
                serviceParameters: [
                    ZeekrServiceParameter(key: "door", value: "all")
                ]
            )

        case .setClimate(let active):
            let params: [ZeekrServiceParameter] = active
                ? [
                    ZeekrServiceParameter(key: "AC", value: "true"),
                    ZeekrServiceParameter(key: "AC.temp", value: "21.5"),
                    ZeekrServiceParameter(key: "AC.duration", value: "15")
                ]
                : [
                    ZeekrServiceParameter(key: "AC", value: "false")
                ]
            return ZeekrCommandPayload(
                serviceId: "ZAF",
                command: active ? "start" : "stop",
                serviceParameters: params
            )

        case .setTargetTemperature(let celsius):
            let clamped = min(28.0, max(16.0, (celsius * 10).rounded() / 10))
            return ZeekrCommandPayload(
                serviceId: "ZAF",
                command: "start",
                serviceParameters: [
                    ZeekrServiceParameter(key: "AC", value: "true"),
                    ZeekrServiceParameter(key: "AC.temp", value: String(format: "%.1f", clamped)),
                    ZeekrServiceParameter(key: "AC.duration", value: "15")
                ]
            )

        case .setSeatComfort(let zone, let state):
            let seatCode: String
            switch zone {
            case .driver: seatCode = "11"
            case .passenger: seatCode = "19"
            case .rearLeft: seatCode = "21"
            case .rearRight: seatCode = "29"
            }

            let params: [ZeekrServiceParameter]
            if state.isHeating {
                params = [
                    ZeekrServiceParameter(key: "SH.\(seatCode)", value: "true"),
                    ZeekrServiceParameter(key: "SH.\(seatCode).level", value: String(state.level))
                ]
            } else if state.isVentilating && zone.supportsVentilation {
                params = [
                    ZeekrServiceParameter(key: "SV.\(seatCode)", value: "true"),
                    ZeekrServiceParameter(key: "SV.\(seatCode).level", value: String(state.level))
                ]
            } else {
                var offParams = [ZeekrServiceParameter(key: "SH.\(seatCode)", value: "false")]
                if zone.supportsVentilation {
                    offParams.append(ZeekrServiceParameter(key: "SV.\(seatCode)", value: "false"))
                }
                params = offParams
            }

            return ZeekrCommandPayload(
                serviceId: "ZAF",
                command: state == .off ? "stop" : "start",
                serviceParameters: params
            )

        case .setSteeringWheelHeat(let level):
            let clamped = min(3, max(0, level))
            let params: [ZeekrServiceParameter] = clamped > 0
                ? [
                    ZeekrServiceParameter(key: "SW", value: "true"),
                    ZeekrServiceParameter(key: "SW.level", value: String(clamped))
                ]
                : [
                    ZeekrServiceParameter(key: "SW", value: "false")
                ]
            return ZeekrCommandPayload(
                serviceId: "ZAF",
                command: clamped > 0 ? "start" : "stop",
                serviceParameters: params
            )

        case .setDefrost(let active):
            return ZeekrCommandPayload(
                serviceId: "ZAF",
                command: active ? "start" : "stop",
                serviceParameters: [
                    ZeekrServiceParameter(key: "DF", value: active ? "true" : "false")
                ]
            )

        case .setPanoramicSunshade(let closed):
            return ZeekrCommandPayload(
                serviceId: "RWS",
                command: closed ? "stop" : "start",
                serviceParameters: [
                    ZeekrServiceParameter(key: "target", value: "sunshade")
                ]
            )

        case .setFrunk(let open):
            return ZeekrCommandPayload(
                serviceId: open ? "RDU" : "RDL",
                command: "start",
                serviceParameters: [
                    ZeekrServiceParameter(key: "target", value: "hood")
                ]
            )

        case .setTailgate(let open):
            return ZeekrCommandPayload(
                serviceId: open ? "RDU" : "RDL",
                command: open ? "stop" : "start",
                serviceParameters: [
                    ZeekrServiceParameter(key: "target", value: "trunk")
                ]
            )

        case .setChargePort(let open):
            return ZeekrCommandPayload(
                serviceId: open ? "RDO" : "RDC",
                command: open ? "start" : "stop",
                serviceParameters: [
                    ZeekrServiceParameter(key: "target", value: "front-charge-lid")
                ]
            )

        case .setCharging(let active):
            return ZeekrCommandPayload(
                serviceId: "RCS",
                command: active ? "start" : "stop",
                serviceParameters: [
                    ZeekrServiceParameter(key: active ? "rcs.restart" : "rcs.terminate", value: "1")
                ]
            )

        case .setChargeLimit(let percent):
            let clamped = min(100, max(50, percent))
            return ZeekrCommandPayload(
                serviceId: "RCS",
                command: "start",
                serviceParameters: [
                    ZeekrServiceParameter(key: "soc", value: String(clamped * 10)),
                    ZeekrServiceParameter(key: "rcs.setting", value: "1"),
                    ZeekrServiceParameter(key: "altCurrent", value: "1")
                ]
            )

        case .setChargingPlan(let plan):
            return ZeekrCommandPayload(
                serviceId: "CHARGE_PLAN",
                command: plan.isEnabled ? "start" : "stop",
                serviceParameters: [
                    ZeekrServiceParameter(key: "startTime", value: plan.startTime),
                    ZeekrServiceParameter(key: "endTime", value: plan.endTime)
                ]
            )

        case .setTravelPlan(let plan):
            return ZeekrCommandPayload(
                serviceId: "TRAVEL_PLAN",
                command: plan.isEnabled ? "start" : "stop",
                serviceParameters: [
                    ZeekrServiceParameter(key: "departureTime", value: plan.departureTime)
                ]
            )

        case .setWindowsVented(let vented):
            return ZeekrCommandPayload(
                serviceId: "RWS",
                command: vented ? "start" : "stop",
                serviceParameters: [
                    ZeekrServiceParameter(key: "target", value: vented ? "ventilate" : "window")
                ]
            )

        case .flashMatrixLEDs:
            return ZeekrCommandPayload(
                serviceId: "RHL",
                command: "start",
                serviceParameters: [
                    ZeekrServiceParameter(key: "rhl", value: "light-flash")
                ]
            )

        case .setSentry(let armed):
            return ZeekrCommandPayload(
                serviceId: "RSM",
                command: armed ? "start" : "stop",
                serviceParameters: [
                    ZeekrServiceParameter(key: "rsm", value: "6")
                ]
            )

        case .setBatteryPreconditioning(let active):
            // HV battery preheat (OpenZeekr BATTERY_PREHEAT_ON/OFF): routed via System A ms-remote-control/v1.0/remoteControl/control with empty serviceParameters.
            return ZeekrCommandPayload(
                serviceId: "ZAN",
                command: active ? "start" : "stop",
                serviceParameters: []
            )
        }
    }
}

// MARK: - API Client Protocol

/// Abstraction over live Zeekr EU TSP cloud transport and the local stateful simulator.
public protocol ZeekrAPIClientProtocol: Sendable {
    func authenticate(credentials: ZeekrCredentials) async throws -> ZeekrSession
    func refreshSession(_ session: ZeekrSession) async throws -> ZeekrSession
    func fetchVehicleList() async throws -> [DiscoveredVehicle]
    func fetchVehicleStatus(vin: String) async throws -> VehicleState
    func sendCommand(_ command: VehicleCommand, vin: String) async throws -> (state: VehicleState, receipt: CommandReceipt)
}

// MARK: - Live EU TSP API Client

/// Live Zeekr Europe TSP cloud API client targeting `eu-snc-tsp-api-gw.zeekrlife.com`.
///
/// Designed for remote telemetry, telematics commands, widgets, and Live Activities using a
/// secondary shared Zeekr account. Offline digital key remains managed natively by Apple Wallet
/// (Zeekr OS 2.1+).
///
/// By default, `isLiveNetworkEnabled` is `false` so unit tests and simulator builds never send
/// live traffic without explicit opt-in and locally extracted HMAC signing secrets.
public actor ZeekrEUTSPClient: ZeekrAPIClientProtocol {
    public let configuration: ZeekrEUConfiguration
    public let secrets: ZeekrSigningSecrets?
    public let isLiveNetworkEnabled: Bool

    private let urlSession: URLSession
    private let deviceId: String
    private var appAuthToken: String?
    private var countryCode: String = "SE"
    private var currentSession: ZeekrSession?
    private var isOnlineHeartbeatUnsupported: Bool = false
    private var lastKnownState: VehicleState?
    private var statusFetchSequence: UInt64 = 0
    private var inFlightAuthID: UUID?
    private var inFlightAuthTask: Task<Void, Never>?
    private var authWaiters: [UUID: CheckedContinuation<ZeekrSession, Error>] = [:]
    private var cancelledAuthWaiterIDs: Set<UUID> = []
    private let jsonEncoder: JSONEncoder
    private let jsonDecoder: JSONDecoder
    private let onDiagnostic: (@Sendable (APIDiagnosticEntry) -> Void)?

    private static let signatureFailure079025Guidance =
        "Signature authentication failed (079025) — verify Prod Secret / HMAC keys extracted for your EU Zeekr app version."

    private nonisolated static let posixTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private nonisolated static let posixWeekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE"
        return formatter
    }()

    public static func makeEphemeralURLSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.tlsMinimumSupportedProtocolVersion = .TLSv12
        return URLSession(configuration: config)
    }

    public init(
        configuration: ZeekrEUConfiguration = .productionEU,
        secrets: ZeekrSigningSecrets? = ZeekrSigningSecrets.loadFromEnvironmentOrBundle(),
        session: ZeekrSession? = nil,
        isLiveNetworkEnabled: Bool = false,
        urlSession: URLSession = ZeekrEUTSPClient.makeEphemeralURLSession(),
        deviceId: String? = nil,
        onDiagnostic: (@Sendable (APIDiagnosticEntry) -> Void)? = nil
    ) {
        self.configuration = configuration
        self.secrets = secrets
        self.currentSession = session
        self.isLiveNetworkEnabled = isLiveNetworkEnabled
        self.urlSession = urlSession
        self.deviceId = deviceId ?? ZeekrKeychainStore.shared.loadOrCreateDeviceId()
        self.onDiagnostic = onDiagnostic

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        self.jsonEncoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.jsonDecoder = decoder
    }

    public func activeSession() -> ZeekrSession? {
        currentSession
    }

    public func updateSession(_ session: ZeekrSession?) {
        currentSession = session
        isOnlineHeartbeatUnsupported = false
    }

    /// Constructs a fully signed `URLRequest` for any EU TSP endpoint across both
    /// Host 1 (`gateway-pub-azure.zeekr.eu` using `applyHost1HMACHeaders`) and
    /// Host 2 (`eu-snc-tsp-api-gw.zeekrlife.com` using `applyHost2AppSigHeaders`).
    ///
    /// Useful for both live transport and deterministic unit-test inspection of headers and
    /// canonical signatures.
    public func buildSignedRequest(
        endpoint: ZeekrEUTSPEndpoint,
        bodyData: Data? = nil,
        timestampMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        nonce: String = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(),
        overrideAccessToken: String? = nil,
        countryCode: String? = nil,
        gmtDate: String? = nil
    ) throws -> URLRequest {
        guard let secrets else {
            throw ZeekrAPIError.missingSigningSecrets
        }

        let accessToken: String?
        if let overrideAccessToken, !overrideAccessToken.isEmpty {
            accessToken = overrideAccessToken
        } else if endpoint.requiresAuthentication {
            if endpoint.hostTarget == .auth, let appAuthToken, !appAuthToken.isEmpty {
                accessToken = appAuthToken
            } else {
                guard let session = currentSession else {
                    throw ZeekrAPIError.unauthenticated
                }
                guard !session.isExpired else {
                    throw ZeekrAPIError.sessionExpired
                }
                accessToken = session.accessToken
            }
        } else {
            accessToken = nil
        }

        let targetBaseURL: URL = switch endpoint.hostTarget {
        case .auth:
            configuration.authBaseURL
        case .vehicleGateway:
            configuration.baseURL
        }

        guard var components = URLComponents(url: targetBaseURL, resolvingAgainstBaseURL: false) else {
            throw ZeekrAPIError.invalidURL
        }
        components.path = endpoint.path

        if !endpoint.queryItems.isEmpty {
            components.queryItems = endpoint.queryItems.sorted { lhs, rhs in
                if lhs.name != rhs.name {
                    return lhs.name < rhs.name
                }
                return (lhs.value ?? "") < (rhs.value ?? "")
            }
        }

        guard let url = components.url else {
            throw ZeekrAPIError.invalidURL
        }

        if case .ecarxControl(let vin) = endpoint, !Self.isValidVINFormat(vin) {
            throw ZeekrAPIError.invalidVIN
        }

        var request = URLRequest(url: url, timeoutInterval: configuration.requestTimeout)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpMethod = endpoint.httpMethod
        request.httpBody = bodyData

        switch endpoint.hostTarget {
        case .auth:
            let resolvedCountry = (countryCode?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? countryCode!.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                : self.countryCode
            ZeekrRequestSigner.applyHost1HMACHeaders(
                to: &request,
                accessKey: secrets.hmacAccessKey,
                secretKey: secrets.hmacSecretKey,
                countryCode: resolvedCountry,
                authToken: accessToken,
                gmtDate: gmtDate
            )
        case .vehicleGateway:
            let signingSecret = secrets.prodSecret.isEmpty ? secrets.hmacSecretKey : secrets.prodSecret
            let encryptedVIN: String?
            if let vin = endpoint.vinForHeader, !vin.isEmpty {
                if !secrets.vinKey.isEmpty || !secrets.vinIV.isEmpty {
                    guard let encrypted = ZeekrCrypto.encryptVINAES128CBC(
                        vin,
                        key: secrets.vinKey,
                        iv: secrets.vinIV
                    ) else {
                        throw ZeekrAPIError.vinEncryptionFailed
                    }
                    encryptedVIN = encrypted
                } else {
                    encryptedVIN = vin
                }
            } else {
                encryptedVIN = nil
            }
            let explicitHost2AppId = (secrets.appId != secrets.hmacAccessKey && !secrets.appId.isEmpty)
                ? secrets.appId
                : "ZEEKRCNCH001M0001"
            ZeekrRequestSigner.applyHost2AppSigHeaders(
                to: &request,
                prodSecret: signingSecret,
                appId: explicitHost2AppId,
                bearerToken: accessToken,
                encryptedVIN: encryptedVIN,
                deviceId: deviceId,
                timestampMs: timestampMs,
                nonce: nonce
            )
        }

        return request
    }

    public func authenticate(credentials: ZeekrCredentials) async throws -> ZeekrSession {
        try Task.checkCancellation()

        let authID: UUID
        if let existingID = inFlightAuthID, inFlightAuthTask != nil {
            authID = existingID
        } else {
            let newID = UUID()
            authID = newID
            inFlightAuthID = newID
            inFlightAuthTask = Task { [weak self] in
                guard let self else { return }
                do {
                    let session = try await self.performAuthenticate(credentials: credentials)
                    await self.finishInFlightAuth(id: newID, result: .success(session))
                } catch {
                    await self.finishInFlightAuth(id: newID, result: .failure(error))
                }
            }
        }

        let waiterID = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.registerAuthWaiter(waiterID: waiterID, authID: authID, continuation: continuation)
            }
        } onCancel: {
            Task { [weak self] in
                await self?.cancelAuthWaiter(waiterID: waiterID, authID: authID)
            }
        }
    }

    private func registerAuthWaiter(
        waiterID: UUID,
        authID: UUID,
        continuation: CheckedContinuation<ZeekrSession, Error>
    ) {
        if Task.isCancelled || cancelledAuthWaiterIDs.remove(waiterID) != nil {
            continuation.resume(throwing: CancellationError())
            if inFlightAuthID == authID && authWaiters.isEmpty {
                inFlightAuthTask?.cancel()
                inFlightAuthTask = nil
                inFlightAuthID = nil
                cancelledAuthWaiterIDs.removeAll()
            }
            return
        }
        guard inFlightAuthID == authID else {
            continuation.resume(throwing: CancellationError())
            return
        }
        authWaiters[waiterID] = continuation
    }

    private func cancelAuthWaiter(waiterID: UUID, authID: UUID) {
        if let continuation = authWaiters.removeValue(forKey: waiterID) {
            continuation.resume(throwing: CancellationError())
            if inFlightAuthID == authID && authWaiters.isEmpty {
                inFlightAuthTask?.cancel()
                inFlightAuthTask = nil
                inFlightAuthID = nil
                cancelledAuthWaiterIDs.removeAll()
            }
        } else if inFlightAuthID == authID {
            cancelledAuthWaiterIDs.insert(waiterID)
        }
    }

    private func finishInFlightAuth(id: UUID, result: Result<ZeekrSession, Error>) {
        guard inFlightAuthID == id else { return }
        let waiters = authWaiters
        authWaiters.removeAll()
        cancelledAuthWaiterIDs.removeAll()
        inFlightAuthTask = nil
        inFlightAuthID = nil

        if !waiters.isEmpty, case .success(let session) = result {
            currentSession = session
            isOnlineHeartbeatUnsupported = false
        }
        for continuation in waiters.values {
            continuation.resume(with: result)
        }
    }

    private func performAuthenticate(credentials: ZeekrCredentials) async throws -> ZeekrSession {
        guard let secrets else {
            throw ZeekrAPIError.missingSigningSecrets
        }

        let resolvedCountry = {
            let trimmed = credentials.countryCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            return trimmed.isEmpty ? "SE" : trimmed
        }()
        self.countryCode = resolvedCountry

        guard !secrets.passwordPublicKey.isEmpty,
              let wirePassword = ZeekrCrypto.encryptPasswordRSA(
                  credentials.password,
                  publicKeyPEMOrBase64: secrets.passwordPublicKey
              ) else {
            throw ZeekrAPIError.passwordEncryptionFailed
        }

        // Step 1: Check user on Host 1 (gateway-pub-azure.zeekr.eu)
        let step1Body = CheckUserV2RequestDTO(
            checkType: "1",
            email: credentials.email
        )
        let step1BodyData = try encodeJSON(step1Body)
        let step1Request = try buildSignedRequest(
            endpoint: .checkUserV2,
            bodyData: step1BodyData,
            countryCode: resolvedCountry
        )

        guard isLiveNetworkEnabled else {
            throw ZeekrAPIError.stubNotConfiguredForLiveNetwork
        }

        let step1Data = try await executeRequest(step1Request, contextLabel: "Auth 1/4 · Check User")
        try validateJSONEnvelope(from: step1Data)

        // Step 2: Login with RSA-encrypted password on Host 1 (gateway-pub-azure.zeekr.eu)
        let step2Body = LoginByEmailEncryptRequestDTO(
            code: "",
            codeId: "",
            email: credentials.email,
            password: wirePassword
        )
        let step2BodyData = try encodeJSON(step2Body)
        let step2Request = try buildSignedRequest(
            endpoint: .loginByEmailEncrypt,
            bodyData: step2BodyData,
            countryCode: resolvedCountry
        )
        let step2Data = try await executeRequest(step2Request, contextLabel: "Auth 2/4 · Login")
        try validateJSONEnvelope(from: step2Data)
        guard let appToken = parseAppAuthToken(from: step2Data) else {
            throw ZeekrAPIError.decodingFailed("Step 2 loginByEmailEncrypt response missing data.tokenValue")
        }
        self.appAuthToken = appToken

        // Step 3: Fetch one-time TSP exchange code from Host 1 using appAuthToken
        let step3Request = try buildSignedRequest(
            endpoint: .tspCode,
            overrideAccessToken: appToken,
            countryCode: resolvedCountry
        )
        let step3Data = try await executeRequest(step3Request, contextLabel: "Auth 3/4 · TSP Code")
        try validateJSONEnvelope(from: step3Data)
        guard let tspResult = parseTSPCodeResult(from: step3Data) else {
            throw ZeekrAPIError.decodingFailed("Step 3 user/tspCode response missing data.code")
        }

        // Step 4: Exchange tspCode on Host 2 (eu-snc-tsp-api-gw.zeekrlife.com) for live TSP bearer token
        let step4Body = TSPCodeLoginRequestDTO(
            identifier: tspResult.tspCode,
            identityType: 10,
            loginDeviceId: "google-sdk_gphone64_x86_64-36-16",
            loginDeviceJgId: "",
            loginDeviceType: 1,
            loginPhoneBrand: "google",
            loginPhoneModel: "sdk_gphone64_x86_64",
            loginSystem: "Android"
        )
        let step4BodyData = try encodeJSON(step4Body)
        let step4Request = try buildSignedRequest(
            endpoint: .login,
            bodyData: step4BodyData
        )
        let step4Data = try await executeRequest(step4Request, contextLabel: "Auth 4/4 · TSP Bearer")
        try validateJSONEnvelope(from: step4Data)

        let session = try parseBearerSession(
            from: step4Data,
            fallbackUserId: tspResult.loginId ?? credentials.email,
            fallbackRefreshToken: ""
        )
        try Task.checkCancellation()
        return session
    }

    public func refreshSession(_ session: ZeekrSession) async throws -> ZeekrSession {
        guard secrets != nil else {
            throw ZeekrAPIError.missingSigningSecrets
        }
        guard !session.refreshToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ZeekrAPIError.sessionExpired
        }

        let body = RefreshTokenRequestDTO(refreshToken: session.refreshToken)
        let bodyData = try encodeJSON(body)
        let request = try buildSignedRequest(endpoint: .refreshToken, bodyData: bodyData)

        guard isLiveNetworkEnabled else {
            throw ZeekrAPIError.stubNotConfiguredForLiveNetwork
        }

        let data = try await executeRequest(request, contextLabel: "Session Refresh")
        try validateJSONEnvelope(from: data)

        let refreshed = try parseBearerSession(
            from: data,
            fallbackUserId: session.userId,
            fallbackRefreshToken: session.refreshToken
        )
        currentSession = refreshed
        isOnlineHeartbeatUnsupported = false
        return refreshed
    }

    public func fetchVehicleList() async throws -> [DiscoveredVehicle] {
        guard secrets != nil else {
            throw ZeekrAPIError.missingSigningSecrets
        }

        let request = try buildSignedRequest(endpoint: .vehicleList)

        guard isLiveNetworkEnabled else {
            throw ZeekrAPIError.stubNotConfiguredForLiveNetwork
        }

        let data = try await executeRequest(request, contextLabel: "Vehicle List")
        return try Self.parseVehicleList(from: data)
    }

    public func fetchVehicleStatus(vin: String) async throws -> VehicleState {
        try await fetchVehicleStatus(vin: vin, forceFresh: false)
    }

    /// Fetches vehicle status from Zeekr EU TSP. When `forceFresh` is `true`, requests
    /// `latest=true` so the cloud pings the vehicle TCU for live telemetry, automatically
    /// falling back to `latest=false` if the vehicle does not respond in time.
    public func fetchVehicleStatus(vin: String, forceFresh: Bool) async throws -> VehicleState {
        guard secrets != nil else {
            throw ZeekrAPIError.missingSigningSecrets
        }

        statusFetchSequence &+= 1
        let fetchToken = statusFetchSequence

        let primaryRequest = try buildSignedRequest(
            endpoint: .vehicleStatus(vin: vin, latest: forceFresh)
        )

        guard isLiveNetworkEnabled else {
            throw ZeekrAPIError.stubNotConfiguredForLiveNetwork
        }

        let statusData: Data
        let didFetchFreshTelemetry: Bool
        if forceFresh {
            do {
                let freshData = try await executeRequest(primaryRequest, contextLabel: "Vehicle Status (Live)")
                try validateJSONEnvelope(from: freshData)
                statusData = freshData
                didFetchFreshTelemetry = true
            } catch is CancellationError {
                throw CancellationError()
            } catch let urlError as URLError where urlError.code == .cancelled {
                throw CancellationError()
            } catch ZeekrAPIError.sessionExpired {
                throw ZeekrAPIError.sessionExpired
            } catch ZeekrAPIError.unauthenticated {
                throw ZeekrAPIError.unauthenticated
            } catch ZeekrAPIError.commandRejected(let code, let reason) where code == "079025" {
                throw ZeekrAPIError.commandRejected(code: code, reason: reason)
            } catch {
                let fallbackRequest = try buildSignedRequest(
                    endpoint: .vehicleStatus(vin: vin, latest: false)
                )
                let cachedData = try await executeRequest(fallbackRequest, contextLabel: "Vehicle Status (Cached)")
                try validateJSONEnvelope(from: cachedData)
                statusData = cachedData
                didFetchFreshTelemetry = false
            }
        } else {
            statusData = try await executeRequest(primaryRequest, contextLabel: "Vehicle Status")
            try validateJSONEnvelope(from: statusData)
            didFetchFreshTelemetry = false
        }
        guard (try? JSONSerialization.jsonObject(with: statusData)) is [String: Any] else {
            throw ZeekrAPIError.decodingFailed("Expected JSON object for vehicle status")
        }

        async let latestSocTask = fetchBestEffortTelemetryData(endpoint: .latestSoc(vin: vin), contextLabel: "Latest SOC")
        async let rcTask = fetchBestEffortTelemetryData(endpoint: .remoteControlState(vin: vin), contextLabel: "Remote Control State")
        async let qrvsTask = fetchBestEffortTelemetryData(endpoint: .chargingStatusQRVS(vin: vin), contextLabel: "Charging Status (QRVS)")
        async let chargingPlanTask = fetchBestEffortTelemetryData(endpoint: .getChargingPlan(vin: vin), contextLabel: "Charging Plan")
        async let travelPlanTask = fetchBestEffortTelemetryData(endpoint: .getLatestTravelPlan(vin: vin), contextLabel: "Travel Plan")

        let (
            latestSocData,
            remoteControlStateData,
            chargingStatusData,
            chargingPlanData,
            travelPlanData
        ) = try await (
            latestSocTask,
            rcTask,
            qrvsTask,
            chargingPlanTask,
            travelPlanTask
        )

        let parsed = Self.parseEUTSPPayloads(
            statusData: statusData,
            latestSocData: latestSocData,
            remoteControlStateData: remoteControlStateData,
            chargingStatusData: chargingStatusData,
            chargingPlanData: chargingPlanData,
            travelPlanData: travelPlanData,
            baseState: lastKnownState ?? .emptyLiveBaseline,
            isFreshTelemetry: didFetchFreshTelemetry
        )
        if fetchToken == statusFetchSequence {
            lastKnownState = parsed
        }
        return parsed
    }

    private func fetchBestEffortTelemetryData(
        endpoint: ZeekrEUTSPEndpoint,
        contextLabel: String
    ) async throws -> Data? {
        do {
            let request = try buildSignedRequest(endpoint: endpoint)
            let data = try await executeRequest(request, contextLabel: contextLabel)
            return isJSONEnvelopeSuccessful(from: data) ? data : nil
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw CancellationError()
        } catch {
            // Best-effort secondary telemetry call; diagnostics already recorded by executeRequest.
            return nil
        }
    }

    public func sendCommand(
        _ command: VehicleCommand,
        vin: String
    ) async throws -> (state: VehicleState, receipt: CommandReceipt) {
        guard secrets != nil else {
            throw ZeekrAPIError.missingSigningSecrets
        }

        let endpoint: ZeekrEUTSPEndpoint
        let bodyData: Data
        let contextLabel: String

        switch command {
        case .setChargingPlan(let plan):
            endpoint = .setChargingPlan(vin: vin)
            bodyData = try Self.buildChargingPlanRequestBody(for: plan)
            contextLabel = "Command · Charging Plan"

        case .setTravelPlan(let plan):
            endpoint = .setTravelPlan(vin: vin)
            let wireScheduleList: [[String: String]] = plan.scheduleList.map { slot in
                [
                    "day": slot.day,
                    "startTime": slot.startTime,
                    "timerActivation": slot.timerActivation
                ]
            }
            let scheduledMs: String
            if !plan.scheduledTimeMs.isEmpty {
                scheduledMs = plan.scheduledTimeMs
            } else if plan.isEnabled {
                scheduledMs = Self.nextScheduledTimestampMs(forHHMM: plan.departureTime)
            } else {
                scheduledMs = ""
            }
            let dto = SetTravelPlanRequestDTO(
                ac: plan.acPreconditioning ? "true" : "false",
                btActive: plan.batteryPreconditioning,
                btTempActive: plan.batteryPreconditioning,
                bw: plan.steeringWheelHeating ? "1" : "0",
                bwl: "1",
                command: plan.isEnabled ? "start" : "stop",
                scheduleList: wireScheduleList,
                scheduledTime: scheduledMs,
                timerId: plan.timerId
            )
            bodyData = try encodeJSON(dto)
            contextLabel = "Command · Travel Plan"

        default:
            let payload = ZeekrCommandPayload.from(command)
            if Self.usesEcarxSystemB(serviceId: payload.serviceId) {
                endpoint = .ecarxControl(vin: vin)
                let wireBody = EcarxControlRequestDTO(
                    command: payload.command,
                    creator: "tc",
                    operationScheduling: [:],
                    serviceId: payload.serviceId,
                    serviceParameters: payload.serviceParameters,
                    timestamp: String(Int64(Date().timeIntervalSince1970 * 1000)),
                    userId: resolvedUserId()
                )
                bodyData = try encodeJSON(wireBody)
                contextLabel = "Command · \(payload.serviceId) (System B)"
            } else {
                endpoint = Self.endpoint(for: payload.serviceId, vin: vin)
                let wireBody = RemoteControlRequestDTO(
                    command: payload.command,
                    serviceId: payload.serviceId,
                    setting: payload.setting
                )
                bodyData = try encodeJSON(wireBody)
                if payload.serviceId == "RCS" {
                    contextLabel = "Command · RCS (\(payload.command))"
                } else {
                    contextLabel = "Command · \(payload.serviceId)"
                }
            }
        }

        if isLiveNetworkEnabled {
            try await self.sendOnlineHeartbeatBestEffort(vin: vin)
        }

        let request = try buildSignedRequest(endpoint: endpoint, bodyData: bodyData)

        guard isLiveNetworkEnabled else {
            throw ZeekrAPIError.stubNotConfiguredForLiveNetwork
        }

        let requestBodyPreview = String(data: bodyData, encoding: .utf8)
        let data = try await executeRequest(
            request,
            contextLabel: contextLabel,
            requestBodyPreview: requestBodyPreview
        )
        try validateJSONEnvelope(from: data)
        let ack = parseCommandAck(from: data)

        // Note: Zeekr EU TSP acknowledges queuing the command immediately (~50-200 ms),
        // while the vehicle's cellular TCU takes 3-15 seconds to wake, actuate, and push
        // updated telemetry back to the cloud. Fetching status at t=0ms returns stale data,
        // so we return the ack here and let VehicleStore run delayed backoff reconciliation.
        let receipt = CommandReceipt(
            commandId: ack.commandId ?? UUID().uuidString,
            acceptedAt: Date(),
            message: ack.message ?? "Command Accepted (\(contextLabel))"
        )
        return (state: lastKnownState ?? .emptyLiveBaseline, receipt: receipt)
    }

    // MARK: Private Transport & DTO Helpers

    public static func usesEcarxSystemB(serviceId: String) -> Bool {
        // `eu-snc-tsp-api-gw.zeekrlife.com` returns 00A01 404 Not Found from API Gateway on
        // `PUT /remote-control/vehicle/telematics/{vin}` (System B), so all EU remote commands
        // (`RDU_2`/`RDL_2`, `RDO`/`RDC`, `RSM`, `RDU`/`RDL`, etc.) route via System A
        // `POST /ms-remote-control/v1.0/remoteControl/control`.
        let _ = serviceId
        return false
    }

    private func resolvedUserId() -> String {
        if let uid = currentSession?.userId.trimmingCharacters(in: .whitespacesAndNewlines),
           !uid.isEmpty,
           !uid.contains("@") {
            return uid
        }
        if let token = currentSession?.accessToken,
           let jwtUid = Self.extractJWTUserId(from: token),
           !jwtUid.isEmpty {
            return jwtUid
        }
        return currentSession?.userId ?? ""
    }

    private func sendOnlineHeartbeatBestEffort(vin: String) async throws {
        guard !isOnlineHeartbeatUnsupported else { return }
        do {
            let dto = AppHeartbeatRequestDTO(
                deviceId: deviceId,
                deviceType: 1,
                hbType: 3,
                ts: Int64(Date().timeIntervalSince1970 * 1000)
            )
            let bodyData = try encodeJSON(dto)
            var request = try buildSignedRequest(endpoint: .appHeartbeat(vin: vin), bodyData: bodyData)
            request.timeoutInterval = min(configuration.requestTimeout, 3.0)
            let data = try await executeRequest(
                request,
                contextLabel: "Online Heartbeat",
                requestBodyPreview: String(data: bodyData, encoding: .utf8)
            )
            try validateJSONEnvelope(from: data)
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw CancellationError()
        } catch ZeekrAPIError.commandRejected(let code, _) where code == "079001" {
            isOnlineHeartbeatUnsupported = true
        } catch ZeekrAPIError.sessionExpired {
            // Preserve unsupported or expired session semantics cleanly.
        } catch ZeekrAPIError.httpStatus(let status, _) where status == 403 || status == 404 {
            isOnlineHeartbeatUnsupported = true
        } catch {
            // Best-effort online registration; never block remote command dispatch.
        }
    }

    internal static func endpoint(
        for serviceId: String,
        vin: String
    ) -> ZeekrEUTSPEndpoint {
        if serviceId == "RCS" {
            return .chargingControl(vin: vin)
        }
        if usesEcarxSystemB(serviceId: serviceId) {
            return .ecarxControl(vin: vin)
        }
        return .remoteCommand(vin: vin, serviceId: serviceId)
    }

    private func executeRequest(
        _ request: URLRequest,
        contextLabel: String? = nil,
        requestBodyPreview: String? = nil
    ) async throws -> Data {
        let method = request.httpMethod ?? "GET"
        let diagnosticPath = Self.formattedDiagnosticPath(for: request.url)
        let isAuthEndpoint = Self.isAuthDiagnosticContext(contextLabel: contextLabel, url: request.url)
        let sanitizedReqPreview = requestBodyPreview.flatMap { raw -> String? in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return Self.sanitizeJSONText(trimmed, isAuthEndpoint: isAuthEndpoint)
        }
        let labelPrefix = contextLabel.map { "\($0) · " } ?? ""
        let start = ContinuousClock.now

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: request)
        } catch {
            let durationMs = elapsedMilliseconds(since: start)
            let errorPreview = sanitizedReqPreview.map { "Request: \($0)" } ?? ""
            emitDiagnostic(
                APIDiagnosticEntry(
                    method: method,
                    path: diagnosticPath,
                    statusCode: nil,
                    durationMs: durationMs,
                    isSuccess: false,
                    summary: "\(labelPrefix)Transport error: \(error.localizedDescription)",
                    responsePreview: errorPreview
                )
            )
            throw error
        }

        let durationMs = elapsedMilliseconds(since: start)
        let rawResponsePreview = Self.sanitizedResponsePreview(from: data, isAuthEndpoint: isAuthEndpoint)
        let preview: String
        if let sanitizedReqPreview, !sanitizedReqPreview.isEmpty {
            preview = "Request: \(sanitizedReqPreview)\nResponse: \(rawResponsePreview)"
        } else {
            preview = rawResponsePreview
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            emitDiagnostic(
                APIDiagnosticEntry(
                    method: method,
                    path: diagnosticPath,
                    statusCode: nil,
                    durationMs: durationMs,
                    isSuccess: false,
                    summary: "\(labelPrefix)Non-HTTP response received from gateway",
                    responsePreview: preview
                )
            )
            throw ZeekrAPIError.httpStatus(-1, "Non-HTTP response")
        }

        let statusCode = httpResponse.statusCode
        let envelopeHeader = Self.inspectEnvelopeStatus(from: data)

        guard (200..<300).contains(statusCode) else {
            let rawBodyText = String(data: data, encoding: .utf8) ?? "<binary>"
            let is079025 = envelopeHeader?.code == "079025" || rawBodyText.contains("079025")
            let is079001 = statusCode == 401 && (envelopeHeader?.code == "079001" || rawBodyText.contains("079001"))
            let sanitizedErrorBody = String(
                Self.sanitizeJSONText(rawBodyText, isAuthEndpoint: isAuthEndpoint).prefix(400)
            )
            let summary: String
            if is079025 {
                summary = "\(labelPrefix)HTTP \(statusCode) — \(Self.signatureFailure079025Guidance)"
            } else if is079001 {
                summary = "\(labelPrefix)HTTP 401 (079001) — Endpoint not authorized for this account"
            } else if statusCode == 401 {
                summary = "\(labelPrefix)HTTP 401 — Session expired or unauthorized"
            } else {
                summary = "\(labelPrefix)HTTP \(statusCode) error"
            }

            emitDiagnostic(
                APIDiagnosticEntry(
                    method: method,
                    path: diagnosticPath,
                    statusCode: statusCode,
                    durationMs: durationMs,
                    isSuccess: false,
                    summary: summary,
                    responsePreview: preview
                )
            )

            if is079001 {
                throw ZeekrAPIError.commandRejected(
                    code: "079001",
                    reason: envelopeHeader?.message ?? "Endpoint not authorized for this account"
                )
            }
            if statusCode == 401 {
                throw ZeekrAPIError.sessionExpired
            }
            throw ZeekrAPIError.httpStatus(statusCode, sanitizedErrorBody)
        }

        let jsonPayload = try? JSONSerialization.jsonObject(with: data)
        if let envelopeHeader, !Self.isEnvelopeAccepted(envelopeHeader) {
            let code = envelopeHeader.code ?? "ERROR"
            let summary: String
            if code == "079025" {
                summary = "\(labelPrefix)\(Self.signatureFailure079025Guidance)"
            } else if let msg = envelopeHeader.message, !msg.isEmpty {
                summary = "\(labelPrefix)TSP rejected (\(code)): \(msg)"
            } else {
                summary = "\(labelPrefix)TSP rejected (\(code))"
            }

            emitDiagnostic(
                APIDiagnosticEntry(
                    method: method,
                    path: diagnosticPath,
                    statusCode: statusCode,
                    durationMs: durationMs,
                    isSuccess: false,
                    summary: summary,
                    responsePreview: preview
                )
            )
        } else if !data.isEmpty, jsonPayload == nil {
            emitDiagnostic(
                APIDiagnosticEntry(
                    method: method,
                    path: diagnosticPath,
                    statusCode: statusCode,
                    durationMs: durationMs,
                    isSuccess: false,
                    summary: "\(labelPrefix)HTTP \(statusCode) non-JSON response (\(data.count) bytes)",
                    responsePreview: preview
                )
            )
        } else {
            let suffix = diagnosticPath.contains("vehicle/status/latest")
                ? (Self.batteryPreheatDiagnosticSuffix(from: data) ?? "")
                : ""
            emitDiagnostic(
                APIDiagnosticEntry(
                    method: method,
                    path: diagnosticPath,
                    statusCode: statusCode,
                    durationMs: durationMs,
                    isSuccess: true,
                    summary: "\(labelPrefix)HTTP \(statusCode) OK (\(data.count) bytes)\(suffix)",
                    responsePreview: preview
                )
            )
        }

        return data
    }

    private static func batteryPreheatDiagnosticSuffix(from data: Data) -> String? {
        guard
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let payload = root["data"] as? [String: Any]
        else {
            return nil
        }

        let additional =
            ((payload["vehicleStatus"] as? [String: Any])?["additionalVehicleStatus"] as? [String: Any])
            ?? (payload["additionalVehicleStatus"] as? [String: Any])
        guard let ev = additional?["electricVehicleStatus"] as? [String: Any] else {
            return nil
        }

        func formatField(_ value: Any?) -> String {
            guard let value, !(value is NSNull) else { return "nil" }
            if let str = value as? String {
                return str
            }
            if let num = value as? NSNumber {
                if CFGetTypeID(num) == CFBooleanGetTypeID() {
                    return num.boolValue ? "true" : "false"
                }
                return num.stringValue
            }
            return String(describing: value)
        }

        let preheatText = formatField(ev["hvBatteryPreHeatingActive"])
        let chargerText = formatField(ev["chargerState"])
        return " · preheat=\(preheatText) · chargerState=\(chargerText)"
    }

    private static func isValidVINFormat(_ vin: String) -> Bool {
        let trimmed = vin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 17 else { return false }
        return trimmed.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0)
        }
    }

    private static func isAuthDiagnosticContext(contextLabel: String?, url: URL?) -> Bool {
        if let contextLabel {
            let lower = contextLabel.lowercased()
            if lower.contains("auth") || lower.contains("session") {
                return true
            }
        }
        let path = (url?.path ?? "").lowercased()
        return path.contains("/auth/") || path.contains("tspcode") || path.contains("checkuser") || path.contains("login")
    }

    private static func formattedDiagnosticPath(for url: URL?) -> String {
        guard let url else { return "/" }
        let host = url.host ?? ""
        let rawPath = url.path.isEmpty ? "/" : url.path
        let scrubbedSegments = rawPath.split(separator: "/", omittingEmptySubsequences: false).map { segment -> String in
            let s = String(segment)
            return isValidVINFormat(s) ? "<vin>" : s
        }
        let path = scrubbedSegments.joined(separator: "/")

        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let allowedQueryKeys: Set<String> = ["latest", "target", "needSharedCar", "page", "pageSize"]
        let querySuffix: String
        if let items = components?.queryItems, !items.isEmpty {
            let safeQuery = items.map { item in
                let value = allowedQueryKeys.contains(item.name) ? (item.value ?? "") : "<redacted>"
                return "\(item.name)=\(value)"
            }.joined(separator: "&")
            querySuffix = "?\(safeQuery)"
        } else {
            querySuffix = ""
        }

        if host.isEmpty {
            return "\(path)\(querySuffix)"
        }
        return "\(host)\(path)\(querySuffix)"
    }

    private func emitDiagnostic(_ entry: APIDiagnosticEntry) {
        onDiagnostic?(entry)
    }

    private func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Int {
        let duration = start.duration(to: .now)
        let components = duration.components
        let msFromSeconds = Int(components.seconds) * 1000
        let msFromAttoseconds = Int(components.attoseconds / 1_000_000_000_000_000)
        return max(0, msFromSeconds + msFromAttoseconds)
    }

    private static let redactedFieldKeys: Set<String> = [
        "accesstoken", "refreshtoken", "access_token", "refresh_token",
        "tokenvalue", "usertoken", "authtoken", "bearertoken", "authcode",
        "token", "jwt", "tspcode", "tsp_code", "password", "authorization",
        "secret", "prodsecret", "hmacsecretkey", "vinkey", "viniv",
        "vin", "vehiclevin", "email", "platenumber", "plateno", "licenseplate",
        "latitude", "longitude", "lat", "lon", "lng", "identifier"
    ]

    public static func sanitizedResponsePreview(from data: Data, isAuthEndpoint: Bool = false) -> String {
        guard !data.isEmpty else { return "" }
        guard let raw = String(data: data, encoding: .utf8) else {
            return "<binary \(data.count) bytes>"
        }
        return sanitizeJSONText(raw, isAuthEndpoint: isAuthEndpoint)
    }

    public static func sanitizeJSONText(_ raw: String, isAuthEndpoint: Bool = false) -> String {
        guard let data = raw.data(using: .utf8),
              let jsonObject = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        else {
            if isAuthEndpoint {
                return "<redacted auth payload>"
            }
            return "<omitted non-JSON payload (\(raw.utf8.count) bytes)>"
        }

        let redacted = redactJSONValue(jsonObject, currentKey: nil, isAuthEndpoint: isAuthEndpoint)
        if JSONSerialization.isValidJSONObject(redacted),
           let serialized = try? JSONSerialization.data(
               withJSONObject: redacted,
               options: [.sortedKeys, .withoutEscapingSlashes]
           ),
           let text = String(data: serialized, encoding: .utf8) {
            return String(text.prefix(1200))
        }
        return isAuthEndpoint ? "<redacted auth payload>" : "<omitted unserializable payload>"
    }

    private static func redactJSONValue(_ value: Any, currentKey: String?, isAuthEndpoint: Bool) -> Any {
        if let dict = value as? [String: Any] {
            var copy: [String: Any] = [:]
            copy.reserveCapacity(dict.count)
            for (key, nested) in dict {
                let lower = key.lowercased()
                let isAuthSecretKey = isAuthEndpoint
                    && ((lower == "code" && currentKey == "data") || (lower == "data" && nested is String))
                if redactedFieldKeys.contains(lower)
                    || lower.contains("token")
                    || lower.contains("secret")
                    || lower.contains("password")
                    || isAuthSecretKey {
                    copy[key] = "<redacted>"
                } else {
                    copy[key] = redactJSONValue(nested, currentKey: lower, isAuthEndpoint: isAuthEndpoint)
                }
            }
            return copy
        }
        if let array = value as? [Any] {
            return array.map { redactJSONValue($0, currentKey: currentKey, isAuthEndpoint: isAuthEndpoint) }
        }
        return value
    }

    private static func inspectEnvelopeStatus(from json: [String: Any]) -> (success: Bool?, code: String?, message: String?)? {
        let success = parseBool(json["success"])

        let code: String?
        if let strCode = json["code"] as? String {
            code = strCode
        } else if let intCode = json["code"] as? Int {
            code = String(intCode)
        } else {
            code = nil
        }
        let message = (json["message"] as? String) ?? (json["msg"] as? String)
        if success == nil && code == nil && message == nil {
            return nil
        }
        return (success: success, code: code, message: message)
    }

    private static func inspectEnvelopeStatus(from data: Data) -> (success: Bool?, code: String?, message: String?)? {
        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return nil
        }
        return inspectEnvelopeStatus(from: json)
    }

    private static func isEnvelopeAccepted(
        _ status: (success: Bool?, code: String?, message: String?)?
    ) -> Bool {
        guard let status else { return false }
        if status.success == false {
            return false
        }
        if let code = status.code {
            return isSuccessTSPCode(code)
        }
        return status.success ?? true
    }

    func validateJSONEnvelope(from data: Data) throws {
        guard !data.isEmpty else {
            throw ZeekrAPIError.decodingFailed("Empty response body from Zeekr EU TSP")
        }
        guard (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) != nil else {
            throw ZeekrAPIError.decodingFailed("Non-JSON response body received from Zeekr EU TSP")
        }
        let status = Self.inspectEnvelopeStatus(from: data)
        if status != nil && !Self.isEnvelopeAccepted(status) {
            throw makeRejectionError(code: status?.code ?? "ERROR", message: status?.message)
        }
    }

    private func isJSONEnvelopeSuccessful(from data: Data) -> Bool {
        guard !data.isEmpty,
              (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) != nil
        else {
            return false
        }
        guard let status = Self.inspectEnvelopeStatus(from: data) else {
            return true
        }
        return Self.isEnvelopeAccepted(status)
    }

    // MARK: Flexible EU Auth Chain Parsers

    private func parseAppAuthToken(from data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let tokenKeys = ["tokenValue", "token", "accessToken", "access_token", "userToken", "authToken", "jwt"]

        if let dataString = Self.nonEmptyString(root["data"]) {
            return dataString
        }
        if let dataDict = root["data"] as? [String: Any] {
            if let found = Self.firstString(in: dataDict, keys: tokenKeys) {
                return found
            }
            if let userInfo = dataDict["userInfo"] as? [String: Any],
               let found = Self.firstString(in: userInfo, keys: tokenKeys) {
                return found
            }
            if let auth = dataDict["auth"] as? [String: Any],
               let found = Self.firstString(in: auth, keys: tokenKeys) {
                return found
            }
        }
        return Self.firstString(in: root, keys: tokenKeys)
    }

    private func parseTSPCodeResult(from data: Data) -> (tspCode: String, loginId: String?)? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        if let dataString = Self.nonEmptyString(root["data"]) {
            return (tspCode: dataString, loginId: Self.firstStringOrIntString(in: root, keys: ["loginId", "login_id"]))
        }
        if let dataDict = root["data"] as? [String: Any] {
            if let found = Self.firstString(in: dataDict, keys: ["code", "tspCode", "tsp_code", "authCode"]) {
                let loginId = Self.firstStringOrIntString(in: dataDict, keys: ["loginId", "login_id"])
                    ?? Self.firstStringOrIntString(in: root, keys: ["loginId", "login_id"])
                return (tspCode: found, loginId: loginId)
            }
        }
        if let found = Self.firstString(in: root, keys: ["tspCode", "tsp_code", "authCode"]) {
            let loginId = Self.firstStringOrIntString(in: root, keys: ["loginId", "login_id"])
            return (tspCode: found, loginId: loginId)
        }
        return nil
    }

    private func parseBearerSession(
        from data: Data,
        fallbackUserId: String,
        fallbackRefreshToken: String
    ) throws -> ZeekrSession {
        let jsonObject: Any
        do {
            jsonObject = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw ZeekrAPIError.decodingFailed(error.localizedDescription)
        }

        guard let root = jsonObject as? [String: Any] else {
            throw ZeekrAPIError.decodingFailed("Expected JSON object in bearer login response")
        }

        let payloadDict = (root["data"] as? [String: Any]) ?? root
        let accessTokenKeys = ["accessToken", "access_token", "token", "jwt", "bearerToken"]
        let refreshTokenKeys = ["refreshToken", "refresh_token"]
        let userIdKeys = ["userId", "user_id", "uid", "openId", "accountId"]

        guard let accessToken = Self.firstString(in: payloadDict, keys: accessTokenKeys)
            ?? Self.firstString(in: root, keys: accessTokenKeys)
        else {
            throw ZeekrAPIError.decodingFailed("Missing accessToken in TSP bearer auth response")
        }

        let refreshToken = Self.firstString(in: payloadDict, keys: refreshTokenKeys)
            ?? Self.firstString(in: root, keys: refreshTokenKeys)
            ?? fallbackRefreshToken

        let userId = Self.firstStringOrIntString(in: payloadDict, keys: userIdKeys)
            ?? Self.firstStringOrIntString(in: root, keys: userIdKeys)
            ?? Self.extractJWTUserId(from: accessToken)
            ?? fallbackUserId

        let rawExpires = Self.firstDouble(
            in: payloadDict,
            keys: ["expiresIn", "expiresInSeconds", "expires_in", "expireIn", "expireTime", "ttl"]
        ) ?? Self.firstDouble(
            in: root,
            keys: ["expiresIn", "expiresInSeconds", "expires_in", "expireIn", "expireTime", "ttl"]
        )

        let expiresAt: Date
        if let rawExpires, rawExpires > 0 {
            if rawExpires > 1_000_000_000_000 {
                // Epoch milliseconds
                expiresAt = Date(timeIntervalSince1970: rawExpires / 1000.0)
            } else if rawExpires > 1_000_000_000 {
                // Epoch seconds
                expiresAt = Date(timeIntervalSince1970: rawExpires)
            } else {
                // Relative TTL seconds
                expiresAt = Date().addingTimeInterval(rawExpires)
            }
        } else if let jwtExp = Self.extractJWTExpiration(from: accessToken) {
            expiresAt = jwtExp
        } else {
            expiresAt = Date().addingTimeInterval(86400)
        }

        return ZeekrSession(
            accessToken: accessToken,
            refreshToken: refreshToken,
            userId: userId,
            expiresAt: expiresAt
        )
    }

    private func parseCommandAck(from data: Data) -> (commandId: String?, message: String?) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (nil, nil)
        }
        let dataDict = root["data"] as? [String: Any]
        let commandId = dataDict.flatMap { Self.firstStringOrIntString(in: $0, keys: ["commandId", "taskId", "requestId", "id"]) }
            ?? Self.firstStringOrIntString(in: root, keys: ["commandId", "taskId", "requestId"])
        let message = dataDict.flatMap { Self.firstString(in: $0, keys: ["message", "msg", "status"]) }
            ?? Self.firstString(in: root, keys: ["message", "msg"])
        return (commandId, message)
    }

    // MARK: Resilient Vehicle Status & Secondary Telemetry Parsers

    /// Parses one or more Zeekr EU TSP (`CX1E-EU` / Zeekr OS 2.2) JSON payloads into a `VehicleState`.
    ///
    /// Each payload may be either a standard `{ "code": "000000", "data": { ... } }` TSP envelope
    /// or an unwrapped JSON dictionary directly (for example, raw sections from `zeekr_capabilities.json`).
    public static func parseEUTSPPayloads(
        statusData: Data? = nil,
        latestSocData: Data? = nil,
        remoteControlStateData: Data? = nil,
        chargingStatusData: Data? = nil,
        chargingPlanData: Data? = nil,
        travelPlanData: Data? = nil,
        baseState: VehicleState = .defaultMock,
        isFreshTelemetry: Bool = true
    ) -> VehicleState {
        var state = baseState
        state.hasConfirmedLocation = false
        state.hasConfirmedLockStatus = false
        state.hasConfirmedExteriorTemp = false
        state.isFreshTelemetry = isFreshTelemetry

        if let statusDict = extractPayloadDict(from: statusData) {
            applyFlatStatusFields(from: statusDict, to: &state)
            let vehicleStatus = (statusDict["vehicleStatus"] as? [String: Any]) ?? statusDict
            applyFlatStatusFields(from: vehicleStatus, to: &state)
            applyNestedZeekrStatus(from: vehicleStatus, to: &state)
        }

        if let socDict = extractPayloadDict(from: latestSocData) {
            applyLatestSoc(from: socDict, to: &state)
        }

        if let chargingDict = extractPayloadDict(from: chargingStatusData) {
            applyChargingStatusQRVS(from: chargingDict, to: &state)
        }

        if let rcDict = extractPayloadDict(from: remoteControlStateData) {
            applyRemoteControlState(from: rcDict, to: &state)
        }

        if let planDict = extractPayloadDict(from: chargingPlanData) {
            applyChargingPlan(from: planDict, to: &state)
        }

        if let travelDict = extractPayloadDict(from: travelPlanData) {
            applyTravelPlan(from: travelDict, to: &state)
        }

        return state
    }

    private static func extractPayloadDict(from data: Data?) -> [String: Any]? {
        guard
            let data,
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return nil
        }
        if let dataDict = root["data"] as? [String: Any] {
            return dataDict
        }
        return root
    }

    private static func applyLatestSoc(from payload: [String: Any], to state: inout VehicleState) {
        if let rawLimit = firstDouble(
            in: payload,
            keys: ["soc", "targetSoc", "chargeLimit", "socLimit", "limitSoc", "maxSoc", "chargeTargetSoc"]
        ) {
            let normalized = rawLimit > 100.0 ? (rawLimit / 10.0) : rawLimit
            state.chargeLimitPercent = min(100, max(50, Int(normalized.rounded())))
        }

        if let currentSoc = firstInt(in: payload, keys: ["currentSoc", "batteryLevel", "chargeLevel"]) {
            state.stateOfChargePercent = min(100, max(0, currentSoc))
        }
    }

    private static func applyChargingStatusQRVS(from dict: [String: Any], to state: inout VehicleState) {
        let power = firstDouble(in: dict, keys: ["chargePower", "chargingPower"]) ?? 0
        let voltage = firstDouble(in: dict, keys: ["chargeVoltage"]) ?? 0
        let current = firstDouble(in: dict, keys: ["chargeCurrent"]) ?? 0
        let hasLivePowerFlow = power > 0.1 || (voltage > 10.0 && current > 0.1)

        if power > 0.1 {
            state.reportedChargePowerKW = power
            state.chargeMode = power > 25.0 ? .dc420kW : .ac22kW
        } else if dict["chargePower"] != nil || dict["chargingPower"] != nil {
            state.reportedChargePowerKW = nil
        }

        if voltage > 10.0 {
            state.reportedChargeVoltageV = voltage
            if voltage > 450.0 {
                state.chargeMode = .dc420kW
            }
            // Live voltage at inlet means cable is physically connected (port open)
            state.isChargePortOpen = true
        } else if !state.isCharging && !hasLivePowerFlow && dict["chargeVoltage"] != nil {
            state.reportedChargeVoltageV = nil
        }

        if hasLivePowerFlow {
            state.isCharging = true
            state.isPluggedIn = true
            state.isChargePortOpen = true
        } else {
            let chargerStateRaw = dict["chargerState"]
            let stateInt = chargerStateRaw.flatMap(parseInt)
            let hasZeroPowerReading = (dict["chargePower"] != nil || dict["chargingPower"] != nil)
                && power <= 0.1
                && current <= 0.1

            if hasZeroPowerReading {
                // QRVS explicitly reports 0.0 kW / 0.0 A flowing -> charging is stopped/paused.
                state.isCharging = false
            } else if let chargerStateRaw, let active = parseChargerActive(chargerStateRaw) {
                state.isCharging = active
                if active {
                    state.isPluggedIn = true
                    state.isChargePortOpen = true
                }
            }

            // CX1E-EU: chargerState "4"/"5"/"6"/"26" or active codes = cable connected
            if let stateInt, Self.connectedChargerStateCodes.contains(stateInt) {
                state.isPluggedIn = true
                state.isChargePortOpen = true
            }
        }
    }

    private static func applyChargingPlan(from dict: [String: Any], to state: inout VehicleState) {
        var plan = state.chargingPlan
        if let start = firstString(in: dict, keys: ["startTime", "chargeStartTime"]), start.contains(":") {
            plan.startTime = start
        }
        if let end = firstString(in: dict, keys: ["endTime", "chargeEndTime"]), end.contains(":") {
            plan.endTime = end
        }
        if let cmd = firstString(in: dict, keys: ["command", "status", "switchStatus", "state"])?.lowercased() {
            if cmd == "start" || cmd == "1" || cmd == "true" || cmd == "on" || cmd == "active" {
                plan.isEnabled = true
            } else if cmd == "stop" || cmd == "0" || cmd == "2" || cmd == "false" || cmd == "off" {
                plan.isEnabled = false
            }
        } else if let enabled = firstBool(in: dict, keys: ["isActive", "enabled", "openStatus"]) {
            plan.isEnabled = enabled
        }
        if let bcCycle = parseBool(dict["bcCycleActive"]) {
            plan.bcCycleActive = bcCycle
        }
        if let bcTemp = parseBool(dict["bcTempActive"]) {
            plan.bcTempActive = bcTemp
        }
        if let target = firstStringOrIntString(in: dict, keys: ["target"]), !target.isEmpty {
            plan.target = target
        }
        if let timerId = firstStringOrIntString(in: dict, keys: ["timerId"]), !timerId.isEmpty {
            plan.timerId = timerId
        }
        if let scheduledTime = firstStringOrIntString(in: dict, keys: ["scheduledTime"]), !scheduledTime.isEmpty {
            plan.scheduledTime = scheduledTime
        }
        state.chargingPlan = plan
    }

    static func applyTravelPlan(from dict: [String: Any], to state: inout VehicleState) {
        var plan = state.travelPlan
        if let cmd = firstString(in: dict, keys: ["command", "status", "switchStatus", "state"])?.lowercased() {
            if cmd == "start" || cmd == "1" || cmd == "true" || cmd == "on" || cmd == "active" {
                plan.isEnabled = true
            } else if cmd == "stop" || cmd == "0" || cmd == "2" || cmd == "false" || cmd == "off" {
                plan.isEnabled = false
            }
        } else if let enabled = firstBool(in: dict, keys: ["isActive", "enabled", "openStatus"]) {
            plan.isEnabled = enabled
        }
        if let btActive = parseBool(dict["btActive"]) {
            plan.batteryPreconditioning = btActive
        } else if let btTempActive = parseBool(dict["btTempActive"]) {
            plan.batteryPreconditioning = btTempActive
        }
        if let ac = parseBool(dict["ac"]) {
            plan.acPreconditioning = ac
        }
        if let bw = parseOneActiveStatus(dict["bw"]) {
            plan.steeringWheelHeating = bw
        }
        if let timerId = firstStringOrIntString(in: dict, keys: ["timerId"]), !timerId.isEmpty {
            plan.timerId = timerId
        }
        var parsedSlots: [TravelScheduleSlot] = []
        if let rawList = dict["scheduleList"] as? [[String: Any]] {
            for item in rawList {
                if let day = firstStringOrIntString(in: item, keys: ["day"]),
                   let start = firstString(in: item, keys: ["startTime", "departureTime"]),
                   !day.isEmpty,
                   start.contains(":") {
                    let activation = firstStringOrIntString(in: item, keys: ["timerActivation"]) ?? "1"
                    parsedSlots.append(
                        TravelScheduleSlot(day: day, startTime: start, timerActivation: activation)
                    )
                }
            }
        }
        plan.scheduleList = parsedSlots

        var didResolveTime = false
        if let start = firstString(in: dict, keys: ["startTime", "departureTime"]), start.contains(":") {
            plan.departureTime = start
            if let scheduledMs = firstStringOrIntString(in: dict, keys: ["scheduledTime"]), !scheduledMs.isEmpty {
                plan.scheduledTimeMs = scheduledMs
            } else {
                plan.scheduledTimeMs = ""
            }
            didResolveTime = true
        } else if let scheduledMs = firstStringOrIntString(in: dict, keys: ["scheduledTime"]),
                  let msVal = Double(scheduledMs),
                  msVal > 1_000_000_000_000 {
            plan.scheduledTimeMs = scheduledMs
            let date = Date(timeIntervalSince1970: msVal / 1000.0)
            plan.departureTime = Self.posixTimeFormatter.string(from: date)
            plan.dayLabel = Self.posixWeekdayFormatter.string(from: date)
            didResolveTime = true
        }

        if !didResolveTime, let primarySlot = parsedSlots.first(where: { $0.timerActivation == "1" }) ?? parsedSlots.first {
            plan.dayLabel = TravelScheduleSlot.weekdayShortLabel(for: primarySlot.day)
            plan.departureTime = primarySlot.startTime
            plan.scheduledTimeMs = ""
        }
        state.travelPlan = plan
    }

    internal static func buildChargingPlanRequestBody(
        for plan: ChargingSchedulePlan,
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws -> Data {
        let trimmedTarget = plan.target.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTimerId = plan.timerId.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedScheduledTime = plan.scheduledTime.trimmingCharacters(in: .whitespacesAndNewlines)
        let scheduledTime: String
        if plan.isEnabled {
            scheduledTime = nextScheduledTimestampMs(forHHMM: plan.startTime, now: now, calendar: calendar)
        } else if !trimmedScheduledTime.isEmpty {
            scheduledTime = trimmedScheduledTime
        } else {
            scheduledTime = nextScheduledTimestampMs(forHHMM: plan.startTime, now: now, calendar: calendar)
        }
        let dto = SetChargingPlanRequestDTO(
            bcCycleActive: plan.bcCycleActive,
            bcTempActive: plan.bcTempActive,
            command: plan.isEnabled ? "start" : "stop",
            endTime: plan.isEnabled ? plan.endTime : nil,
            scheduledTime: scheduledTime,
            startTime: plan.isEnabled ? plan.startTime : nil,
            target: trimmedTarget.isEmpty ? "2" : trimmedTarget,
            timerId: trimmedTimerId.isEmpty ? "2" : trimmedTimerId
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(dto)
    }

    internal static func nextScheduledTimestampMs(
        forHHMM hhmm: String,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        let parts = hhmm.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else {
            return String(Int64(now.addingTimeInterval(3600).timeIntervalSince1970 * 1000.0))
        }
        var comps = calendar.dateComponents([.year, .month, .day], from: now)
        comps.hour = parts[0]
        comps.minute = parts[1]
        comps.second = 0
        guard var target = calendar.date(from: comps) else {
            return String(Int64(now.addingTimeInterval(3600).timeIntervalSince1970 * 1000.0))
        }
        if target <= now {
            target = calendar.date(byAdding: .day, value: 1, to: target) ?? target
        }
        return String(Int64(target.timeIntervalSince1970 * 1000.0))
    }

    private static func applyRemoteControlState(from dict: [String: Any], to state: inout VehicleState) {
        if let vstd = parseOneActiveStatus(dict["vstdModeState"]) {
            state.isSentryArmed = vstd
        } else if let sentry = firstBool(in: dict, keys: ["sentryArmed", "isSentryArmed", "sentryMode"]) {
            state.isSentryArmed = sentry
        }

        if let camping = parseOneActiveStatus(dict["campingModeState"]) {
            state.isCampPetModeActive = camping
        } else if let campPet = firstBool(in: dict, keys: ["campPetMode", "isCampPetModeActive"]) {
            state.isCampPetModeActive = campPet
        }
    }

    private static func applyFlatStatusFields(from dict: [String: Any], to state: inout VehicleState) {
        if let soc = firstInt(in: dict, keys: ["soc", "chargeLevel", "batteryLevel", "batterySoc"]) {
            state.stateOfChargePercent = min(100, max(0, soc))
        }
        if let limit = firstInt(in: dict, keys: ["chargeLimit", "targetSoc", "socLimit", "chargeTargetSoc"]) {
            state.chargeLimitPercent = min(100, max(50, limit))
        }
        if let locked = firstBool(in: dict, keys: ["locked", "isLocked", "lockStatus"]) {
            state.isLocked = locked
            state.hasConfirmedLockStatus = true
        }
        if let climate = firstBool(in: dict, keys: ["climateActive", "isClimateActive", "acActive", "preClimateActive"]) {
            state.isClimateActive = climate
        }
        if let driverTemp = firstDouble(in: dict, keys: ["driverTempC", "driverTemp", "drvTemp"]) {
            state.driverTempC = driverTemp
        }
        if let passengerTemp = firstDouble(in: dict, keys: ["passengerTempC", "passengerTemp", "passTemp"]) {
            state.passengerTempC = passengerTemp
        }
        if let rearTemp = firstDouble(in: dict, keys: ["rearTempC", "rearTemp"]) {
            state.rearTempC = rearTemp
        }
        if let interiorTemp = firstDouble(in: dict, keys: ["interiorTempC", "interiorTemp", "cabinTemp"]) {
            state.interiorTempC = interiorTemp
        }
        if let exteriorTemp = firstDouble(in: dict, keys: ["exteriorTempC", "exteriorTemp", "ambientTemp"]) {
            state.exteriorTempC = exteriorTemp
            state.hasConfirmedExteriorTemp = true
        }
        if let pm25 = firstInt(in: dict, keys: ["pm25", "interiorPM25", "pm25Value"]) {
            state.pm25Micrograms = max(0, pm25)
        }
        if let rearHeat = firstBool(in: dict, keys: ["rearSeatsHeated", "rearSeatHeatStatus"]) {
            state.isRearSeatsHeated = rearHeat
        }
        if let sunshade = firstBool(in: dict, keys: ["panoramicSunshadeClosed", "sunshadeClosed"]) {
            state.isPanoramicSunshadeClosed = sunshade
        }
        if let fragrance = firstBool(in: dict, keys: ["fragranceActive", "fragActive"]) {
            state.isFragranceActive = fragrance
        }
        if let charging = firstBool(in: dict, keys: ["charging", "isCharging", "chargingStatus"]) {
            state.isCharging = charging
        }
        if let chargePort = firstBool(in: dict, keys: ["chargePortOpen", "isChargePortOpen"]) {
            state.isChargePortOpen = chargePort
        }
        if let frunk = firstBool(in: dict, keys: ["frunkOpen", "isFrunkOpen", "hoodOpen"]) {
            state.isFrunkOpen = frunk
        }
        if let tailgate = firstBool(in: dict, keys: ["tailgateOpen", "isTailgateOpen", "trunkOpen"]) {
            state.isTailgateOpen = tailgate
        }
        if let sentry = firstBool(in: dict, keys: ["sentryArmed", "isSentryArmed", "sentryMode"]) {
            state.isSentryArmed = sentry
        }
        if let windows = firstBool(in: dict, keys: ["windowsVented", "isWindowsVented"]) {
            state.isWindowsVented = windows
        }
        if let lat = firstDouble(in: dict, keys: ["latitude", "lat"]),
           let lon = firstDouble(in: dict, keys: ["longitude", "lon", "lng"]),
           lat != 0 || lon != 0 {
            updateLocation(latitude: lat, longitude: lon, in: &state)
        }
    }

    private static func updateLocation(latitude lat: Double, longitude lon: Double, in state: inout VehicleState) {
        guard VehicleAutomationPolicy.isValidCoordinate(latitude: lat, longitude: lon) else {
            return
        }
        let isNearStockholm = abs(lat - 59.3293) < 0.25 && abs(lon - 18.0686) < 0.40
        let isNearPrevious = state.hasConfirmedLocation
            && abs(lat - state.location.latitude) < 0.0045
            && abs(lon - state.location.longitude) < 0.008
        let locality: String
        if isNearPrevious && !state.location.locality.isEmpty {
            locality = state.location.locality
        } else if isNearStockholm {
            locality = VehicleLocation.stockholmDefault.locality
        } else {
            locality = ""
        }
        state.location = VehicleLocation(
            locality: locality,
            latitude: lat,
            longitude: lon
        )
        state.hasConfirmedLocation = true
    }

    private static func applyNestedZeekrStatus(from vehicleStatus: [String: Any], to state: inout VehicleState) {
        // Basic Vehicle Status -> Position
        if let basic = vehicleStatus["basicVehicleStatus"] as? [String: Any] {
            if let position = basic["position"] as? [String: Any],
               let lat = firstDouble(in: position, keys: ["latitude", "lat"]),
               let lon = firstDouble(in: position, keys: ["longitude", "lon", "lng"]),
               lat != 0 || lon != 0 {
                updateLocation(latitude: lat, longitude: lon, in: &state)
            }
        } else if let position = vehicleStatus["position"] as? [String: Any],
                  let lat = firstDouble(in: position, keys: ["latitude", "lat"]),
                  let lon = firstDouble(in: position, keys: ["longitude", "lon", "lng"]),
                  lat != 0 || lon != 0 {
            updateLocation(latitude: lat, longitude: lon, in: &state)
        }

        let additional = (vehicleStatus["additionalVehicleStatus"] as? [String: Any]) ?? vehicleStatus

        // Electric Vehicle Status
        if let ev = additional["electricVehicleStatus"] as? [String: Any] {
            let explicitSoc = firstInt(in: ev, keys: ["chargeLevel", "soc", "batteryLevel"])
            if let chargeLevel = explicitSoc {
                state.stateOfChargePercent = min(100, max(0, chargeLevel))
            }
            if let targetSoc = firstDouble(in: ev, keys: ["chargeLimit", "targetSoc", "socLimit"]) {
                let normalized = targetSoc > 100.0 ? (targetSoc / 10.0) : targetSoc
                state.chargeLimitPercent = min(100, max(50, Int(normalized.rounded())))
            }
            if let dte = firstInt(in: ev, keys: ["distanceToEmptyOnBatteryOnly"]), dte >= 0 {
                state.reportedRangeKm = dte
                if explicitSoc == nil, dte > 0 {
                    let inferredSoc = Int((Double(dte) / Double(max(1, state.specs.wltpRangeKm)) * 100.0).rounded())
                    state.stateOfChargePercent = min(100, max(0, inferredSoc))
                }
            }

            let preheatChargerState = parseInt(ev["chargerState"])
            if let preheating = parseBool(ev["hvBatteryPreHeatingActive"]) {
                state.isBatteryPreconditioningActive = preheating || (preheatChargerState == 5)
            } else if let preheatChargerState {
                state.isBatteryPreconditioningActive = (preheatChargerState == 5)
            }

            let acVoltage = parseDouble(ev["chargeUAct"]) ?? 0
            let acCurrent = parseDouble(ev["chargeIAct"]) ?? 0
            let dcVoltage = parseDouble(ev["dcChargePileUAct"]) ?? 0
            let dcCurrent = parseDouble(ev["dcChargePileIAct"]) ?? 0
            let evPower = firstDouble(in: ev, keys: ["chargePower", "chargingPower", "dcChargePower"]) ?? 0
            let hasLiveEvFlow = evPower > 0.1
                || (acVoltage > 10.0 && acCurrent > 0.1)
                || (dcVoltage > 10.0 && dcCurrent > 0.1)

            let evIsChargingBool = parseBool(ev["isCharging"])
            let evChargerStateActive = ev["chargerState"].flatMap(parseChargerActive)
            let hasExplicitZeroEvFlow = (ev["chargeIAct"] != nil || ev["chargeUAct"] != nil)
                && acCurrent <= 0.1
                && dcCurrent <= 0.1
                && evPower <= 0.1

            if hasLiveEvFlow || evIsChargingBool == true {
                state.isCharging = true
            } else if let active = evChargerStateActive {
                state.isCharging = active && !hasExplicitZeroEvFlow
            } else if evIsChargingBool == false {
                state.isCharging = false
            }

            if let chargerStateRaw = ev["chargerState"],
               let mode = parseChargeMode(from: chargerStateRaw, evDict: ev) {
                state.chargeMode = mode
            }

            // Detect plugged-in / open charge port across all CX1E-EU CCS2 telemetry fields:
            // - statusOfChargerConnection: "0" = unplugged, "1"/"2"/"3" = cable connected (ignore 8=init, 9=fail, 10=partial)
            // - chargerState: "4"/"5"/"6"/"26" = cable connected & stopped/standby, "2"/"15"/"24"/"25"/"28"/"30" = actively charging
            // - chargeLidDcAcStatus: "1" = EU combined CCS2 lid open, "0"/"2" = closed
            // - chargeLidAcStatus: "1" = open, "0"/"2" = closed
            let connCode = parseInt(ev["statusOfChargerConnection"]) ?? 0
            let dcConnCode = parseInt(ev["dcDcConnectStatus"]) ?? 0
            let chargerStateInt = parseInt(ev["chargerState"]) ?? 0
            let isPluggedIn = state.isCharging
                || (parseBool(ev["isPluggedIn"]) == true)
                || (1...3).contains(connCode)
                || (1...3).contains(dcConnCode)
                || Self.connectedChargerStateCodes.contains(chargerStateInt)
                || acVoltage > 10.0
                || dcVoltage > 10.0
                || hasLiveEvFlow
            let lidAcOpen = parseOneActiveStatus(ev["chargeLidAcStatus"]) == true
            let lidDcAcOpen = parseOneActiveStatus(ev["chargeLidDcAcStatus"]) == true
            let explicitPortOpen = firstBool(in: ev, keys: ["chargePortOpen", "isChargePortOpen"]) == true

            state.isPluggedIn = isPluggedIn

            if isPluggedIn || lidAcOpen || lidDcAcOpen || explicitPortOpen {
                state.isChargePortOpen = true
            } else if ev["chargeLidAcStatus"] != nil
                        || ev["chargeLidDcAcStatus"] != nil
                        || ev["isPluggedIn"] != nil
                        || ev["statusOfChargerConnection"] != nil
                        || ev["chargePortOpen"] != nil
                        || ev["isChargePortOpen"] != nil {
                state.isChargePortOpen = false
            }

            if let minutesToFull = firstInt(in: ev, keys: ["timeToFullyCharged"]) {
                if minutesToFull >= 0 && minutesToFull < 2047 {
                    state.reportedMinutesToFull = minutesToFull
                } else {
                    state.reportedMinutesToFull = nil
                }
            }

            if dcVoltage > 10.0 {
                state.reportedChargeVoltageV = dcVoltage
                if dcVoltage > 450.0 {
                    state.chargeMode = .dc420kW
                }
            } else if acVoltage > 10.0 {
                state.reportedChargeVoltageV = acVoltage
            } else if ev["chargeUAct"] != nil || ev["dcChargePileUAct"] != nil {
                state.reportedChargeVoltageV = nil
            }

            if evPower > 0.1 {
                state.reportedChargePowerKW = evPower
            } else if dcVoltage > 10.0 && dcCurrent > 0.1 {
                state.reportedChargePowerKW = (dcVoltage * dcCurrent) / 1000.0
            } else if acVoltage > 10.0 && acCurrent > 0.1 {
                // Single/3-phase AC estimate if qrvs chargePower is absent
                let phaseFactor = acVoltage >= 300.0 ? sqrt(3.0) : 1.0
                state.reportedChargePowerKW = (phaseFactor * acVoltage * acCurrent) / 1000.0
            } else if !state.isCharging
                        || ev["chargePower"] != nil
                        || ev["chargingPower"] != nil
                        || ev["dcChargePower"] != nil
                        || ev["chargeIAct"] != nil
                        || ev["dcChargePileIAct"] != nil {
                state.reportedChargePowerKW = nil
            }

            if let dischargeRaw = ev["disChargeSts"] {
                if let s = dischargeRaw as? String {
                    state.isV2LActive = s.trimmingCharacters(in: .whitespacesAndNewlines) == "1"
                } else if let active = parseOneActiveStatus(dischargeRaw) {
                    state.isV2LActive = active
                }
            }
        }

        // Climate Status
        if let climate = additional["climateStatus"] as? [String: Any] {
            if let interior = firstDouble(in: climate, keys: ["interiorTemp", "interiorTemperature", "cabinTemp"]) {
                state.interiorTempC = interior
            }
            if let exterior = firstDouble(in: climate, keys: ["exteriorTemp", "exteriorTemperature", "ambientTemp"]) {
                state.exteriorTempC = exterior
                state.hasConfirmedExteriorTemp = true
            }
            if let driverTemp = firstDouble(in: climate, keys: ["driverTemp", "drvTemp", "drvSetTemp"]) {
                state.driverTempC = driverTemp
            }
            if let passTemp = firstDouble(in: climate, keys: ["passengerTemp", "passTemp", "passSetTemp"]) {
                state.passengerTempC = passTemp
            }
            if let rearTemp = firstDouble(in: climate, keys: ["rearTemp", "rearSetTemp"]) {
                state.rearTempC = rearTemp
            }

            let preClimate = parseBool(climate["preClimateActive"])
            let climateSts = parseOneActiveStatus(climate["climateSts"])
            if preClimate != nil || climateSts != nil {
                state.isClimateActive = (preClimate == true) || (climateSts == true)
            } else if let legacyClimate = firstBool(
                in: climate,
                keys: ["acStatus", "airConditionerStatus", "climateActive"]
            ) {
                state.isClimateActive = legacyClimate
            }

            let winPosKeys = [
                "winPosDriver",
                "winPosPassenger",
                "winPosDriverRear",
                "winPosPassengerRear"
            ]
            let winStatusKeys = [
                "winStatusDriver",
                "winStatusPassenger",
                "winStatusDriverRear",
                "winStatusPassengerRear"
            ]
            let winPosValues = winPosKeys.compactMap { parseDouble(climate[$0]) }
            let winStatusValues = winStatusKeys.compactMap { parseDoorOpenStatus(climate[$0]) }
            if !winPosValues.isEmpty || !winStatusValues.isEmpty {
                state.isWindowsVented = winPosValues.contains(where: { $0 > 0 }) || winStatusValues.contains(true)
            }

            // `curtainPos` is percent open (0 = closed, 100 = open; 101+ = N/A sentinel).
            // `curtainOpenStatus` uses 1 = closed, 2 = open.
            if let curtainPos = parseDouble(climate["curtainPos"]), (0.0...100.0).contains(curtainPos) {
                state.isPanoramicSunshadeClosed = curtainPos <= 5.0
            } else if let closed = parseCurtainOpenStatusClosed(climate["curtainOpenStatus"]) {
                state.isPanoramicSunshadeClosed = closed
            } else if let sunshadeClosed = firstBool(in: climate, keys: ["sunCurtainRearClosed", "sunshadeClosed"]) {
                state.isPanoramicSunshadeClosed = sunshadeClosed
            }

            if let steerActive = parseOneActiveStatus(climate["steerWhlHeatingSts"]) {
                if steerActive {
                    let detail = firstInt(in: climate, keys: ["steerWhlHeatingDetail", "steerWhlHeatLevel", "steerWhlHeatingLevel"])
                    if let detail, (1...3).contains(detail) {
                        state.steeringWheelHeatLevel = detail
                    } else if state.steeringWheelHeatLevel == 0 {
                        state.steeringWheelHeatLevel = 2
                    }
                } else {
                    state.steeringWheelHeatLevel = 0
                }
            } else if let steerHeat = firstBool(in: climate, keys: ["steeringWheelHeat"]) {
                state.steeringWheelHeatLevel = steerHeat ? max(1, state.steeringWheelHeatLevel) : 0
            }

            if let defrost = parseOneActiveStatus(climate["defrost"]) {
                state.isDefrostActive = defrost
            } else if let defrost = firstBool(in: climate, keys: ["frontDefrostStatus", "defrostStatus"]) {
                state.isDefrostActive = defrost
            }

            if let frag = firstBool(in: climate, keys: ["fragActive", "fragranceStatus"]) {
                state.isFragranceActive = frag
            }

            if let driverSeat = parseSeatComfort(
                heatStatus: climate["drvHeatSts"],
                ventDetail: climate["drvVentDetail"]
            ) {
                state.driverSeatComfort = driverSeat
            }
            if let passengerSeat = parseSeatComfort(
                heatStatus: climate["passHeatingSts"],
                ventDetail: climate["passVentDetail"]
            ) {
                state.passengerSeatComfort = passengerSeat
            }

            if let rlHeat = parseInt(climate["rlHeatingSts"]) {
                state.rearLeftSeatHeatLevel = min(3, max(0, rlHeat))
            }
            if let rrHeat = parseInt(climate["rrHeatingSts"]) {
                state.rearRightSeatHeatLevel = min(3, max(0, rrHeat))
            }

            if let pm25 = firstInt(in: climate, keys: ["pm25", "interiorPM25"]) {
                state.pm25Micrograms = max(0, pm25)
            }
        }

        // Pollution Status -> Interior PM2.5 (only when non-nil numeric)
        if let pollution = additional["pollutionStatus"] as? [String: Any] {
            if let pm25 = firstInt(in: pollution, keys: ["interiorPM25"]) {
                state.pm25Micrograms = max(0, pm25)
            }
        }

        // Safety & Driving Safety Status (locks, doors, hood, trunk, windows, sentry)
        let safetyDicts: [[String: Any]] = [
            additional["safetyStatus"] as? [String: Any],
            additional["drivingSafetyStatus"] as? [String: Any]
        ].compactMap { $0 }

        for safety in safetyDicts {
            if let lockRaw = safety["centralLockingStatus"] ?? safety["doorLockStatus"] {
                if let locked = parseCentralLockStatus(lockRaw) {
                    state.isLocked = locked
                    state.hasConfirmedLockStatus = true
                }
            }
            if let fl = parseDoorOpenStatus(safety["doorOpenStatusDriver"]) {
                state.doors.frontLeft = fl
            }
            if let fr = parseDoorOpenStatus(safety["doorOpenStatusPassenger"]) {
                state.doors.frontRight = fr
            }
            if let rl = parseDoorOpenStatus(safety["doorOpenStatusDriverRear"]) {
                state.doors.rearLeft = rl
            }
            if let rr = parseDoorOpenStatus(safety["doorOpenStatusPassengerRear"]) {
                state.doors.rearRight = rr
            }
            if let hood = parseDoorOpenStatus(safety["engineHoodOpenStatus"]) {
                state.isFrunkOpen = hood
            }
            if let trunk = parseDoorOpenStatus(safety["trunkOpenStatus"]) {
                state.isTailgateOpen = trunk
            }
            if let sentry = firstBool(in: safety, keys: ["sentryStatus", "sentryModeStatus", "sentryArmed"]) {
                state.isSentryArmed = sentry
            }

            let windowKeys = [
                "windowOpenStatusDriver",
                "windowOpenStatusPassenger",
                "windowOpenStatusDriverRear",
                "windowOpenStatusPassengerRear"
            ]
            let windowValues = windowKeys.compactMap { parseDoorOpenStatus(safety[$0]) }
            if !windowValues.isEmpty {
                state.isWindowsVented = windowValues.contains(true)
            }
        }

        // Maintenance Status -> Tire Pressures, Odometer, 12V Main Battery
        if let maintenance = additional["maintenanceStatus"] as? [String: Any] {
            if let fl = firstTireBar(in: maintenance, keys: ["tyreStatusDriver", "tyrePressureDriver", "tyrePreDriver"]) {
                state.tirePressures.frontLeftBar = fl
            }
            if let fr = firstTireBar(in: maintenance, keys: ["tyreStatusPassenger", "tyrePressurePassenger", "tyrePrePassenger"]) {
                state.tirePressures.frontRightBar = fr
            }
            if let rl = firstTireBar(in: maintenance, keys: ["tyreStatusDriverRear", "tyrePressureDriverRear", "tyrePreDriverRear"]) {
                state.tirePressures.rearLeftBar = rl
            }
            if let rr = firstTireBar(in: maintenance, keys: ["tyreStatusPassengerRear", "tyrePressurePassengerRear", "tyrePrePassengerRear"]) {
                state.tirePressures.rearRightBar = rr
            }
            if let odometer = firstInt(in: maintenance, keys: ["odometer"]), odometer >= 0 {
                state.odometerKm = odometer
            }
            if let mainBattery = maintenance["mainBatteryStatus"] as? [String: Any],
               let voltage = firstDouble(in: mainBattery, keys: ["voltage"]),
               voltage > 0 {
                state.twelveVoltBatteryV = voltage
            }
        }
    }

    // MARK: Primitive JSON Extraction Helpers

    private static func isJSONBoolean(_ raw: Any?) -> Bool {
        guard let num = raw as? NSNumber else { return false }
        return CFGetTypeID(num) == CFBooleanGetTypeID()
    }

    private static func nonEmptyString(_ raw: Any?) -> String? {
        guard let str = raw as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func firstString(in dict: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = nonEmptyString(dict[key]) {
                return value
            }
        }
        return nil
    }

    private static func firstStringOrIntString(in dict: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = nonEmptyString(dict[key]) {
                return value
            }
            if isJSONBoolean(dict[key]) { continue }
            if let intVal = dict[key] as? Int {
                return String(intVal)
            }
            if let int64Val = dict[key] as? Int64 {
                return String(int64Val)
            }
        }
        return nil
    }

    private static func firstDouble(in dict: [String: Any], keys: [String]) -> Double? {
        for key in keys {
            if let d = parseDouble(dict[key]) {
                return d
            }
        }
        return nil
    }

    private static func firstInt(in dict: [String: Any], keys: [String]) -> Int? {
        for key in keys {
            if let i = parseInt(dict[key]) {
                return i
            }
        }
        return nil
    }

    static func parseInt(_ raw: Any?) -> Int? {
        guard let raw, !(raw is NSNull), !isJSONBoolean(raw) else { return nil }
        if let i = raw as? Int {
            return i
        }
        if let d = parseDouble(raw) {
            return Int(exactly: d.rounded())
        }
        return nil
    }

    private static func parseDouble(_ raw: Any?) -> Double? {
        guard let raw, !(raw is NSNull), !isJSONBoolean(raw) else { return nil }
        switch raw {
        case let d as Double:
            return d.isFinite ? d : nil
        case let i as Int:
            return Double(i)
        case let n as NSNumber:
            let d = n.doubleValue
            return d.isFinite ? d : nil
        case let s as String:
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let d = Double(trimmed), d.isFinite else { return nil }
            return d
        default:
            return nil
        }
    }

    private static func firstBool(in dict: [String: Any], keys: [String]) -> Bool? {
        for key in keys {
            if let b = parseBool(dict[key]) {
                return b
            }
        }
        return nil
    }

    private static func parseBool(_ raw: Any?) -> Bool? {
        guard let raw, !(raw is NSNull) else { return nil }
        if isJSONBoolean(raw), let num = raw as? NSNumber {
            return num.boolValue
        }
        if let i = raw as? Int {
            return i != 0
        }
        if let s = raw as? String {
            switch s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "1", "true", "yes", "on", "active", "open", "opened", "locked", "armed", "charging":
                return true
            case "0", "false", "no", "off", "inactive", "closed", "close", "unlocked", "disarmed", "idle", "stopped":
                return false
            default:
                return nil
            }
        }
        return nil
    }

    /// Parses Zeekr `CX1E-EU` status flags where `"1"` = active/open/armed and `"0"` or `"2"` = inactive/closed/off.
    private static func parseOneActiveStatus(_ raw: Any?) -> Bool? {
        guard let raw, !(raw is NSNull) else { return nil }
        if isJSONBoolean(raw), let num = raw as? NSNumber {
            return num.boolValue
        }
        if let i = raw as? Int {
            if i == 1 { return true }
            if i == 0 || i == 2 { return false }
            return nil
        }
        if let s = raw as? String {
            switch s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "1", "true", "on", "active", "open", "opened", "armed":
                return true
            case "0", "2", "false", "off", "inactive", "closed", "close", "disarmed":
                return false
            default:
                return nil
            }
        }
        return nil
    }

    private static func parseCentralLockStatus(_ raw: Any?) -> Bool? {
        guard let raw, !(raw is NSNull) else { return nil }
        if isJSONBoolean(raw), let num = raw as? NSNumber {
            return num.boolValue
        }
        if let i = raw as? Int {
            // CX1E-EU / Zeekr OS 2.2: 1 = locked, 0 or 2 = unlocked
            if i == 1 { return true }
            if i == 0 || i == 2 { return false }
            return nil
        }
        if let s = raw as? String {
            switch s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "1", "locked", "true":
                return true
            case "0", "2", "unlocked", "false":
                return false
            default:
                return nil
            }
        }
        return nil
    }

    private static func parseDoorOpenStatus(_ raw: Any?) -> Bool? {
        guard let raw, !(raw is NSNull) else { return nil }
        if isJSONBoolean(raw), let num = raw as? NSNumber {
            return num.boolValue
        }
        if let i = raw as? Int {
            // CX1E-EU / Zeekr OS 2.2: 1 = open, 0 or 2 = closed
            if i == 1 { return true }
            if i == 0 || i == 2 { return false }
            return nil
        }
        if let s = raw as? String {
            switch s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "1", "open", "opened", "true":
                return true
            case "0", "2", "closed", "close", "false":
                return false
            default:
                return nil
            }
        }
        return nil
    }

    private static func parseCurtainOpenStatusClosed(_ raw: Any?) -> Bool? {
        if let code = parseInt(raw) {
            // CX1E-EU / Zeekr OS 2.2: 1 = closed, 2 = open
            if code == 1 { return true }
            if code == 2 { return false }
            return nil
        }
        if let s = raw as? String {
            switch s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "closed", "close":
                return true
            case "open", "opened":
                return false
            default:
                return nil
            }
        }
        return nil
    }

    private static let activeChargingStateCodes: Set<Int> = [2, 15, 24, 25, 28, 30]
    private static let connectedChargerStateCodes: Set<Int> = [2, 4, 5, 6, 15, 24, 25, 26, 28, 30]

    private static func parseChargerActive(_ raw: Any) -> Bool? {
        if raw is NSNull { return nil }
        if isJSONBoolean(raw), let num = raw as? NSNumber {
            return num.boolValue
        }
        if let i = raw as? Int {
            // CX1E-EU / Zeekr OS 2.2: 2/15/24/25/28/30 = actively charging, 0/3/4/5/6/26 = idle / not charging
            if Self.activeChargingStateCodes.contains(i) { return true }
            if i == 0 || i == 3 || i == 4 || i == 5 || i == 6 || i == 26 { return false }
            return nil
        }
        if let s = raw as? String {
            let lower = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let i = Int(lower) {
                if Self.activeChargingStateCodes.contains(i) { return true }
                if i == 0 || i == 3 || i == 4 || i == 5 || i == 6 || i == 26 { return false }
                return nil
            }
            if lower.contains("charging") && !lower.contains("not") {
                return true
            }
            if lower.contains("idle") || lower.contains("unplug") || lower.contains("stop") || lower.contains("complete") {
                return false
            }
        }
        return nil
    }

    private static func parseSeatComfort(heatStatus: Any?, ventDetail: Any?) -> SeatComfortState? {
        let heat = parseInt(heatStatus)
        let vent = parseInt(ventDetail)
        guard heat != nil || vent != nil else { return nil }

        if let heat {
            switch heat {
            case 1: return .heating1
            case 2: return .heating2
            case 3: return .heating3
            default: break
            }
        }
        if let vent {
            switch vent {
            case 1: return .ventilation1
            case 2: return .ventilation2
            case 3: return .ventilation3
            default: break
            }
        }
        return .off
    }

    private static func parseChargeMode(from raw: Any, evDict: [String: Any]) -> ChargeMode? {
        if let power = firstDouble(in: evDict, keys: ["chargePower", "chargingPower", "dcChargePower"]), power > 25 {
            return .dc420kW
        }
        if let dcVoltage = parseDouble(evDict["dcChargePileUAct"]), dcVoltage > 450 {
            return .dc420kW
        }
        if !isJSONBoolean(raw), let i = raw as? Int, i == 15 {
            return .dc420kW
        }
        if let s = raw as? String {
            let lower = s.lowercased()
            if lower.contains("dc") || lower.contains("fast") || lower == "15" {
                return .dc420kW
            }
            if lower.contains("ac") {
                return .ac22kW
            }
        }
        return nil
    }

    private static func firstTireBar(in dict: [String: Any], keys: [String]) -> Double? {
        guard let rawValue = firstDouble(in: dict, keys: keys), rawValue > 0 else {
            return nil
        }
        if rawValue > 20.0 {
            // kPa -> bar (e.g. "248" -> 2.48 bar)
            return rawValue.rounded() / 100.0
        }
        // Already in bar (e.g. 2.7)
        if rawValue >= 0.5 && rawValue <= 6.0 {
            return (rawValue * 100.0).rounded() / 100.0
        }
        return nil
    }

    public static func parseVehicleList(from data: Data) throws -> [DiscoveredVehicle] {
        let jsonObject: Any
        do {
            jsonObject = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw ZeekrAPIError.decodingFailed(error.localizedDescription)
        }

        if let root = jsonObject as? [String: Any] {
            if let envelopeStatus = inspectEnvelopeStatus(from: root), !isEnvelopeAccepted(envelopeStatus) {
                throw makeRejectionError(code: envelopeStatus.code ?? "ERROR", message: envelopeStatus.message)
            }

            let rawItems: [[String: Any]]
            if let list = root["data"] as? [[String: Any]] {
                rawItems = list
            } else if let dataDict = root["data"] as? [String: Any] {
                if let vehicles = dataDict["vehicles"] as? [[String: Any]] {
                    rawItems = vehicles
                } else if let vehicleList = dataDict["vehicleList"] as? [[String: Any]] {
                    rawItems = vehicleList
                } else if let list = dataDict["list"] as? [[String: Any]] {
                    rawItems = list
                } else if dataDict["vin"] != nil || dataDict["vehicleVin"] != nil {
                    rawItems = [dataDict]
                } else {
                    rawItems = []
                }
            } else if let vehicles = root["vehicles"] as? [[String: Any]] {
                rawItems = vehicles
            } else if root["vin"] != nil || root["vehicleVin"] != nil {
                rawItems = [root]
            } else {
                throw ZeekrAPIError.decodingFailed("Unexpected vehicle list payload structure")
            }

            return rawItems.compactMap(parseDiscoveredVehicle(from:))
        }

        if let topLevelArray = jsonObject as? [[String: Any]] {
            return topLevelArray.compactMap(parseDiscoveredVehicle(from:))
        }

        throw ZeekrAPIError.decodingFailed("Expected JSON object or array for vehicle list")
    }

    private static func parseDiscoveredVehicle(from dict: [String: Any]) -> DiscoveredVehicle? {
        guard let vin = firstString(in: dict, keys: ["vin", "vehicleVin", "VIN"]) else {
            return nil
        }

        let explicitModelName = firstString(in: dict, keys: ["modelName", "vehicleModelName", "model", "vehicleName", "name", "nickName"])
        let appModelCode = firstString(in: dict, keys: ["appModelCode", "appInnerCode"])
        let modelName: String
        if let explicitModelName {
            modelName = explicitModelName
        } else if let appModelCode {
            if appModelCode.uppercased().hasPrefix("CX1E") {
                modelName = "Zeekr 7X (\(appModelCode))"
            } else {
                modelName = "Zeekr (\(appModelCode))"
            }
        } else {
            modelName = "Zeekr 7X"
        }

        let plateNumber = firstString(in: dict, keys: ["plateNumber", "plateNo", "licensePlate", "plate"])
        let series = firstString(in: dict, keys: ["series", "vehicleSeries", "seriesName", "appModelCode", "appInnerCode"])
        let osVersion = firstString(in: dict, keys: ["displayOSVersion", "osVersion", "softwareVersion"])

        return DiscoveredVehicle(
            vin: vin,
            modelName: modelName,
            plateNumber: plateNumber,
            series: series,
            osVersion: osVersion
        )
    }

    private func encodeJSON<T: Encodable>(_ value: T) throws -> Data {
        do {
            return try jsonEncoder.encode(value)
        } catch {
            throw ZeekrAPIError.decodingFailed("Encoding error: \(error.localizedDescription)")
        }
    }

    private static func decodeJWTPayload(from token: String) -> [String: Any]? {
        let stripped = token.hasPrefix("Bearer ")
            ? String(token.dropFirst("Bearer ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            : token.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = stripped.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var base64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: base64),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return nil
        }
        return json
    }

    private static func extractJWTUserId(from token: String) -> String? {
        guard let json = decodeJWTPayload(from: token) else { return nil }
        return firstStringOrIntString(in: json, keys: ["userId", "user_id", "uid"])
    }

    private static func extractJWTExpiration(from token: String) -> Date? {
        guard let json = decodeJWTPayload(from: token),
              let exp = parseDouble(json["exp"]),
              exp > 1_000_000_000
        else {
            return nil
        }
        return Date(timeIntervalSince1970: exp)
    }

    private static func isSuccessTSPCode(_ code: String) -> Bool {
        code == "000000" || code == "0" || code == "200" || code == "1000"
    }

    private func isSuccessTSPCode(_ code: String) -> Bool {
        Self.isSuccessTSPCode(code)
    }

    private static func makeRejectionError(code: String, message: String?) -> ZeekrAPIError {
        if code == "079025" {
            let reason: String
            if let message, !message.isEmpty {
                reason = "\(signatureFailure079025Guidance) (\(message))"
            } else {
                reason = signatureFailure079025Guidance
            }
            return ZeekrAPIError.commandRejected(code: code, reason: reason)
        }
        return ZeekrAPIError.commandRejected(
            code: code,
            reason: message ?? "Unknown EU TSP rejection"
        )
    }

    private func makeRejectionError(code: String, message: String?) -> ZeekrAPIError {
        Self.makeRejectionError(code: code, message: message)
    }
}

// MARK: - Live EU TSP Wire DTOs

private struct CheckUserV2RequestDTO: Encodable {
    let checkType: String
    let email: String
}

private struct LoginByEmailEncryptRequestDTO: Encodable {
    let code: String
    let codeId: String
    let email: String
    let password: String
}

private struct TSPCodeLoginRequestDTO: Encodable {
    let identifier: String
    let identityType: Int
    let loginDeviceId: String
    let loginDeviceJgId: String
    let loginDeviceType: Int
    let loginPhoneBrand: String
    let loginPhoneModel: String
    let loginSystem: String
}

private struct RefreshTokenRequestDTO: Encodable {
    let refreshToken: String
}

private struct RemoteControlRequestDTO: Encodable {
    let command: String
    let serviceId: String
    let setting: ZeekrCommandSetting
}

private struct EcarxControlRequestDTO: Encodable {
    let command: String
    let creator: String
    let operationScheduling: [String: String]
    let serviceId: String
    let serviceParameters: [ZeekrServiceParameter]
    let timestamp: String
    let userId: String
}

private struct AppHeartbeatRequestDTO: Encodable {
    let deviceId: String
    let deviceType: Int
    let hbType: Int
    let ts: Int64
}

private struct SetChargingPlanRequestDTO: Encodable {
    let bcCycleActive: Bool
    let bcTempActive: Bool
    let command: String
    let endTime: String?
    let scheduledTime: String
    let startTime: String?
    let target: String
    let timerId: String
}

private struct SetTravelPlanRequestDTO: Encodable {
    let ac: String
    let btActive: Bool
    let btTempActive: Bool
    let bw: String
    let bwl: String
    let command: String
    let scheduleList: [[String: String]]
    let scheduledTime: String
    let timerId: String
}

// MARK: - Stateful Mock Simulator Client

/// Stateful Zeekr 7X Privilege AWD (EU) simulator for SwiftUI previews, interactive demos,
/// and deterministic unit tests.
public actor MockZeekrAPIClient: ZeekrAPIClientProtocol {
    private var state: VehicleState
    private var session: ZeekrSession?
    public let simulatedLatencyNanoseconds: UInt64

    public init(
        initialState: VehicleState = .defaultMock,
        simulatedLatencyNanoseconds: UInt64 = 80_000_000
    ) {
        self.state = initialState
        self.simulatedLatencyNanoseconds = simulatedLatencyNanoseconds
    }

    public func currentState() -> VehicleState {
        state
    }

    public func reset(to newState: VehicleState = .defaultMock) {
        state = newState
    }

    public func authenticate(credentials: ZeekrCredentials) async throws -> ZeekrSession {
        try await simulateLatency()
        let created = ZeekrSession(
            accessToken: "mock-eu-access-\(UUID().uuidString.lowercased())",
            refreshToken: "mock-eu-refresh-\(UUID().uuidString.lowercased())",
            userId: "mock-zeekr-eu-\(credentials.countryCode.lowercased())",
            expiresAt: Date().addingTimeInterval(3600)
        )
        session = created
        return created
    }

    public func refreshSession(_ session: ZeekrSession) async throws -> ZeekrSession {
        try await simulateLatency()
        let refreshed = ZeekrSession(
            accessToken: "mock-eu-access-\(UUID().uuidString.lowercased())",
            refreshToken: "mock-eu-refresh-\(UUID().uuidString.lowercased())",
            userId: session.userId,
            expiresAt: Date().addingTimeInterval(3600)
        )
        self.session = refreshed
        return refreshed
    }

    public func fetchVehicleList() async throws -> [DiscoveredVehicle] {
        try await simulateLatency()
        return [
            DiscoveredVehicle(
                vin: "LVYZEEKR7X26EU001",
                modelName: "2026 Zeekr 7X Privilege AWD",
                plateNumber: "ZKR 77X",
                series: "7X"
            )
        ]
    }

    public func fetchVehicleStatus(vin: String) async throws -> VehicleState {
        try await simulateLatency()
        return state
    }

    public func sendCommand(
        _ command: VehicleCommand,
        vin: String
    ) async throws -> (state: VehicleState, receipt: CommandReceipt) {
        try await simulateLatency()

        let toastMessage: String

        switch command {
        case .setLocked(let locked):
            state.isLocked = locked
            state.hasConfirmedLockStatus = true
            toastMessage = locked ? "Zeekr 7X Locked" : "Zeekr 7X Unlocked"

        case .setClimate(let active):
            state.isClimateActive = active
            toastMessage = active ? "Climate Preconditioning Active" : "Climate Off"

        case .setTargetTemperature(let celsius):
            let clamped = min(28.0, max(16.0, (celsius * 10).rounded() / 10))
            let formatted = String(format: "%.1f", clamped)
            state.isClimateActive = true
            state.driverTempC = clamped
            state.passengerTempC = clamped
            state.rearTempC = clamped
            toastMessage = "Cabin Target \(formatted)°C"

        case .setSeatComfort(let zone, let comfortState):
            state.setSeatComfort(comfortState, for: zone)
            toastMessage = "\(zone.displayName): \(comfortState.displayLabel)"

        case .setSteeringWheelHeat(let level):
            let clamped = min(3, max(0, level))
            state.steeringWheelHeatLevel = clamped
            toastMessage = clamped > 0
                ? "Steering Wheel Heat · Level \(clamped)"
                : "Steering Wheel Heater Off"

        case .setDefrost(let active):
            state.isDefrostActive = active
            toastMessage = active ? "Front & Mirror Defrost Active" : "Front & Mirror Defrost Off"

        case .setPanoramicSunshade(let closed):
            state.isPanoramicSunshadeClosed = closed
            toastMessage = closed ? "Panoramic Sunshade Closed" : "Panoramic Sunshade Opened"

        case .setFrunk(let open):
            state.isFrunkOpen = open
            toastMessage = open ? "42 L Frunk Unlatched" : "Frunk Closed"

        case .setTailgate(let open):
            state.isTailgateOpen = open
            toastMessage = open ? "539 L Power Tailgate Opening" : "Tailgate Closing"

        case .setChargePort(let open):
            state.isChargePortOpen = open
            toastMessage = open ? "Charge Port Opened" : "Charge Port Closed"

        case .setCharging(let active):
            state.isCharging = active
            if active {
                state.isPluggedIn = true
                state.isChargePortOpen = true
                state.reportedChargePowerKW = state.chargeMode == .dc420kW ? 362.0 : 11.0
                state.reportedChargeVoltageV = state.chargeMode == .dc420kW ? 812.0 : 400.0
                state.reportedMinutesToFull = nil
                toastMessage = "Charging Started"
            } else {
                state.reportedChargePowerKW = nil
                state.reportedChargeVoltageV = nil
                state.reportedMinutesToFull = nil
                toastMessage = "Charging Stopped"
            }

        case .setChargeLimit(let percent):
            let clamped = min(100, max(50, percent))
            state.chargeLimitPercent = clamped
            toastMessage = "Charge Limit Set to \(clamped)%"

        case .setChargingPlan(let plan):
            state.chargingPlan = plan
            toastMessage = plan.isEnabled
                ? "Scheduled Charging: \(plan.windowSummary)"
                : "Scheduled Charging Off"

        case .setTravelPlan(let plan):
            state.travelPlan = plan
            toastMessage = plan.isEnabled
                ? "Scheduled Trip: \(plan.dayLabel) \(plan.departureTime)"
                : "Scheduled Trip Off"

        case .setWindowsVented(let vented):
            state.isWindowsVented = vented
            toastMessage = vented ? "Windows Vented 15%" : "All Windows Closed"

        case .flashMatrixLEDs:
            toastMessage = "EU Matrix LED Welcome Sequence"

        case .setSentry(let armed):
            state.isSentryArmed = armed
            toastMessage = armed ? "Sentry Mode Armed · 360° Active" : "Sentry Mode Disarmed"

        case .setBatteryPreconditioning(let active):
            state.isBatteryPreconditioningActive = active
            toastMessage = active ? "Battery Preconditioning On" : "Battery Preconditioning Off"
        }

        let receipt = CommandReceipt(message: toastMessage)
        return (state: state, receipt: receipt)
    }

    private func simulateLatency() async throws {
        guard simulatedLatencyNanoseconds > 0 else { return }
        try await Task.sleep(nanoseconds: simulatedLatencyNanoseconds)
    }
}
