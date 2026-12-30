import CommonCrypto
import CryptoKit
import Foundation
import Security

// MARK: - Cryptography Helpers

/// Native cryptographic helpers (CryptoKit, Security, CommonCrypto) for EU TSP request signing,
/// RSA password encryption, and AES-128-CBC VIN header encryption.
public enum ZeekrCrypto {
    /// Minimum RSA modulus size (bits) accepted for password encryption.
    /// Zeekr EU Cloud issues a 1024-bit RSA password public key, so keys below 1024 bits are rejected.
    public static let minimumRSABitLength = 1024

    /// Encrypts `password` using RSA PKCS#1 v1.5 with an X.509 SPKI or PKCS#1 public key
    /// provided in PEM or raw Base64 DER format, returning a Base64 ciphertext string.
    /// Rejects keys smaller than `minimumRSABitLength` (1024 bits).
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
            !keyData.isEmpty,
            let secKey = createRSAPublicSecKey(from: keyData),
            SecKeyGetBlockSize(secKey) * 8 >= minimumRSABitLength
        else {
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
        guard spki.first == 0x30 else { return nil }
        let rsaOIDAndNull: [UInt8] = [
            0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01,
            0x05, 0x00
        ]
        guard let oidRange = spki.range(of: Data(rsaOIDAndNull)) else {
            return nil
        }

        var index = oidRange.upperBound
        guard index < spki.endIndex, spki[index] == 0x03 else { return nil }
        index += 1
        guard index < spki.endIndex else { return nil }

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

        if trimmed.count == kCCKeySizeAES128 * 2, let hexData = decodeHex(trimmed), hexData.count == kCCKeySizeAES128 {
            return hexData
        }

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
    case ecarxTelematicsControl(vin: String, serviceId: String)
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
             .ecarxTelematicsControl,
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
        case .ecarxTelematicsControl:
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
        case .ecarxTelematicsControl(let vin, _):
            let trimmed = vin.trimmingCharacters(in: .whitespacesAndNewlines)
            return "/remote-control/vehicle/telematics/\(trimmed)"
        case .appHeartbeat:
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
             .ecarxTelematicsControl,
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
             .ecarxTelematicsControl,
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
             .ecarxTelematicsControl(let vin, _),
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

    public var vin: String? { vinForHeader }
}

// MARK: - VIN Validation

public enum ZeekrVINValidator {
    /// Strict 17-character ASCII alphanumeric VIN validation (rejects Unicode letters/digits,
    /// whitespace, slashes, and control characters).
    public static func isValid(_ vin: String) -> Bool {
        let trimmed = vin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 17 else { return false }
        return trimmed.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 0x30 && v <= 0x39)
                || (v >= 0x41 && v <= 0x5A)
                || (v >= 0x61 && v <= 0x7A)
        }
    }
}

// MARK: - Host 1 & Host 2 Request Signer

/// Computes deterministic HMAC-SHA256 headers for Zeekr EU TSP Host 1 and Host 2 requests.
public enum ZeekrRequestSigner {
    /// Thread-safe RFC 1123 GMT timestamp formatter (no shared mutable `DateFormatter` singleton).
    public static func rfc1123GMTString(from date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter.string(from: date)
    }

    /// Applies Host 1 (`gateway-pub-azure.zeekr.eu`) default headers and HMAC-SHA256 signing headers.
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
            resolvedDate = rfc1123GMTString(from: Date())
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

    /// Applies Host 2 (`eu-snc-tsp-api-gw.zeekrlife.com`) Vehicle API Gateway headers and `X-SIGNATURE`.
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
