import Foundation

// MARK: - Diagnostics Model & Redactor

/// Structured diagnostic record emitted for every live EU TSP HTTP request/response cycle.
/// Sensitive headers, auth payloads, device IDs, VINs, and coordinates are redacted.
public struct APIDiagnosticEntry: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let method: String
    public let path: String
    public let statusCode: Int?
    public let durationMs: Int
    public let isSuccess: Bool
    public let tspCode: String?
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
        tspCode: String? = nil,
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
        self.tspCode = tspCode
        self.summary = summary
        self.responsePreview = responsePreview
    }
}

public enum ZeekrDiagnosticRedactor {
    private static let redactedFieldKeys: Set<String> = [
        "accesstoken", "refreshtoken", "access_token", "refresh_token",
        "tokenvalue", "usertoken", "authtoken", "bearertoken", "authcode",
        "token", "jwt", "tspcode", "tsp_code", "password", "authorization",
        "secret", "prodsecret", "hmacsecretkey", "vinkey", "viniv",
        "vin", "vehiclevin", "x-vin", "vincode", "encryptedvin",
        "email", "useremail", "loginemail", "username",
        "platenumber", "plateno", "licenseplate",
        "latitude", "longitude", "lat", "lon", "lng", "gpslat", "gpslon", "altitude",
        "identifier", "deviceid", "device_id", "logindeviceid", "logindevicejgid",
        "loginid", "login_id", "userid", "user_id", "uid", "openid", "open_id", "accountid", "account_id",
        "phone", "mobile", "iccid", "imei", "imsi", "nickname", "address",
        "sessionkey", "ticket", "cookie", "set-cookie"
    ]

    private static let redactedSubstrings: [String] = [
        "token", "secret", "password", "deviceid", "device_id", "userid", "user_id",
        "loginid", "login_id", "openid", "open_id", "accountid", "account_id",
        "email", "username", "vin",
        "phone", "mobile", "iccid", "imei", "imsi",
        "session", "ticket", "cookie", "coord", "gpslat", "gpslon", "address",
        "plate"
    ]

