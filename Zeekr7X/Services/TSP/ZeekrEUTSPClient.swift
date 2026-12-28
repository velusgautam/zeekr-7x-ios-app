import Foundation

// MARK: - Transport Execution Mode

/// Declares whether a `ZeekrAPIClientProtocol` adapter applies commands synchronously
/// (local simulator / unit-test fakes) or queues them asynchronously on the vehicle TCU.
public enum TransportExecutionMode: Equatable, Sendable {
    case synchronousState
    case asyncReconciled
}

// MARK: - API Client Protocol

/// Seam between app orchestration and remote Zeekr EU TSP cloud / local simulator adapters.
public protocol ZeekrAPIClientProtocol: Sendable {
    var executionMode: TransportExecutionMode { get }
    func authenticate(credentials: ZeekrCredentials) async throws -> ZeekrSession
    func refreshSession(_ session: ZeekrSession) async throws -> ZeekrSession
    func updateSession(_ session: ZeekrSession?) async
    func fetchVehicleList() async throws -> [DiscoveredVehicle]
    func fetchVehicleStatus(vin: String) async throws -> VehicleState
    func fetchVehicleStatus(vin: String, forceFresh: Bool) async throws -> VehicleState
    func sendCommand(_ command: VehicleCommand, vin: String) async throws -> (state: VehicleState, receipt: CommandReceipt)
}

public extension ZeekrAPIClientProtocol {
    var executionMode: TransportExecutionMode { .synchronousState }

    func updateSession(_ session: ZeekrSession?) async {}

    func fetchVehicleStatus(vin: String, forceFresh: Bool) async throws -> VehicleState {
        try await fetchVehicleStatus(vin: vin)
    }
}

// MARK: - Redirect Blocker

/// Blocks HTTP redirects on Zeekr EU TSP requests so custom signed headers and 307/308 POST
/// bodies are never forwarded to another host.
private final class ZeekrRedirectBlockingDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

// MARK: - Live EU TSP API Client

