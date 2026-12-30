import CommonCrypto
import Security
import XCTest
@testable import Zeekr7X

final class ZeekrSecurityAndKeychainTests: XCTestCase {

    // MARK: - H-01 Host Allowlist & Strict HTTPS Resolution

    func testHostAllowlistPermitsZeekrEUDomainsAndRejectsUntrustedHosts() {
        XCTAssertEqual(
            ZeekrConnectionProfile.resolveHTTPSURL(from: "eu-snc-tsp-api-gw.zeekrlife.com")?.absoluteString,
            "https://eu-snc-tsp-api-gw.zeekrlife.com"
        )
        XCTAssertEqual(
            ZeekrConnectionProfile.resolveHTTPSURL(from: "https://gateway-pub-azure.zeekr.eu/")?.absoluteString,
            "https://gateway-pub-azure.zeekr.eu"
        )
        XCTAssertEqual(
            ZeekrConnectionProfile.resolveHTTPSURL(from: "sub.zeekr.eu")?.absoluteString,
            "https://sub.zeekr.eu"
        )

        let rejected = [
            "",
            "http://gateway-pub-azure.zeekr.eu",
            "https://evil.com",
            "evil.zeekr.eu.attacker.com",
            "localhost",
            "127.0.0.1",
            "gateway-pub-azure.zeekr.eu:8443",
            "user:pass@gateway-pub-azure.zeekr.eu",
            "gateway-pub-azure.zeekr.eu/path",
            "gateway-pub-azure.zeekr.eu?q=1",
            "gateway-pub-azure.zeekr.eu#frag",
            "ftp://gateway-pub-azure.zeekr.eu"
        ]
        for host in rejected {
            XCTAssertNil(ZeekrConnectionProfile.resolveHTTPSURL(from: host), "Expected rejection for: \(host)")
        }
    }

    // MARK: - M-03 Fail-Closed Prod Secret, VIN Encryption & ASCII VIN Validation

    func testBuildSignedRequestFailsClosedWhenProdSecretOrVINKeysAreMissing() async throws {
        let session = ZeekrSession(
            accessToken: "tok",
            refreshToken: "ref",
            userId: "u",
            expiresAt: Date().addingTimeInterval(3600)
        )
        let missingProdSecret = ZeekrSigningSecrets(
            appId: "app",
            hmacAccessKey: "ak",
            hmacSecretKey: "sk",
            prodSecret: "",
            vinKey: "0123456789ABCDEF",
            vinIV: "FEDCBA9876543210"
        )
        let clientNoProd = ZeekrEUTSPClient(secrets: missingProdSecret, session: session, isLiveNetworkEnabled: false)
        do {
            _ = try await clientNoProd.buildSignedRequest(endpoint: .vehicleStatus(vin: "L6T79T2E5SN123456"))
            XCTFail("Expected missingSigningSecrets when prodSecret is empty")
        } catch let error as ZeekrAPIError {
            XCTAssertEqual(error, .missingSigningSecrets)
        }

        let missingVINKey = ZeekrSigningSecrets(
            appId: "app",
            hmacAccessKey: "ak",
            hmacSecretKey: "sk",
            prodSecret: "ps",
            vinKey: "",
            vinIV: ""
        )
        let clientNoVINKey = ZeekrEUTSPClient(secrets: missingVINKey, session: session, isLiveNetworkEnabled: false)
        do {
            _ = try await clientNoVINKey.buildSignedRequest(endpoint: .vehicleStatus(vin: "L6T79T2E5SN123456"))
            XCTFail("Expected vinEncryptionFailed when vinKey/vinIV are empty")
        } catch let error as ZeekrAPIError {
            XCTAssertEqual(error, .vinEncryptionFailed)
        }
    }

    func testASCIIVINValidatorRejectsUnicodeAndInvalidLengths() {
        XCTAssertTrue(ZeekrVINValidator.isValid("L6T79T2E5SN123456"))
        XCTAssertTrue(ZeekrVINValidator.isValid("LVYZEEKR7X26EU001"))
        XCTAssertFalse(ZeekrVINValidator.isValid("SHORTVIN"))
        XCTAssertFalse(ZeekrVINValidator.isValid("L6T79T2E5SN12345Å")) // non-ASCII letter
        XCTAssertFalse(ZeekrVINValidator.isValid("L6T79T2E5SN12345/"))
        XCTAssertFalse(ZeekrVINValidator.isValid("L6T79T2E5SN12345 "))
    }