    private static let emailRegex = try? NSRegularExpression(
        pattern: #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#
    )
    private static let vinCandidateRegex = try? NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9])[A-Za-z0-9]{17}(?![A-Za-z0-9])"#
    )
    private static let longTokenRegex = try? NSRegularExpression(
        pattern: #"[A-Za-z0-9+/=._\-]{40,}"#
    )

    public static func isAuthDiagnosticContext(contextLabel: String?, url: URL?) -> Bool {
        if let contextLabel {
            let lower = contextLabel.lowercased()
            if lower.contains("auth") || lower.contains("session") {
                return true
            }
        }
        let path = (url?.path ?? "").lowercased()
        return path.contains("/auth/")
            || path.contains("tspcode")
            || path.contains("checkuser")
            || path.contains("login")
    }

    public static func formattedDiagnosticPath(for url: URL?) -> String {
        guard let url else { return "/" }
        let host = url.host ?? ""
        let rawPath = url.path.isEmpty ? "/" : url.path
        let scrubbedSegments = rawPath.split(separator: "/", omittingEmptySubsequences: false).map { segment -> String in
            let s = String(segment)
            return ZeekrVINValidator.isValid(s) ? "<vin>" : s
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

    private static let authSafeDataKeys: Set<String> = [
        "status", "success", "msg", "message"
    ]

    public static func sanitizedResponsePreview(from data: Data, isAuthEndpoint: Bool = false) -> String {
        guard !data.isEmpty else { return "" }
        guard let raw = String(data: data, encoding: .utf8) else {
            return isAuthEndpoint ? "<redacted auth payload>" : "<binary \(data.count) bytes>"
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

        let redacted = redactJSONValue(jsonObject, currentKey: nil, insideAuthData: false, isAuthEndpoint: isAuthEndpoint)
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

    /// Sanitizes free-form upstream messages/errors so emails, VINs, or long tokens do not leak into summaries.
    public static func sanitizeSummaryMessage(_ raw: String, maxLength: Int = 180) -> String {
        var text = raw
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }

        if let regex = emailRegex {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "<email>")
        }
        if let regex = vinCandidateRegex {
            let matches = regex.matches(in: text, options: [], range: NSRange(text.startIndex..<text.endIndex, in: text)).reversed()
            for match in matches {
                guard let swiftRange = Range(match.range, in: text) else { continue }
                let candidate = String(text[swiftRange])
                let hasLetter = candidate.unicodeScalars.contains { ($0.value >= 0x41 && $0.value <= 0x5A) || ($0.value >= 0x61 && $0.value <= 0x7A) }
                let hasDigit = candidate.unicodeScalars.contains { $0.value >= 0x30 && $0.value <= 0x39 }
                if hasLetter && hasDigit {
                    text.replaceSubrange(swiftRange, with: "<vin>")
                }
            }
        }
        if let regex = longTokenRegex {
            let matches = regex.matches(in: text, options: [], range: NSRange(text.startIndex..<text.endIndex, in: text)).reversed()
            for match in matches {
                guard let swiftRange = Range(match.range, in: text) else { continue }
                let candidate = String(text[swiftRange])
                // Preserve plain URL paths (leading `/` without Base64 padding/plus).
                if candidate.hasPrefix("/") && !candidate.contains("=") && !candidate.contains("+") {
                    continue
                }
                text.replaceSubrange(swiftRange, with: "<redacted>")
            }
        }

        return String(text.prefix(maxLength))
    }

    public static func batteryPreheatDiagnosticSuffix(from data: Data) -> String? {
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
            if let str = value as? String { return str }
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

    private static func shouldRedact(key: String) -> Bool {
        let lower = key.lowercased()
        if redactedFieldKeys.contains(lower) {
            return true
        }
        return redactedSubstrings.contains { lower.contains($0) }
    }

    private static let freeFormMessageKeys: Set<String> = [
        "msg", "message", "error", "detail"
    ]

    private static func redactJSONValue(
        _ value: Any,
        currentKey: String?,
        insideAuthData: Bool,
        isAuthEndpoint: Bool
    ) -> Any {
        if let dict = value as? [String: Any] {
            var copy: [String: Any] = [:]
            copy.reserveCapacity(dict.count)
            for (key, nested) in dict {
                let lower = key.lowercased()
                if isAuthEndpoint && lower == "data" && nested is String {
                    copy[key] = "<redacted>"
                } else if insideAuthData {
                    if authSafeDataKeys.contains(lower) {
                        if let text = nested as? String {
                            copy[key] = freeFormMessageKeys.contains(lower) ? sanitizeSummaryMessage(text) : text
                        } else if nested is NSNumber || nested is Bool || nested is NSNull {
                            copy[key] = nested
                        } else {
                            copy[key] = "<redacted>"
                        }
                    } else {
                        copy[key] = "<redacted>"
                    }
                } else if shouldRedact(key: lower) {
                    copy[key] = "<redacted>"
                } else if freeFormMessageKeys.contains(lower), let text = nested as? String {
                    copy[key] = sanitizeSummaryMessage(text)
                } else if isAuthEndpoint && lower == "data" {
                    copy[key] = redactJSONValue(nested, currentKey: lower, insideAuthData: true, isAuthEndpoint: true)
                } else {
                    copy[key] = redactJSONValue(nested, currentKey: lower, insideAuthData: false, isAuthEndpoint: isAuthEndpoint)
                }
            }
            return copy
        }
        if let array = value as? [Any] {
            if insideAuthData {
                return "<redacted>"
            }
            return array.map {
                redactJSONValue($0, currentKey: currentKey, insideAuthData: insideAuthData, isAuthEndpoint: isAuthEndpoint)
            }
        }
        if insideAuthData {
            return "<redacted>"
        }
        return value
    }
}