/// Live Zeekr Europe TSP cloud API client targeting `eu-snc-tsp-api-gw.zeekrlife.com`.
public actor ZeekrEUTSPClient: ZeekrAPIClientProtocol {
    public nonisolated let executionMode: TransportExecutionMode = .asyncReconciled
    public let configuration: ZeekrEUConfiguration
    public let secrets: ZeekrSigningSecrets?
    public let isLiveNetworkEnabled: Bool

    private let urlSession: URLSession
    private let ownsURLSession: Bool
    private let deviceId: String
    private var appAuthToken: String?
    private var countryCode: String = "SE"
    private var currentSession: ZeekrSession?
    private var isOnlineHeartbeatUnsupported: Bool = false
    private var lastKnownStateByVIN: [String: VehicleState] = [:]
    private var statusFetchSequenceByVIN: [String: UInt64] = [:]
    private var inFlightAuthID: UUID?
    private var inFlightAuthCredentials: ZeekrCredentials?
    private var inFlightAuthTask: Task<Void, Never>?
    private var authWaiters: [UUID: CheckedContinuation<ZeekrSession, Error>] = [:]
    private var cancelledAuthWaiterIDs: Set<UUID> = []
    private let jsonEncoder: JSONEncoder
    private let onDiagnostic: (@Sendable (APIDiagnosticEntry) -> Void)?

    public static func makeEphemeralURLSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.tlsMinimumSupportedProtocolVersion = .TLSv12
        return URLSession(configuration: config, delegate: ZeekrRedirectBlockingDelegate(), delegateQueue: nil)
    }

    public init(
        configuration: ZeekrEUConfiguration = .productionEU,
        secrets: ZeekrSigningSecrets? = ZeekrSigningSecrets.loadDefaultDebugSecrets(),
        session: ZeekrSession? = nil,
        isLiveNetworkEnabled: Bool = false,
        urlSession: URLSession? = nil,
        deviceId: String? = nil,
        keychain: any ZeekrKeychainStoring = ZeekrKeychainStore.shared,
        onDiagnostic: (@Sendable (APIDiagnosticEntry) -> Void)? = nil
    ) {
        self.configuration = configuration
        self.secrets = secrets
        self.currentSession = session
        self.isLiveNetworkEnabled = isLiveNetworkEnabled
        if let urlSession {
            self.urlSession = urlSession
            self.ownsURLSession = false
        } else {
            self.urlSession = Self.makeEphemeralURLSession()
            self.ownsURLSession = true
        }
        self.deviceId = deviceId ?? keychain.loadOrCreateDeviceId()
        self.onDiagnostic = onDiagnostic

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        self.jsonEncoder = encoder
    }

    deinit {
        inFlightAuthTask?.cancel()
        if ownsURLSession {
            urlSession.finishTasksAndInvalidate()
        }
    }

    public func activeSession() -> ZeekrSession? {
        currentSession
    }

    public func updateSession(_ session: ZeekrSession?) {
        currentSession = session
        isOnlineHeartbeatUnsupported = false
        if session == nil {
            appAuthToken = nil
            lastKnownStateByVIN.removeAll()
            statusFetchSequenceByVIN.removeAll()
        }
    }

    /// Builds a signed `URLRequest` for Host 1 or Host 2, failing closed when `prodSecret`,
    /// `vinKey`/`vinIV`, or valid ASCII VIN format are missing.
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
                if lhs.name != rhs.name { return lhs.name < rhs.name }
                return (lhs.value ?? "") < (rhs.value ?? "")
            }
        }

        guard let url = components.url else {
            throw ZeekrAPIError.invalidURL
        }

        var request = URLRequest(url: url, timeoutInterval: configuration.requestTimeout)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpMethod = endpoint.httpMethod
        request.httpBody = bodyData

        switch endpoint.hostTarget {
        case .auth:
            let trimmedCountry = countryCode?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let resolvedCountry = trimmedCountry.isEmpty ? self.countryCode : trimmedCountry.uppercased()
            ZeekrRequestSigner.applyHost1HMACHeaders(
                to: &request,
                accessKey: secrets.hmacAccessKey,
                secretKey: secrets.hmacSecretKey,
                countryCode: resolvedCountry,
                authToken: accessToken,
                gmtDate: gmtDate
            )

        case .vehicleGateway:
            let prodSecret = secrets.prodSecret.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !prodSecret.isEmpty else {
                throw ZeekrAPIError.missingSigningSecrets
            }

            let encryptedVIN: String?
            if let vin = endpoint.vinForHeader, !vin.isEmpty {
                guard ZeekrVINValidator.isValid(vin) else {
                    throw ZeekrAPIError.invalidVIN
                }
                guard !secrets.vinKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !secrets.vinIV.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      let encrypted = ZeekrCrypto.encryptVINAES128CBC(
                          vin,
                          key: secrets.vinKey,
                          iv: secrets.vinIV
                      ) else {
                    throw ZeekrAPIError.vinEncryptionFailed
                }
                encryptedVIN = encrypted
            } else {
                encryptedVIN = nil
            }

            let explicitHost2AppId = (secrets.appId != secrets.hmacAccessKey && !secrets.appId.isEmpty)
                ? secrets.appId
                : "ZEEKRCNCH001M0001"
            ZeekrRequestSigner.applyHost2AppSigHeaders(
                to: &request,
                prodSecret: prodSecret,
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
        if let existingID = inFlightAuthID,
           inFlightAuthTask != nil,
           inFlightAuthCredentials == credentials {
            authID = existingID
        } else {
            // If different credentials arrive while an older login is in flight, cancel the
            // stale auth waiters so callers never coalesce onto wrong credentials.
            if let staleID = inFlightAuthID {
                inFlightAuthTask?.cancel()
                finishInFlightAuth(id: staleID, result: .failure(CancellationError()), committedAppToken: nil, committedCountryCode: nil)
            }

            let newID = UUID()
            authID = newID
            inFlightAuthID = newID
            inFlightAuthCredentials = credentials
            inFlightAuthTask = Task { [weak self] in
                guard let self else { return }
                do {
                    let output = try await self.performAuthenticate(credentials: credentials)
                    await self.finishInFlightAuth(
                        id: newID,
                        result: .success(output.session),
                        committedAppToken: output.appAuthToken,
                        committedCountryCode: output.countryCode
                    )
                } catch {
                    await self.finishInFlightAuth(
                        id: newID,
                        result: .failure(error),
                        committedAppToken: nil,
                        committedCountryCode: nil
                    )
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
                inFlightAuthCredentials = nil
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
                inFlightAuthCredentials = nil
                cancelledAuthWaiterIDs.removeAll()
            }
        } else if inFlightAuthID == authID {
            cancelledAuthWaiterIDs.insert(waiterID)
        }
    }

    private func finishInFlightAuth(
        id: UUID,
        result: Result<ZeekrSession, Error>,
        committedAppToken: String?,
        committedCountryCode: String?
    ) {
        guard inFlightAuthID == id else { return }
        let waiters = authWaiters
        authWaiters.removeAll()
        cancelledAuthWaiterIDs.removeAll()
        inFlightAuthTask = nil
        inFlightAuthID = nil
        inFlightAuthCredentials = nil

        if !waiters.isEmpty, case .success(let session) = result {
            currentSession = session
            appAuthToken = committedAppToken
            if let committedCountryCode, !committedCountryCode.isEmpty {
                countryCode = committedCountryCode
            }
            isOnlineHeartbeatUnsupported = false
        }
        for continuation in waiters.values {
            continuation.resume(with: result)
        }
    }

    private func performAuthenticate(
        credentials: ZeekrCredentials
    ) async throws -> (session: ZeekrSession, appAuthToken: String, countryCode: String) {
        guard let secrets else {
            throw ZeekrAPIError.missingSigningSecrets
        }

        let resolvedCountry = {
            let trimmed = credentials.countryCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            return trimmed.isEmpty ? "SE" : trimmed
        }()

        guard !secrets.passwordPublicKey.isEmpty,
              let wirePassword = ZeekrCrypto.encryptPasswordRSA(
                  credentials.password,
                  publicKeyPEMOrBase64: secrets.passwordPublicKey
              ) else {
            throw ZeekrAPIError.passwordEncryptionFailed
        }

        // Step 1: Check user on Host 1
        let step1Body = CheckUserV2RequestDTO(checkType: "1", email: credentials.email)
        let step1BodyData = try ZeekrTSPWireCodec.encodeJSON(step1Body, with: jsonEncoder)
        let step1Request = try buildSignedRequest(
            endpoint: .checkUserV2,
            bodyData: step1BodyData,
            countryCode: resolvedCountry
        )

        guard isLiveNetworkEnabled else {
            throw ZeekrAPIError.stubNotConfiguredForLiveNetwork
        }

        let step1Data = try await executeRequest(step1Request, contextLabel: "Auth 1/4 · Check User")
        try ZeekrTSPWireCodec.validateJSONEnvelope(from: step1Data)

        // Step 2: Login with RSA-encrypted password on Host 1
        let step2Body = LoginByEmailEncryptRequestDTO(
            code: "",
            codeId: "",
            email: credentials.email,
            password: wirePassword
        )
        let step2BodyData = try ZeekrTSPWireCodec.encodeJSON(step2Body, with: jsonEncoder)
        let step2Request = try buildSignedRequest(
            endpoint: .loginByEmailEncrypt,
            bodyData: step2BodyData,
            countryCode: resolvedCountry
        )
        let step2Data = try await executeRequest(step2Request, contextLabel: "Auth 2/4 · Login")
        try ZeekrTSPWireCodec.validateJSONEnvelope(from: step2Data)
        guard let appToken = ZeekrTSPWireCodec.parseAppAuthToken(from: step2Data) else {
            throw ZeekrAPIError.decodingFailed("Step 2 loginByEmailEncrypt response missing data.tokenValue")
        }

        // Step 3: Fetch one-time TSP exchange code from Host 1
        let step3Request = try buildSignedRequest(
            endpoint: .tspCode,
            overrideAccessToken: appToken,
            countryCode: resolvedCountry
        )
        let step3Data = try await executeRequest(step3Request, contextLabel: "Auth 3/4 · TSP Code")
        try ZeekrTSPWireCodec.validateJSONEnvelope(from: step3Data)
        guard let tspResult = ZeekrTSPWireCodec.parseTSPCodeResult(from: step3Data) else {
            throw ZeekrAPIError.decodingFailed("Step 3 user/tspCode response missing data.code")
        }

        // Step 4: Exchange tspCode on Host 2 for live TSP bearer token (aligned with Host 1 SM-A525F headers)
        let step4Body = TSPCodeLoginRequestDTO(
            identifier: tspResult.tspCode,
            identityType: 10,
            loginDeviceId: deviceId,
            loginDeviceJgId: "",
            loginDeviceType: 1,
            loginPhoneBrand: "samsung",
            loginPhoneModel: "SM-A525F",
            loginSystem: "Android"
        )
        let step4BodyData = try ZeekrTSPWireCodec.encodeJSON(step4Body, with: jsonEncoder)
        let step4Request = try buildSignedRequest(endpoint: .login, bodyData: step4BodyData)
        let step4Data = try await executeRequest(step4Request, contextLabel: "Auth 4/4 · TSP Bearer")
        try ZeekrTSPWireCodec.validateJSONEnvelope(from: step4Data)

        let session = try ZeekrTSPWireCodec.parseBearerSession(
            from: step4Data,
            fallbackUserId: tspResult.loginId ?? credentials.email,
            fallbackRefreshToken: ""
        )
        try Task.checkCancellation()
        return (session: session, appAuthToken: appToken, countryCode: resolvedCountry)
    }

    public func refreshSession(_ session: ZeekrSession) async throws -> ZeekrSession {
        guard secrets != nil else {
            throw ZeekrAPIError.missingSigningSecrets
        }
        guard !session.refreshToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ZeekrAPIError.sessionExpired
        }

        let body = RefreshTokenRequestDTO(refreshToken: session.refreshToken)
        let bodyData = try ZeekrTSPWireCodec.encodeJSON(body, with: jsonEncoder)
        let request = try buildSignedRequest(endpoint: .refreshToken, bodyData: bodyData)

        guard isLiveNetworkEnabled else {
            throw ZeekrAPIError.stubNotConfiguredForLiveNetwork
        }

        let data = try await executeRequest(request, contextLabel: "Session Refresh")
        try ZeekrTSPWireCodec.validateJSONEnvelope(from: data)

        let refreshed = try ZeekrTSPWireCodec.parseBearerSession(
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
        return try ZeekrTSPWireCodec.parseVehicleList(from: data)
    }

    public func fetchVehicleStatus(vin: String) async throws -> VehicleState {
        try await fetchVehicleStatus(vin: vin, forceFresh: false)
    }

    public func fetchVehicleStatus(vin: String, forceFresh: Bool) async throws -> VehicleState {
        guard secrets != nil else {
            throw ZeekrAPIError.missingSigningSecrets
        }

        let normalizedVIN = vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let fetchToken = (statusFetchSequenceByVIN[normalizedVIN] ?? 0) &+ 1
        statusFetchSequenceByVIN[normalizedVIN] = fetchToken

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
                try ZeekrTSPWireCodec.validateJSONEnvelope(from: freshData)
                statusData = freshData
                didFetchFreshTelemetry = true
            } catch is CancellationError {
                throw CancellationError()
            } catch let urlError as URLError where Self.isNonFallbackURLError(urlError) {
                throw urlError
            } catch ZeekrAPIError.sessionExpired {
                throw ZeekrAPIError.sessionExpired
            } catch ZeekrAPIError.unauthenticated {
                throw ZeekrAPIError.unauthenticated
            } catch ZeekrAPIError.commandRejected(let code, let reason) where code == "079025" || code == "079001" {
                throw ZeekrAPIError.commandRejected(code: code, reason: reason)
            } catch {
                let fallbackRequest = try buildSignedRequest(
                    endpoint: .vehicleStatus(vin: vin, latest: false)
                )
                let cachedData = try await executeRequest(fallbackRequest, contextLabel: "Vehicle Status (Cached)")
                try ZeekrTSPWireCodec.validateJSONEnvelope(from: cachedData)
                statusData = cachedData
                didFetchFreshTelemetry = false
            }
        } else {
            statusData = try await executeRequest(primaryRequest, contextLabel: "Vehicle Status")
            try ZeekrTSPWireCodec.validateJSONEnvelope(from: statusData)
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

        let base = lastKnownStateByVIN[normalizedVIN] ?? .emptyLiveBaseline
        let parsed = ZeekrTSPWireCodec.parseEUTSPPayloads(
            statusData: statusData,
            latestSocData: latestSocData,
            remoteControlStateData: remoteControlStateData,
            chargingStatusData: chargingStatusData,
            chargingPlanData: chargingPlanData,
            travelPlanData: travelPlanData,
            baseState: base,
            isFreshTelemetry: didFetchFreshTelemetry
        )
        if statusFetchSequenceByVIN[normalizedVIN] == fetchToken {
            lastKnownStateByVIN[normalizedVIN] = parsed
        }
        return parsed
    }

    private static func isNonFallbackURLError(_ error: URLError) -> Bool {
        switch error.code {
        case .cancelled, .notConnectedToInternet, .networkConnectionLost, .dnsLookupFailed, .cannotFindHost, .cannotConnectToHost:
            return true
        default:
            return false
        }
    }

    private func fetchBestEffortTelemetryData(
        endpoint: ZeekrEUTSPEndpoint,
        contextLabel: String
    ) async throws -> Data? {
        do {
            let request = try buildSignedRequest(endpoint: endpoint)
            let data = try await executeRequest(request, contextLabel: contextLabel)
            return ZeekrTSPWireCodec.isJSONEnvelopeSuccessful(from: data) ? data : nil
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

        let normalizedVIN = vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let encoded = try ZeekrTSPWireCodec.encodeCommandBody(
            command,
            vin: vin,
            encoder: jsonEncoder,
            userId: currentSession?.userId ?? ""
        )

        if isLiveNetworkEnabled {
            try await sendOnlineHeartbeatBestEffort(vin: vin)
        }

        let request = try buildSignedRequest(endpoint: encoded.endpoint, bodyData: encoded.bodyData)

        guard isLiveNetworkEnabled else {
            throw ZeekrAPIError.stubNotConfiguredForLiveNetwork
        }

        let requestBodyPreview = String(data: encoded.bodyData, encoding: .utf8)
        let data: Data
        let receiptContextLabel: String
        do {
            let primaryData = try await executeRequest(
                request,
                contextLabel: encoded.contextLabel,
                requestBodyPreview: requestBodyPreview
            )
            try ZeekrTSPWireCodec.validateJSONEnvelope(from: primaryData)
            data = primaryData
            receiptContextLabel = encoded.contextLabel
        } catch {
            guard case .setTailgate(let open) = command,
                  Self.shouldFallbackTailgateToSystemA(error)
            else {
                throw error
            }
            let fallback = try ZeekrTSPWireCodec.encodeTailgateSystemAFallback(
                open: open,
                vin: vin,
                encoder: jsonEncoder
            )
            let fallbackRequest = try buildSignedRequest(
                endpoint: fallback.endpoint,
                bodyData: fallback.bodyData
            )
            let fallbackBodyPreview = String(data: fallback.bodyData, encoding: .utf8)
            let fallbackData = try await executeRequest(
                fallbackRequest,
                contextLabel: fallback.contextLabel,
                requestBodyPreview: fallbackBodyPreview
            )
            try ZeekrTSPWireCodec.validateJSONEnvelope(from: fallbackData)
            data = fallbackData
            receiptContextLabel = fallback.contextLabel
        }
        let ack = ZeekrTSPWireCodec.parseCommandAck(from: data)

        let receipt = CommandReceipt(
            commandId: ack.commandId ?? UUID().uuidString,
            acceptedAt: Date(),
            message: ack.message ?? "Command Accepted (\(receiptContextLabel))"
        )
        return (state: lastKnownStateByVIN[normalizedVIN] ?? .emptyLiveBaseline, receipt: receipt)
    }

    private static func shouldFallbackTailgateToSystemA(_ error: Error) -> Bool {
        if error is CancellationError || error is URLError {
            return false
        }
        guard let apiError = error as? ZeekrAPIError else {
            return false
        }
        switch apiError {
        case .httpStatus:
            return true
        case .commandRejected(let code, _):
            return code != "079025"
        case .sessionExpired,
             .unauthenticated,
             .missingSigningSecrets,
             .invalidVIN,
             .vinEncryptionFailed,
             .encodingFailed,
             .stubNotConfiguredForLiveNetwork:
            return false
        default:
            return false
        }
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
            let bodyData = try ZeekrTSPWireCodec.encodeJSON(dto, with: jsonEncoder)
            var request = try buildSignedRequest(endpoint: .appHeartbeat(vin: vin), bodyData: bodyData)
            request.timeoutInterval = min(configuration.requestTimeout, 3.0)
            let data = try await executeRequest(
                request,
                contextLabel: "Online Heartbeat",
                requestBodyPreview: String(data: bodyData, encoding: .utf8)
            )
            try ZeekrTSPWireCodec.validateJSONEnvelope(from: data)
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw CancellationError()
        } catch ZeekrAPIError.commandRejected(let code, _) where code == "079001" {
            isOnlineHeartbeatUnsupported = true
        } catch ZeekrAPIError.httpStatus(let status, _) where status == 403 || status == 404 {
            isOnlineHeartbeatUnsupported = true
        } catch {
            // Best-effort online registration; never block remote command dispatch
            // (including plain 401 on shared accounts — the main command handles real expiry).
        }
    }

    // MARK: Forwarding Convenience Helpers (Compatibility with Existing Callers & Tests)

    internal static func endpoint(for serviceId: String, vin: String) -> ZeekrEUTSPEndpoint {
        ZeekrTSPWireCodec.endpoint(for: serviceId, vin: vin)
    }

    internal static func buildChargingPlanRequestBody(
        for plan: ChargingSchedulePlan,
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws -> Data {
        try ZeekrTSPWireCodec.buildChargingPlanRequestBody(for: plan, now: now, calendar: calendar)
    }

    internal static func nextScheduledTimestampMs(
        forHHMM hhmm: String,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        ZeekrTSPWireCodec.nextScheduledTimestampMs(forHHMM: hhmm, now: now, calendar: calendar)
    }

    public static func sanitizedResponsePreview(from data: Data, isAuthEndpoint: Bool = false) -> String {
        ZeekrDiagnosticRedactor.sanitizedResponsePreview(from: data, isAuthEndpoint: isAuthEndpoint)
    }

    public static func sanitizeJSONText(_ raw: String, isAuthEndpoint: Bool = false) -> String {
        ZeekrDiagnosticRedactor.sanitizeJSONText(raw, isAuthEndpoint: isAuthEndpoint)
    }

    public static func parseEUTSPPayloads(
        statusData: Data? = nil,
        latestSocData: Data? = nil,
        remoteControlStateData: Data? = nil,
        chargingStatusData: Data? = nil,
        chargingPlanData: Data? = nil,
        travelPlanData: Data? = nil,
        baseState: VehicleState = .defaultMock,
        isFreshTelemetry: Bool = true,
        calendar: Calendar = .current
    ) -> VehicleState {
        ZeekrTSPWireCodec.parseEUTSPPayloads(
            statusData: statusData,
            latestSocData: latestSocData,
            remoteControlStateData: remoteControlStateData,
            chargingStatusData: chargingStatusData,
            chargingPlanData: chargingPlanData,
            travelPlanData: travelPlanData,
            baseState: baseState,
            isFreshTelemetry: isFreshTelemetry,
            calendar: calendar
        )
    }

    static func applyTravelPlan(
        from dict: [String: Any],
        to state: inout VehicleState,
        calendar: Calendar = .current
    ) {
        ZeekrTSPWireCodec.applyTravelPlan(from: dict, to: &state, calendar: calendar)
    }

    func validateJSONEnvelope(from data: Data) throws {
        try ZeekrTSPWireCodec.validateJSONEnvelope(from: data)
    }

    // MARK: HTTP Execution

    private func executeRequest(
        _ request: URLRequest,
        contextLabel: String? = nil,
        requestBodyPreview: String? = nil
    ) async throws -> Data {
        let method = request.httpMethod ?? "GET"
        let diagnosticPath = ZeekrDiagnosticRedactor.formattedDiagnosticPath(for: request.url)
        let isAuthEndpoint = ZeekrDiagnosticRedactor.isAuthDiagnosticContext(contextLabel: contextLabel, url: request.url)
        let sanitizedReqPreview = requestBodyPreview.flatMap { raw -> String? in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return ZeekrDiagnosticRedactor.sanitizeJSONText(trimmed, isAuthEndpoint: isAuthEndpoint)
        }
        let labelPrefix = contextLabel.map { "\($0) · " } ?? ""
        let start = ContinuousClock.now

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: request)
        } catch {
            let durationMs = elapsedMilliseconds(since: start)
            let safeError = ZeekrDiagnosticRedactor.sanitizeSummaryMessage(error.localizedDescription)
            emitDiagnostic(
                APIDiagnosticEntry(
                    method: method,
                    path: diagnosticPath,
                    statusCode: nil,
                    durationMs: durationMs,
                    isSuccess: false,
                    summary: "\(labelPrefix)Transport error: \(safeError)",
                    responsePreview: sanitizedReqPreview.map { "Request: \($0)" } ?? ""
                )
            )
            throw error
        }

        let durationMs = elapsedMilliseconds(since: start)
        let rawResponsePreview = ZeekrDiagnosticRedactor.sanitizedResponsePreview(from: data, isAuthEndpoint: isAuthEndpoint)
        let preview = sanitizedReqPreview.flatMap { $0.isEmpty ? nil : "Request: \($0)\nResponse: \(rawResponsePreview)" }
            ?? rawResponsePreview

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
        let envelopeHeader = ZeekrTSPWireCodec.inspectEnvelopeStatus(from: data)

        guard (200..<300).contains(statusCode) else {
            let rawBodyText = String(data: data, encoding: .utf8) ?? "<binary>"
            let structuredCode = envelopeHeader?.code
            let is079025 = structuredCode == "079025"
            let is079001 = statusCode == 401 && structuredCode == "079001"
            let sanitizedErrorBody = String(
                ZeekrDiagnosticRedactor.sanitizeJSONText(rawBodyText, isAuthEndpoint: isAuthEndpoint).prefix(400)
            )
            let summary: String
            if is079025 {
                summary = "\(labelPrefix)HTTP \(statusCode) — \(ZeekrTSPWireCodec.signatureFailure079025Guidance)"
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
                    tspCode: structuredCode,
                    summary: summary,
                    responsePreview: preview
                )
            )

            if is079001 {
                let reason = envelopeHeader?.message.map { ZeekrDiagnosticRedactor.sanitizeSummaryMessage($0) }
                throw ZeekrAPIError.commandRejected(
                    code: "079001",
                    reason: (reason?.isEmpty == false ? reason : nil) ?? "Endpoint not authorized for this account"
                )
            }
            if is079025 {
                throw ZeekrAPIError.commandRejected(
                    code: "079025",
                    reason: ZeekrTSPWireCodec.signatureFailure079025Guidance
                )
            }
            if statusCode == 401 {
                throw ZeekrAPIError.sessionExpired
            }
            throw ZeekrAPIError.httpStatus(statusCode, sanitizedErrorBody)
        }

        let jsonPayload = try? JSONSerialization.jsonObject(with: data)
        if let envelopeHeader, !ZeekrTSPWireCodec.isEnvelopeAccepted(envelopeHeader) {
            let code = envelopeHeader.code ?? "ERROR"
            let safeMsg = envelopeHeader.message.map { ZeekrDiagnosticRedactor.sanitizeSummaryMessage($0) }
            let summary: String
            if code == "079025" {
                summary = "\(labelPrefix)\(ZeekrTSPWireCodec.signatureFailure079025Guidance)"
            } else if let safeMsg, !safeMsg.isEmpty {
                summary = "\(labelPrefix)TSP rejected (\(code)): \(safeMsg)"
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
                    tspCode: envelopeHeader.code,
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
                ? (ZeekrDiagnosticRedactor.batteryPreheatDiagnosticSuffix(from: data) ?? "")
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
}
