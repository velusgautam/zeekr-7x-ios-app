import CryptoKit
import Foundation

/// Protected local storage for sensitive non-credential app data (trusted zones, parked
/// lock episodes, and future departure schedules).
///
/// For `UserDefaults.standard`, payloads are stored in `Application Support/Zeekr7XProtected/`
/// with `completeFileProtectionUntilFirstUserAuthentication` and excluded from iCloud/local backups.
/// Legacy `UserDefaults.standard` entries are migrated once and removed after a verified write.
///
/// When callers supply an isolated non-standard `UserDefaults` suite (e.g. unit tests),
/// reads and writes route directly to that suite to preserve deterministic test isolation.
public enum ProtectedLocalStore {
    private static let lock = NSRecursiveLock()
    private static let directoryName = "Zeekr7XProtected"

    // Accessed only while holding `lock`. Allows unit tests to exercise the `.standard`
    // file-backed path inside an isolated temporary directory without touching app data.
    internal nonisolated(unsafe) static var baseDirectoryOverride: URL?

    /// Returns a deterministic SHA-256 hex digest for a normalized VIN so raw VINs
    /// are never stored as plaintext dictionary keys on disk.
    public static func hashedVINKey(for vin: String) -> String {
        let normalized = vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalized.isEmpty else { return "" }
        let digest = SHA256.hash(data: Data(normalized.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Reads raw JSON data for `key`. Uses the backup-excluded protected file store for `.standard`.
    public static func loadData(forKey key: String, defaults: UserDefaults = .standard) -> Data? {
        if defaults !== UserDefaults.standard {
            return defaults.data(forKey: key)
        }

        return lock.withLock {
            if let fileURL = fileURL(forKey: key),
               FileManager.default.fileExists(atPath: fileURL.path),
               let data = try? Data(contentsOf: fileURL) {
                return data
            }

            // One-time transparent migration from legacy UserDefaults.standard storage.
            guard let legacyData = defaults.data(forKey: key) else {
                return nil
            }
            if writeProtectedFile(legacyData, forKey: key) {
                defaults.removeObject(forKey: key)
            }
            return legacyData
        }
    }

    /// Persists raw JSON data for `key`. Uses the backup-excluded protected file store for `.standard`.
    @discardableResult
    public static func saveData(_ data: Data, forKey key: String, defaults: UserDefaults = .standard) -> Bool {
        if defaults !== UserDefaults.standard {
            defaults.set(data, forKey: key)
            return true
        }

        return lock.withLock {
            let saved = writeProtectedFile(data, forKey: key)
            if saved {
                defaults.removeObject(forKey: key)
            }
            return saved
        }
    }

    /// Removes stored data for `key` from both the protected store and legacy `UserDefaults`.
    public static func removeData(forKey key: String, defaults: UserDefaults = .standard) {
        if defaults !== UserDefaults.standard {
            defaults.removeObject(forKey: key)
            return
        }

        lock.withLock {
            if let fileURL = fileURL(forKey: key),
               FileManager.default.fileExists(atPath: fileURL.path) {
                try? FileManager.default.removeItem(at: fileURL)
            }
            defaults.removeObject(forKey: key)
        }
    }

    /// Runs an atomic read-modify-write closure protected by a recursive lock so callers
    /// (e.g. App Intent + foreground app, or `SentryLockEpisode.load` / `save`) may safely
    /// invoke `loadData`, `saveData`, and `removeData` while holding `withLock`.
    public static func withLock<T>(_ operation: () throws -> T) rethrows -> T {
        try lock.withLock(operation)
    }

    private static func resolvedBaseDirectory() -> URL? {
        if let override = baseDirectoryOverride {
            return override
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
    }

    private static func fileURL(forKey key: String) -> URL? {
        guard let baseURL = resolvedBaseDirectory() else {
            return nil
        }
        let sanitized = key.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "..", with: "_")
        return baseURL
            .appendingPathComponent(directoryName, isDirectory: true)
            .appendingPathComponent("\(sanitized).json", isDirectory: false)
    }

    private static func ensureProtectedDirectory() -> URL? {
        guard let baseURL = resolvedBaseDirectory() else {
            return nil
        }
        var dirURL = baseURL.appendingPathComponent(directoryName, isDirectory: true)
        do {
            #if os(iOS)
            let attributes: [FileAttributeKey: Any]? = [
                .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
            ]
            #else
            let attributes: [FileAttributeKey: Any]? = nil
            #endif
            try FileManager.default.createDirectory(
                at: dirURL,
                withIntermediateDirectories: true,
                attributes: attributes
            )
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try dirURL.setResourceValues(values)
            return dirURL
        } catch {
            return nil
        }
    }

    private static func writeProtectedFile(_ data: Data, forKey key: String) -> Bool {
        guard ensureProtectedDirectory() != nil,
              var targetURL = fileURL(forKey: key) else {
            return false
        }
        do {
            #if os(iOS)
            try data.write(to: targetURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try data.write(to: targetURL, options: [.atomic])
            #endif
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? targetURL.setResourceValues(values)
            return true
        } catch {
            return false
        }
    }
}