    // MARK: - Crypto Round-Trip Verification

    func testRSAPasswordEncryptionRoundTripAndMinimumKeySize() throws {
        // Generate 2048-bit keypair and verify ciphertext decrypts back to original password.
        let attrs2048: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048
        ]
        var err: Unmanaged<CFError>?
        let priv2048 = try XCTUnwrap(SecKeyCreateRandomKey(attrs2048 as CFDictionary, &err))
        let pub2048 = try XCTUnwrap(SecKeyCopyPublicKey(priv2048))
        let pubData2048 = try XCTUnwrap(SecKeyCopyExternalRepresentation(pub2048, &err) as Data?)
        let b64Pub2048 = pubData2048.base64EncodedString()

        let secret = "S3cr3t!Pass"
        let encryptedB64 = try XCTUnwrap(ZeekrCrypto.encryptPasswordRSA(secret, publicKeyPEMOrBase64: b64Pub2048))
        let encryptedData = try XCTUnwrap(Data(base64Encoded: encryptedB64))
        let decrypted = try XCTUnwrap(SecKeyCreateDecryptedData(priv2048, .rsaEncryptionPKCS1, encryptedData as CFData, &err) as Data?)
        XCTAssertEqual(String(data: decrypted, encoding: .utf8), secret)

        // Generate 1024-bit keypair (matching Zeekr EU Cloud's server-issued key) and verify round-trip.
        let attrs1024: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 1024
        ]
        let priv1024 = try XCTUnwrap(SecKeyCreateRandomKey(attrs1024 as CFDictionary, &err))
        let pub1024 = try XCTUnwrap(SecKeyCopyPublicKey(priv1024))
        let pubData1024 = try XCTUnwrap(SecKeyCopyExternalRepresentation(pub1024, &err) as Data?)
        let encrypted1024B64 = try XCTUnwrap(ZeekrCrypto.encryptPasswordRSA(secret, publicKeyPEMOrBase64: pubData1024.base64EncodedString()))
        let encrypted1024Data = try XCTUnwrap(Data(base64Encoded: encrypted1024B64))
        let decrypted1024 = try XCTUnwrap(SecKeyCreateDecryptedData(priv1024, .rsaEncryptionPKCS1, encrypted1024Data as CFData, &err) as Data?)
        XCTAssertEqual(String(data: decrypted1024, encoding: .utf8), secret)

        // Generate 512-bit keypair and verify rejection.
        let attrs512: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 512
        ]
        if let priv512 = SecKeyCreateRandomKey(attrs512 as CFDictionary, &err),
           let pub512 = SecKeyCopyPublicKey(priv512),
           let pubData512 = SecKeyCopyExternalRepresentation(pub512, &err) as Data? {
            XCTAssertNil(ZeekrCrypto.encryptPasswordRSA(secret, publicKeyPEMOrBase64: pubData512.base64EncodedString()))
        }
    }

    func testAES128CBCVINEncryptionRoundTrip() throws {
        let vin = "L6T79T2E5SN123456"
        let key = "0123456789ABCDEF"
        let iv = "FEDCBA9876543210"
        let encryptedB64 = try XCTUnwrap(ZeekrCrypto.encryptVINAES128CBC(vin, key: key, iv: iv))
        let cipher = try XCTUnwrap(Data(base64Encoded: encryptedB64))

        let keyData = Data(key.utf8)
        let ivData = Data(iv.utf8)
        var out = Data(count: cipher.count + kCCBlockSizeAES128)
        var outLen: size_t = 0
        let status = out.withUnsafeMutableBytes { outBytes in
            cipher.withUnsafeBytes { inBytes in
                keyData.withUnsafeBytes { keyBytes in
                    ivData.withUnsafeBytes { ivBytes in
                        CCCrypt(
                            CCOperation(kCCDecrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyBytes.baseAddress,
                            kCCKeySizeAES128,
                            ivBytes.baseAddress,
                            inBytes.baseAddress,
                            cipher.count,
                            outBytes.baseAddress,
                            outBytes.count,
                            &outLen
                        )
                    }
                }
            }
        }
        XCTAssertEqual(status, CCCryptorStatus(kCCSuccess))
        out.removeSubrange(outLen..<out.count)
        XCTAssertEqual(String(data: out, encoding: .utf8), vin)
    }

    // MARK: - M-02 Diagnostic Redactor Hardening

    func testDiagnosticRedactorMasksDeviceIDUserIDSessionKeysAndAuthData() throws {
        let payload: [String: Any] = [
            "deviceId": "secret-device-uuid",
            "userId": "user-12345",
            "gpsLat": 59.3293,
            "gpsLon": 18.0686,
            "sessionKey": "sess-xyz",
            "ticket": "tkt-abc",
            "data": [
                "unexpectedSecret": "must-redact",
                "status": "OK",
                "message": "Denied for user@example.com on L6T79T2E5SN123456"
            ]
        ]
        let raw = try JSONSerialization.data(withJSONObject: payload)
        let sanitized = ZeekrDiagnosticRedactor.sanitizedResponsePreview(from: raw, isAuthEndpoint: true)
        let decoded = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(sanitized.utf8)) as? [String: Any])

        XCTAssertEqual(decoded["deviceId"] as? String, "<redacted>")
        XCTAssertEqual(decoded["userId"] as? String, "<redacted>")
        XCTAssertEqual(decoded["gpsLat"] as? String, "<redacted>")
        XCTAssertEqual(decoded["gpsLon"] as? String, "<redacted>")
        XCTAssertEqual(decoded["sessionKey"] as? String, "<redacted>")
        XCTAssertEqual(decoded["ticket"] as? String, "<redacted>")

        let dataDict = try XCTUnwrap(decoded["data"] as? [String: Any])
        XCTAssertEqual(dataDict["unexpectedSecret"] as? String, "<redacted>")
        XCTAssertEqual(dataDict["status"] as? String, "OK")
        XCTAssertEqual(dataDict["message"] as? String, "Denied for <email> on <vin>")

        XCTAssertEqual(
            ZeekrDiagnosticRedactor.sanitizeJSONText("non-json auth secret", isAuthEndpoint: true),
            "<redacted auth payload>"
        )
    }

    // MARK: - H-03 Protected Local Store & Hashed VIN Keys

    func testSentryLockEpisodeHashesVINKeysAndMigratesLegacyRawKeys() throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let vin = "L6T79T2E5SN123456"
        let episode = SentryLockEpisode(latitude: 59.33, longitude: 18.07, odometerKm: 4200)
        SentryLockEpisode.save(episode, forVIN: vin, to: defaults)

        let rawData = try XCTUnwrap(defaults.data(forKey: SentryLockEpisode.storageByVINKey))
        let storedMap = try XCTUnwrap(JSONDecoder().decode([String: SentryLockEpisode].self, from: rawData))
        XCTAssertNil(storedMap[vin], "Raw VIN must not be stored as dictionary key")
        XCTAssertEqual(storedMap[ProtectedLocalStore.hashedVINKey(for: vin)]?.odometerKm, 4200)
        XCTAssertEqual(SentryLockEpisode.load(forVIN: vin, from: defaults)?.odometerKm, 4200)
    }

    // MARK: - Keychain Error Preservation & Sign-Out Hardening (H-02 / P0)

    @MainActor
    func testVehicleStoreInitDoesNotOverwriteKeychainOnReadError() {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let failingKeychain = FailingKeychainStore(
            loadResult: .failure(.unhandledStatus(errSecInteractionNotAllowed))
        )
        let store = VehicleStore(userDefaults: defaults, keychain: failingKeychain)

        XCTAssertEqual(failingKeychain.saveProfileCallCount, 0, "Transient Keychain read error must never overwrite saved profile")
        XCTAssertNotNil(store.lastConnectionError)

        store.signOut()
        XCTAssertEqual(failingKeychain.saveProfileCallCount, 0, "signOut must not overwrite Keychain when initial load failed")
    }

    @MainActor
    func testSignOutClearsPasswordSessionCacheAndDiagnostics() throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = InMemorySecurityKeychainStore()
        let profile = ZeekrConnectionProfile(
            mode: .liveEU,
            email: "driver@example.com",
            password: "secret-password",
            vin: "L6T79T2E5SN123456",
            hmacAccessKey: "ak",
            hmacSecretKey: "sk",
            prodSecret: "ps",
            vinKey: "0123456789ABCDEF",
            vinIV: "FEDCBA9876543210"
        )
        try keychain.saveProfile(profile)
        try keychain.saveSession(
            ZeekrSession(accessToken: "tok", refreshToken: "ref", userId: "u", expiresAt: Date().addingTimeInterval(3600))
        )

        let store = VehicleStore(userDefaults: defaults, keychain: keychain)
        store.appendDiagnostic(
            APIDiagnosticEntry(method: "GET", path: "eu/status", statusCode: 200, durationMs: 42, isSuccess: true, summary: "OK", responsePreview: "{}")
        )
        XCTAssertFalse(store.diagnostics.isEmpty)
        XCTAssertFalse(store.endpointHealth.isEmpty)

        store.signOut()

        XCTAssertNil(store.activeSession)
        XCTAssertEqual(store.connectionProfile.password, "")
        XCTAssertFalse(store.connectionProfile.hasCredentials)
        XCTAssertTrue(store.diagnostics.isEmpty)
        XCTAssertTrue(store.endpointHealth.isEmpty)
        XCTAssertEqual(keychain.loadProfile().password, "")
        XCTAssertNil(keychain.loadSession())

        XCTAssertEqual(keychain.loadProfile().hasSigningKeys, true)

        store.wipeAllSavedCredentialsAndKeys()
        XCTAssertFalse(keychain.loadProfile().hasSigningKeys)
        XCTAssertFalse(keychain.loadProfile().hasCredentials)
    }

    // MARK: - Strict TrustedZone Decoding

    func testTrustedZoneRejectsMissingOrInvalidCoordinatesOnDecode() {
        let missing = Data(#"{"name":"NullIsland"}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(TrustedZone.self, from: missing))

        let zero = Data(#"{"name":"Zero","latitude":0,"longitude":0}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(TrustedZone.self, from: zero))

        let valid = Data(#"{"name":"Home","latitude":59.33,"longitude":18.07,"radiusMeters":150}"#.utf8)
        XCTAssertNoThrow(try JSONDecoder().decode(TrustedZone.self, from: valid))
    }

    // MARK: - ProtectedLocalStore Re-Entrancy & Launch Deadlock Regressions

    func testProtectedLocalStoreReentrantWithLockOnStandardDefaultsDoesNotDeadlock() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zeekr-protected-store-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        ProtectedLocalStore.withLock {
            ProtectedLocalStore.baseDirectoryOverride = tempDir
        }

        let expectation = expectation(description: "Re-entrant ProtectedLocalStore.withLock operations complete without deadlock")
        let key = "zeekr7x.test.reentrant.\(UUID().uuidString)"
        let payload = Data("reentrant-payload".utf8)
        let vin = "L6T79T2E5SN123456"
        let episode = SentryLockEpisode(latitude: 59.33, longitude: 18.07, odometerKm: 4200)

        var roundTrippedData: Data?
        var removedData: Data?
        var loadedEpisode: SentryLockEpisode?

        DispatchQueue.global().async {
            ProtectedLocalStore.withLock {
                let saved = ProtectedLocalStore.saveData(payload, forKey: key, defaults: .standard)
                XCTAssertTrue(saved)
                roundTrippedData = ProtectedLocalStore.loadData(forKey: key, defaults: .standard)
                ProtectedLocalStore.removeData(forKey: key, defaults: .standard)
                removedData = ProtectedLocalStore.loadData(forKey: key, defaults: .standard)
            }

            SentryLockEpisode.save(episode, forVIN: vin, to: .standard)
            loadedEpisode = SentryLockEpisode.load(forVIN: vin, from: .standard)
            SentryLockEpisode.clearAll(from: .standard)

            ProtectedLocalStore.withLock {
                ProtectedLocalStore.baseDirectoryOverride = nil
            }
            try? FileManager.default.removeItem(at: tempDir)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 2.0)

        XCTAssertEqual(roundTrippedData, payload)
        XCTAssertNil(removedData)
        XCTAssertEqual(loadedEpisode?.odometerKm, 4200)
        XCTAssertEqual(loadedEpisode?.latitude, 59.33)
        XCTAssertEqual(loadedEpisode?.longitude, 18.07)
    }

    @MainActor
    func testVehicleStoreInitWithStandardDefaultsCompletesWithoutDeadlock() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zeekr-launch-init-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        ProtectedLocalStore.withLock {
            ProtectedLocalStore.baseDirectoryOverride = tempDir
        }
        defer {
            ProtectedLocalStore.withLock {
                ProtectedLocalStore.baseDirectoryOverride = nil
            }
            try? FileManager.default.removeItem(at: tempDir)
        }

        let keychain = InMemorySecurityKeychainStore()
        try keychain.saveProfile(ZeekrConnectionProfile(mode: .demo))
        let store = VehicleStore(
            userDefaults: .standard,
            keychain: keychain,
            deviceAuthGate: AutoApproveDeviceAuthGate()
        )

        XCTAssertFalse(store.activeVIN.isEmpty)
        XCTAssertEqual(store.activeVIN, "LVYZEEKR7X26EU001")
    }

    func testInfoPlistDeclaresFaceIDUsageDescription() {
        let value = Bundle(for: VehicleStore.self).object(forInfoDictionaryKey: "NSFaceIDUsageDescription") as? String
        XCTAssertNotNil(value)
        XCTAssertFalse((value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    // MARK: - Self-Review Security & WireCodec Regressions

    func testDiagnosticRedactorScrubsPunctuatedVINsBase64TokensAndNonAuthMessages() {
        let scrubbed = ZeekrDiagnosticRedactor.sanitizeSummaryMessage(
            "Failed for (L6T79T2E5SN123456), email=driver@example.com token=YWJjZGVmZ2hpamtsbW5vcHFyc3R1dnd4eXoxMjM0NTY3ODkw+abc=="
        )
        XCTAssertFalse(scrubbed.contains("L6T79T2E5SN123456"))
        XCTAssertTrue(scrubbed.contains("<vin>"))
        XCTAssertFalse(scrubbed.contains("driver@example.com"))
        XCTAssertTrue(scrubbed.contains("<email>"))
        XCTAssertFalse(scrubbed.contains("YWJjZGVmZ2hp"))
        XCTAssertTrue(scrubbed.contains("<redacted>"))

        let nonAuthPayload = #"{"code":"050000","message":"Car L6T79T2E5SN123456 rejected for owner@zeekr.test"}"#
        let sanitizedJSON = ZeekrDiagnosticRedactor.sanitizeJSONText(nonAuthPayload, isAuthEndpoint: false)
        XCTAssertFalse(sanitizedJSON.contains("L6T79T2E5SN123456"))
        XCTAssertFalse(sanitizedJSON.contains("owner@zeekr.test"))
        XCTAssertTrue(sanitizedJSON.contains("<vin>"))
        XCTAssertTrue(sanitizedJSON.contains("<email>"))
    }

    func testHostAllowlistRejectsMalformedHostnameLabels() {
        XCTAssertFalse(ZeekrConnectionProfile.isAllowlistedHost(".zeekr.eu"))
        XCTAssertFalse(ZeekrConnectionProfile.isAllowlistedHost("-bad.zeekr.eu"))
        XCTAssertFalse(ZeekrConnectionProfile.isAllowlistedHost("bad-.zeekr.eu"))
        XCTAssertTrue(ZeekrConnectionProfile.isAllowlistedHost("gateway-pub-azure.zeekr.eu"))
    }

    func testWireCodecRoundsContinuousTelemetryWhileKeepingParseIntStrict() {
        let payload: [String: Any] = [
            "soc": 78.5,
            "range": "312.4",
            "mode": "2.7"
        ]
        XCTAssertEqual(ZeekrTSPWireCodec.firstRoundedInt(in: payload, keys: ["soc"]), 79)
        XCTAssertEqual(ZeekrTSPWireCodec.firstRoundedInt(in: payload, keys: ["range"]), 312)
        XCTAssertNil(ZeekrTSPWireCodec.parseInt(payload["mode"]))
    }

    func testDiagnosticRedactorRedactsCollectionValuedAuthStatusMetadata() {
        let raw = #"{"code":"000000","data":{"status":{"accessToken":"secret-leak-token"},"message":"OK"}}"#
        let sanitized = ZeekrDiagnosticRedactor.sanitizeJSONText(raw, isAuthEndpoint: true)
        XCTAssertFalse(sanitized.contains("secret-leak-token"))
        XCTAssertTrue(sanitized.contains(#""status":"<redacted>""#))
        XCTAssertTrue(sanitized.contains(#""message":"OK""#))

        let scalar = #"{"code":"000000","data":{"status":"OK","success":true}}"#
        let sanitizedScalar = ZeekrDiagnosticRedactor.sanitizeJSONText(scalar, isAuthEndpoint: true)
        XCTAssertTrue(sanitizedScalar.contains(#""status":"OK""#))
        XCTAssertTrue(sanitizedScalar.contains(#""success":true"#))

        let arrayPayload = #"{"code":"000000","data":["secret-token-value"]}"#
        let sanitizedArray = ZeekrDiagnosticRedactor.sanitizeJSONText(arrayPayload, isAuthEndpoint: true)
        XCTAssertFalse(sanitizedArray.contains("secret-token-value"))
        XCTAssertTrue(sanitizedArray.contains(#""data":"<redacted>""#))
    }

    @MainActor
    func testWipeAllSurfacesKeychainDeleteFailureInsteadOfSuccessToast() throws {
        let suiteName = "zeekr.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let failing = FailingKeychainStore(
            loadResult: .success(ZeekrConnectionProfile(mode: .liveEU, email: "a@b.test", password: "pw", vin: "L6T79T2E5SN123456")),
            clearAllError: .unhandledStatus(errSecIO)
        )
        let store = VehicleStore(userDefaults: defaults, keychain: failing)
        store.wipeAllSavedCredentialsAndKeys()

        XCTAssertNotNil(store.lastConnectionError)
        XCTAssertEqual(store.activeToast?.message, "Failed to Wipe Keychain Items")
    }
}

// MARK: - Test Doubles

private final class FailingKeychainStore: ZeekrKeychainStoring, @unchecked Sendable {
    private let lock = NSLock()
    let loadResult: Result<ZeekrConnectionProfile?, ZeekrKeychainError>
    let clearAllError: ZeekrKeychainError?
    private var _saveProfileCallCount = 0
    var saveProfileCallCount: Int { lock.withLock { _saveProfileCallCount } }

    init(loadResult: Result<ZeekrConnectionProfile?, ZeekrKeychainError>, clearAllError: ZeekrKeychainError? = nil) {
        self.loadResult = loadResult
        self.clearAllError = clearAllError
    }

    func loadProfile() -> ZeekrConnectionProfile { ZeekrConnectionProfile() }
    func loadProfileResult() -> Result<ZeekrConnectionProfile?, ZeekrKeychainError> { loadResult }
    func saveProfile(_ profile: ZeekrConnectionProfile) throws {
        lock.withLock { _saveProfileCallCount += 1 }
    }
    func loadSession() -> ZeekrSession? { nil }
    func saveSession(_ session: ZeekrSession) throws {}
    func clearSession() {}
    func clearAllThrowing() throws {
        if let clearAllError {
            throw clearAllError
        }
    }
    func loadOrCreateDeviceId() -> String { "test-device-id" }
}

private final class InMemorySecurityKeychainStore: ZeekrKeychainStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var profile: ZeekrConnectionProfile = ZeekrConnectionProfile()
    private var session: ZeekrSession?
    private var deviceId: String = "test-device-id"

    func loadProfile() -> ZeekrConnectionProfile { lock.withLock { profile } }
    func loadProfileResult() -> Result<ZeekrConnectionProfile?, ZeekrKeychainError> {
        .success(lock.withLock { profile })
    }
    func saveProfile(_ profile: ZeekrConnectionProfile) throws {
        lock.withLock { self.profile = profile }
    }
    func loadSession() -> ZeekrSession? { lock.withLock { session } }
    func loadSessionResult() -> Result<ZeekrSession?, ZeekrKeychainError> {
        .success(lock.withLock { session })
    }
    func saveSession(_ session: ZeekrSession) throws {
        lock.withLock { self.session = session }
    }
    func clearSession() { lock.withLock { session = nil } }
    func clearAll() {
        lock.withLock {
            profile = ZeekrConnectionProfile()
            session = nil
        }
    }
    func loadOrCreateDeviceId() -> String { lock.withLock { deviceId } }
}
