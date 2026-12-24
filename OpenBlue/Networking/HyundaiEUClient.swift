import Foundation

enum HyundaiOperation: String {
    case registration = "DEVICE"
    case authorization = "IDP-AUTH"
    case certificate = "IDP-CERT"
    case signIn = "IDP-SIGNIN"
    case accountToken = "CCI-TOKEN"
    case vehicleToken = "CCI-CCS"
    case tokenRefresh = "CCI-REFRESH"
    case vehicleList = "VEHICLES"
    case vehicleRequest = "VEHICLE-REQUEST"
    case departureRead = "SCHEDULE-READ"
    case departurePIN = "SCHEDULE-PIN"
    case departureWrite = "SCHEDULE-WRITE"
}

enum HyundaiDiagnostics {
    static func failure(operation: HyundaiOperation, status: Int, data: Data) -> String {
        let code = errorCode(data)
        var text = tr("Hyundai rejected the request [\(operation.rawValue)] · HTTP \(status)", "Hyundai avviste forespørselen [\(operation.rawValue)] · HTTP \(status)")
        if let code { text += tr(" · code \(code)", " · kode \(code)") }
        text += "."
        switch code {
        case "9035", "9036": text += tr(" Hyundai rejected the app signature.", " Hyundai avviste appens forespørselssignatur.")
        case "9037": text += tr(" Check that your iPhone sets the date and time automatically.", " Kontroller at Dato og tid er satt til automatisk på iPhonen.")
        default: break
        }
        return text
    }

    // Only bounded numeric error codes leave the response. Never reflect message fields,
    // URLs, headers or the response body: those may contain account details and tokens.
    static func errorCode(_ data: Data) -> String? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        for key in ["code", "resCode", "errorCode"] {
            let value: String
            if let string = object[key] as? String { value = string }
            else if let number = object[key] as? NSNumber { value = number.stringValue }
            else { continue }
            if (1...8).contains(value.count), value.utf8.allSatisfy({ (48...57).contains($0) }) { return value }
        }
        return nil
    }
}

struct HyundaiHTTPFailure: LocalizedError {
    let operation: HyundaiOperation
    let status: Int
    let code: String?
    let authenticationRejected: Bool
    let errorDescription: String?

    init(operation: HyundaiOperation, status: Int, data: Data) {
        self.operation = operation
        self.status = status
        code = HyundaiDiagnostics.errorCode(data)
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        authenticationRejected = status == 401 || code == "7501"
            || ["Key not authorized: Token is expired", "Key not authorized: token has expired"].contains(object["error"] as? String ?? "")
            || object["retMsg"] as? String == "Received unexpected statusCode"
        errorDescription = HyundaiDiagnostics.failure(operation: operation, status: status, data: data)
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

actor HyundaiEUClient {
    private let http: URLSession
    private var session: AccountSession?
    private let vault: any SessionStorage
    private var renewalTask: Task<AccountSession, Error>?
    private var sessionGeneration = UUID()
    private let commandPollInterval: Duration

    init(http: URLSession? = nil, session: AccountSession? = nil, vault: any SessionStorage = KeychainStore(), commandPollInterval: Duration = .seconds(5)) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 45
        config.timeoutIntervalForResource = 90
        self.http = http ?? URLSession(configuration: config)
        self.session = session
        self.vault = vault
        self.commandPollInterval = commandPollInterval
    }

    func restore() async throws -> Bool {
        if session == nil { session = try vault.load() }
        guard session != nil else { return false }
        do { _ = try await validSession(); return true }
        catch CarError.authenticationRequired { return false }
    }

    func logout() throws {
        try vault.delete()
        sessionGeneration = UUID()
        renewalTask?.cancel()
        renewalTask = nil
        session = nil
        http.configuration.httpCookieStorage?.cookies?.forEach { http.configuration.httpCookieStorage?.deleteCookie($0) }
    }

    private func send(_ url: URL, method: String = "GET", headers: [String: String] = [:],
                      body: Data? = nil, followRedirects: Bool = true) async throws -> (Data, HTTPURLResponse) {
        let request = Self.makeRequest(url, method: method, headers: headers, body: body)
        let (data, response) = try await http.data(for: request, delegate: followRedirects ? nil : NoRedirect())
        guard let response = response as? HTTPURLResponse else { throw CarError.message(tr("Invalid response from Hyundai.", "Ugyldig svar fra Hyundai.")) }
        return (data, response)
    }

    static func makeRequest(_ url: URL, method: String, headers: [String: String], body: Data?) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        // Match the reference client's empty POSTs for token exchange. A nil body
        // can be represented differently by URLSession than an explicit zero-length body.
        request.httpBody = body ?? (method == "POST" ? Data() : nil)
        headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        return request
    }

    private func json(_ url: URL, method: String = "GET", headers: [String: String] = [:],
                      body: [String: Any]? = nil, operation: HyundaiOperation = .vehicleRequest,
                      signCCIBody: Bool = false) async throws -> [String: Any] {
        var headers = headers
        let payload = try body.map { try JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) }
        if payload != nil { headers["Content-Type"] = "application/json" }
        if signCCIBody {
            headers["X-Fingerprint"] = EUIdentity.fingerprint(headers: headers, body: payload.map { String(decoding: $0, as: UTF8.self) } ?? "")
        }
        let (data, response) = try await send(url, method: method, headers: headers, body: payload)
        guard (200...299).contains(response.statusCode) else {
            throw HyundaiHTTPFailure(operation: operation, status: response.statusCode, data: data)
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CarError.message(tr("Unexpected Hyundai response [\(operation.rawValue)].", "Uventet svarformat fra Hyundai [\(operation.rawValue)]."))
        }
        if let code = object["retCode"] as? String, code != "S" {
            throw HyundaiHTTPFailure(operation: operation, status: response.statusCode, data: data)
        }
        if object["error"] != nil || object["retMsg"] as? String == "Received unexpected statusCode" {
            throw HyundaiHTTPFailure(operation: operation, status: response.statusCode, data: data)
        }
        return object
    }

    static func registrationHeaders() -> [String: String] {
        let provisional = AccountSession(deviceID: "", accessToken: "", expiresAt: Date())
        // Registration creates the device ID. Sending a not-yet-registered ID
        // in ccsp-device-id causes the gateway to reject registration with 4002.
        let allowed = Set(["ccsp-service-id", "ccsp-application-id", "stamp", "user-agent", "accept"])
        return EUIdentity.vehicleHeaders(session: provisional).filter { allowed.contains($0.key.lowercased()) }
    }

    func registerDevice() async throws -> String {
        let registration = try await json(URL(string: EUIdentity.vehicleHost + "notifications/register")!, method: "POST",
            headers: Self.registrationHeaders(),
            body: ["pushRegId": (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "").lowercased(),
                   "pushType": "GCM", "uuid": UUID().uuidString.lowercased()], operation: .registration)
        guard let deviceID = registration.object("resMsg")["deviceId"] as? String,
              deviceID.range(of: "^[A-Za-z0-9_-]{1,128}$", options: .regularExpression) != nil else {
            throw CarError.message(tr("Hyundai returned an invalid device ID [DEVICE]. Sign-in stopped.", "Hyundai registrerte ikke en gyldig enhets-ID [DEVICE]. Innloggingen ble stoppet."))
        }
        return deviceID
    }

    func login(email: String, password: String) async throws {
        sessionGeneration = UUID()
        renewalTask?.cancel()
        renewalTask = nil
        let generation = sessionGeneration
        let deviceID = try await registerDevice()

        var authorize = URLComponents(string: EUIdentity.accountHost + "/auth/api/v2/user/oauth2/authorize")!
        authorize.queryItems = [URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: EUIdentity.clientID), URLQueryItem(name: "redirect_uri", value: EUIdentity.redirectURI),
            URLQueryItem(name: "lang", value: "no"), URLQueryItem(name: "state", value: "ccsp"), URLQueryItem(name: "country", value: "no")]
        let ua = "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36_CCS_APP_AOS"
        let (page, response) = try await send(authorize.url!, headers: ["User-Agent": ua])
        guard response.statusCode == 200, !String(decoding: page, as: UTF8.self).lowercased().contains("abusing request") else {
            throw CarError.message(HyundaiDiagnostics.failure(operation: .authorization, status: response.statusCode, data: page))
        }
        let cert = try await json(URL(string: EUIdentity.accountHost + "/auth/api/v1/accounts/certs")!, headers: ["User-Agent": ua], operation: .certificate)
        let jwk = cert.object("retValue")
        let encrypted = try EUIdentity.encryptedPassword(password, jwk: jwk)
        let form: [String: String] = ["client_id": EUIdentity.clientID, "encryptedPassword": "true", "password": encrypted,
            "redirect_uri": EUIdentity.redirectURI, "scope": "", "nonce": "", "state": "ccsp", "username": email,
            "connector_session_key": "", "kid": jwk["kid"] as? String ?? "", "_csrf": ""]
        let body = Self.formEncoded(form)
        let (signInData, signIn) = try await send(URL(string: EUIdentity.accountHost + "/auth/account/signin")!, method: "POST",
            headers: ["User-Agent": ua, "Content-Type": "application/x-www-form-urlencoded"], body: body, followRedirects: false)
        guard signIn.statusCode == 302 else {
            throw CarError.message(HyundaiDiagnostics.failure(operation: .signIn, status: signIn.statusCode, data: signInData))
        }
        guard signIn.statusCode == 302,
              let location = signIn.value(forHTTPHeaderField: "Location"),
              let redirect = URLComponents(string: location),
              redirect.scheme == "https", redirect.host == "oneapp.hyundai.com", redirect.path == "/redirect",
              let code = redirect.queryItems?.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw CarError.message(tr("Sign-in failed [IDP-SIGNIN]. Check your email and password and accept any new terms in myHyundai.", "Innloggingen ble ikke fullført [IDP-SIGNIN]. Kontroller e-post og passord. Godta eventuelle nye vilkår i myHyundai først."))
        }
        let cci = try await json(Self.tokenURL(code: code), method: "POST", headers: EUIdentity.cciHeaders(deviceID: deviceID), operation: .accountToken)
        guard !(cci["accessToken"] as? String ?? "").isEmpty else { throw CarError.message(tr("Hyundai returned no login token.", "Hyundai sendte ingen innloggingstoken.")) }
        let credentials = CCICredentials(response: cci)
        guard generation == sessionGeneration else { throw CancellationError() }
        // Persist account-token rotation even if the vehicle-token exchange fails.
        let provisional = AccountSession(deviceID: deviceID, accessToken: "", expiresAt: .distantPast, renewal: credentials)
        try vault.save(provisional)
        session = provisional
        let saved = try await exchange(credentials, deviceID: deviceID)
        guard generation == sessionGeneration else { throw CancellationError() }
        try vault.save(saved)
        session = saved
    }

    private func exchange(_ credentials: CCICredentials, deviceID: String) async throws -> AccountSession {
        guard !credentials.accessToken.isEmpty else { throw CarError.authenticationRequired }
        var headers = EUIdentity.cciHeaders(deviceID: deviceID)
        headers["authorization"] = "Bearer " + credentials.accessToken
        headers["Authentication"] = credentials.nonCcsToken
        if !credentials.exchangeableAccessToken.isEmpty {
            headers["exchangeable-token"] = credentials.exchangeableAccessToken
            headers["non-ccs-token"] = credentials.nonCcsToken
        }
        let ccs = try await json(URL(string: EUIdentity.cciHost + "/auth/v1/token-exchange?serviceType=CCS")!, method: "POST", headers: headers, operation: .vehicleToken)
        guard let token = (ccs["accessToken"] ?? ccs["ccsAccessToken"]) as? String, !token.isEmpty else {
            throw CarError.message(tr("Hyundai returned no vehicle token.", "Hyundai sendte ingen token for bilen."))
        }
        let lifetime = ccs.number("expiresTime") ?? 3600
        guard lifetime.isFinite, lifetime > 60 else {
            throw CarError.message(tr("Invalid expiry time from Hyundai [CCI-CCS].", "Hyundai sendte en ugyldig utløpstid [CCI-CCS]."))
        }
        return AccountSession(deviceID: deviceID, accessToken: token,
            expiresAt: Date().addingTimeInterval(lifetime - 60), renewal: credentials)
    }

    private func validSession(rejectedToken: String? = nil) async throws -> AccountSession {
        if let task = renewalTask { return try await task.value }
        guard let previous = session else { throw CarError.authenticationRequired }
        let rejected = rejectedToken == previous.accessToken
        if !rejected, previous.expiresAt > Date().addingTimeInterval(30) { return previous }
        guard let credentials = previous.renewal, credentials.canRenew else { throw CarError.authenticationRequired }
        let generation = sessionGeneration
        let task = Task { try await renew(previous, credentials: credentials, generation: generation) }
        renewalTask = task
        do {
            let renewed = try await task.value
            if generation == sessionGeneration { renewalTask = nil }
            return renewed
        } catch {
            if generation == sessionGeneration { renewalTask = nil }
            throw error
        }
    }

    private func renew(_ previous: AccountSession, credentials: CCICredentials, generation: UUID) async throws -> AccountSession {
        do {
            let response = try await json(URL(string: EUIdentity.cciHost + "/auth/v2/token-refresh")!, method: "POST",
                headers: EUIdentity.cciHeaders(deviceID: previous.deviceID), body: credentials.payload,
                operation: .tokenRefresh, signCCIBody: true)
            guard generation == sessionGeneration, !Task.isCancelled else { throw CancellationError() }
            guard ["accessToken", "exchangeableAccessToken", "nonCcsToken"].contains(where: { !(response[$0] as? String ?? "").isEmpty }) else {
                throw CarError.message(tr("Hyundai could not renew your login [CCI-REFRESH]. Try again later.", "Hyundai sendte ingen fornyet innlogging [CCI-REFRESH]. Prøv igjen senere."))
            }
            let rotated = CCICredentials(response: response, previous: credentials)
            let intermediate = AccountSession(deviceID: previous.deviceID, accessToken: previous.accessToken,
                expiresAt: .distantPast, renewal: rotated)
            try vault.save(intermediate)
            session = intermediate
            let renewed = try await exchange(rotated, deviceID: previous.deviceID)
            guard generation == sessionGeneration, !Task.isCancelled else { throw CancellationError() }
            try vault.save(renewed)
            session = renewed
            return renewed
        } catch let failure as HyundaiHTTPFailure where (failure.authenticationRejected || failure.status == 403) && !["9035", "9036", "9037"].contains(failure.code ?? "") {
            throw CarError.authenticationRequired
        }
    }

    static func formEncoded(_ values: [String: String]) -> Data {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let pairs = values.sorted(by: { $0.key < $1.key }).map {
            ($0.key.addingPercentEncoding(withAllowedCharacters: allowed) ?? "") + "=" +
            ($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }
        return Data(pairs.joined(separator: "&").utf8)
    }

    static func tokenURL(code: String) -> URL {
        var components = URLComponents(string: EUIdentity.cciHost + "/auth/v1/token")!
        // URLQueryItem leaves '+' literal, but the server's form-style query
        // decoding treats it as a space. Preserve every authorization-code byte.
        components.percentEncodedQuery = String(decoding: formEncoded(["code": code]), as: UTF8.self)
        return components.url!
    }

    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil,
                         operation: HyundaiOperation = .vehicleRequest) async throws -> [String: Any] {
        let current = try await validSession()
        try Task.checkCancellation()
        guard session?.accessToken == current.accessToken else { throw CancellationError() }
        let url = URL(string: EUIdentity.vehicleHost + path)!
        do {
            return try await json(url, method: method, headers: EUIdentity.vehicleHeaders(session: current), body: body, operation: operation)
        } catch let failure as HyundaiHTTPFailure where failure.authenticationRejected {
            if method == "GET" {
                let renewed = try await validSession(rejectedToken: current.accessToken)
                try Task.checkCancellation()
                do { return try await json(url, headers: EUIdentity.vehicleHeaders(session: renewed), operation: operation) }
                catch let failure as HyundaiHTTPFailure where failure.authenticationRejected { throw CarError.authenticationRequired }
            }
            // Never replay a vehicle command, even after an authorization error.
            if session?.accessToken == current.accessToken {
                let expired = AccountSession(deviceID: current.deviceID, accessToken: current.accessToken,
                    expiresAt: .distantPast, renewal: current.renewal)
                try vault.save(expired)
                session = expired
            }
            throw failure
        }
    }

    func vehicles() async throws -> [Vehicle] {
        let result: [String: Any]
        do {
            result = try await request("vehicles", operation: .vehicleList)
        } catch let failure as HyundaiHTTPFailure where failure.code == "4002" {
            // Old installations may have saved the random fallback device ID.
            // Repair and retry this read once; never replay vehicle commands.
            guard let previous = session else { throw failure }
            let validID = try await registerDevice()
            let repaired = AccountSession(deviceID: validID, accessToken: previous.accessToken, expiresAt: previous.expiresAt, renewal: previous.renewal)
            try vault.save(repaired)
            session = repaired
            result = try await request("vehicles", operation: .vehicleList)
        }
        let vehicles = result.object("resMsg")["vehicles"] as? [[String: Any]] ?? []
        return vehicles.compactMap { item in
            guard let id = item["vehicleId"] as? String, !id.isEmpty,
                  id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) == id,
                  !id.contains("/"), !id.contains("?"), !id.contains("#") else { return nil }
            return Vehicle(id: id, name: item["nickname"] as? String ?? tr("My IONIQ 5", "Min IONIQ 5"),
                model: item["vehicleName"] as? String ?? "IONIQ 5", protocolVersion: Int(item.number("ccuCCS2ProtocolSupport") ?? 0))
        }
    }

    private func checkProtocol(_ vehicle: Vehicle) throws {
        guard vehicle.protocolVersion == 0 else {
            throw CarError.message(tr("This car uses a newer protocol that this version does not support.", "Denne bilen bruker et nyere protokollformat som ikke er implementert i denne versjonen ennå."))
        }
    }

    func status(_ vehicle: Vehicle, wake: Bool = false) async throws -> VehicleStatus {
        try checkProtocol(vehicle)
        let result = try await request("vehicles/\(vehicle.id)/status" + (wake ? "" : "/latest"))
        let info = wake ? ["vehicleStatus": result.object("resMsg")] : result.object("resMsg").object("vehicleStatusInfo")
        guard !info.object("vehicleStatus").isEmpty else { throw CarError.message(tr("No vehicle status received.", "Hyundai sendte ingen bilstatus.")) }
        return VehicleStatus.parse(info)
    }

    func location(_ vehicle: Vehicle) async throws -> Coordinate {
        try checkProtocol(vehicle)
        let result = try await request("vehicles/\(vehicle.id)/location")
        let message = result.object("resMsg")
        let gps = message["gpsDetail"] as? [String: Any] ?? message
        guard let coordinate = VehicleStatus.parse(["vehicleLocation": gps]).coordinate else {
            throw CarError.message(tr("No valid location received.", "Bilen sendte ingen gyldig posisjon."))
        }
        return coordinate
    }

    func departureSchedule(_ vehicle: Vehicle, wake: Bool = false) async throws -> DepartureScheduleSnapshot {
        try checkProtocol(vehicle)
        let response = try await request("vehicles/\(vehicle.id)/status" + (wake ? "" : "/latest"), operation: .departureRead)
        let info = wake ? ["vehicleStatus": response.object("resMsg")] : response.object("resMsg").object("vehicleStatusInfo")
        return try DepartureScheduleSnapshot.parse(info)
    }

    static func departureURL(vehicleID: String) -> URL {
        let host = EUIdentity.vehicleHost.replacingOccurrences(of: "/api/v1/spa/", with: "/api/v2/spa/")
        return URL(string: host + "vehicles/\(vehicleID)/ccs2/reservation/chargehvac")!
    }

    static func departurePINURL() -> URL {
        URL(string: EUIdentity.vehicleHost.replacingOccurrences(of: "/api/v1/spa/", with: "/api/v1/user/") + "pin?token=")!
    }

    func saveDeparture(_ vehicle: Vehicle, index: Int, draft: DepartureDraft,
                       expected: DepartureScheduleSnapshot, pin: String) async throws -> DepartureSubmission {
        try checkProtocol(vehicle)
        guard Self.validDeparturePIN(pin) else { throw CarError.message(tr("Enter your four-digit Bluelink PIN.", "Skriv inn bilens firesifrede Bluelink-PIN.")) }
        // Validate before either waking the car or attempting PIN verification.
        _ = try expected.payload(editing: index, draft: draft)
        let current = try await departureSchedule(vehicle, wake: true)
        guard current.sameSettings(as: expected) else {
            throw CarError.message(tr("The departure or charging schedule has changed. Fetch the latest schedule before saving.", "Avreise- eller ladeplanen er endret siden den ble åpnet. Hent planen på nytt før du lagrer. Ingen endring er sendt."))
        }
        let payload = try current.payload(editing: index, draft: draft)
        let session = try await validSession()
        let control = try await json(Self.departurePINURL(), method: "PUT", headers: EUIdentity.vehicleHeaders(session: session),
            body: ["deviceId": session.deviceID, "pin": pin], operation: .departurePIN)
        guard let token = control["controlToken"] as? String, !token.isEmpty else {
            throw CarError.message(tr("Hyundai could not verify your PIN [SCHEDULE-PIN]. No schedule was sent.", "Hyundai bekreftet ikke Bluelink-PIN [SCHEDULE-PIN]. Ingen avreiseplan er sendt."))
        }
        var headers = EUIdentity.vehicleHeaders(session: session)
        let bearer = token.hasPrefix("Bearer ") ? token : "Bearer " + token
        headers["Authorization"] = bearer
        headers["AuthorizationCCSP"] = bearer
        let response: [String: Any]
        do {
            response = try await json(Self.departureURL(vehicleID: vehicle.id), method: "POST",
                headers: headers, body: payload, operation: .departureWrite)
        } catch let failure as HyundaiHTTPFailure where failure.status < 500 {
            throw failure
        } catch {
            throw DepartureWriteUncertain(submission: DepartureSubmission(recordID: nil,
                baseline: current, index: index, draft: draft))
        }
        if let code = response["resCode"] as? String, code != "0000" {
            throw HyundaiHTTPFailure(operation: .departureWrite, status: 200,
                data: try JSONSerialization.data(withJSONObject: response))
        }
        let record = (response["msgId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return DepartureSubmission(recordID: record, baseline: current, index: index, draft: draft)
    }

    static func validDeparturePIN(_ value: String) -> Bool {
        value.utf8.count == 4 && value.utf8.allSatisfy { (48...57).contains($0) }
    }

    static func climatePayload(temperature: Double, defrost: Bool, heatedWheel: Bool = false, heatedRear: Bool = false) throws -> [String: Any] {
        guard temperature.isFinite, (14...31.5).contains(temperature), (temperature * 2).rounded() == temperature * 2 else {
            throw CarError.message(tr("Choose 14 to 31.5 °C in half-degree steps.", "Velg en temperatur mellom 14 og 31,5 °C i halve grader."))
        }
        // EU IONIQ 5: 2 = rear/mirrors, 3 = steering wheel, 4 = both.
        let heating = heatedWheel ? (heatedRear ? 4 : 3) : (heatedRear ? 2 : 0)
        return ["action": "start", "hvacType": 0,
                "options": ["defrost": defrost, "heating1": heating, "igniOnDuration": 10],
                "tempCode": String(format: "%02XH", Int((temperature - 14) * 2)), "unit": "C"]
    }

    func command(_ command: CarCommand, vehicle: Vehicle) async throws -> String {
        try checkProtocol(vehicle)
        let path: String, body: [String: Any]
        switch command {
        case .lock, .unlock:
            path = "control/door"
            guard let session else { throw CarError.message(tr("Sign in first.", "Logg inn først.")) }
            body = ["action": { if case .unlock = command { return "open" }; return "close" }(), "deviceId": session.deviceID]
        case .climateStart(let temperature, let defrost, let heatedWheel, let heatedRear):
            path = "control/temperature"
            body = try Self.climatePayload(temperature: temperature, defrost: defrost, heatedWheel: heatedWheel, heatedRear: heatedRear)
        case .climateStop:
            path = "control/temperature"
            body = ["action": "stop", "hvacType": 0, "options": ["defrost": true, "heating1": 1], "tempCode": "10H", "unit": "C"]
        case .chargeLimits(let ac, let dc):
            guard [ac, dc].allSatisfy({ (50...100).contains($0) && $0 % 10 == 0 }) else {
                throw CarError.message(tr("Charge limits must be between 50 and 100% in steps of 10.", "Ladegrensene må være mellom 50 og 100 % i trinn på 10."))
            }
            path = "charge/target"
            body = ["targetSOClist": [["plugType": 0, "targetSOClevel": dc], ["plugType": 1, "targetSOClevel": ac]]]
        }
        let result = try await request("vehicles/\(vehicle.id)/" + path, method: "POST", body: body)
        guard let id = result["msgId"] as? String, !id.isEmpty else {
            throw CarError.message(tr("No command reference received. Check myHyundai before trying again.", "Hyundai svarte uten kommandoreferanse. Kontroller bilen i myHyundai før du prøver igjen."))
        }
        return id
    }

    func awaitCommand(_ id: String, vehicle: Vehicle, attempts: Int = 24) async throws -> String {
        for _ in 0..<min(24, max(1, attempts)) {
            try await Task.sleep(for: commandPollInterval)
            let response = try await request("notifications/\(vehicle.id)/records")
            let records = response["resMsg"] as? [[String: Any]] ?? []
            if let record = records.first(where: { $0["recordId"] as? String == id }) {
                switch record["result"] as? String {
                case "success": return tr("Command confirmed by the car.", "Bilen bekreftet at kommandoen er utført.")
                case "fail": throw CarError.commandRejected
                case "non-response": throw CarError.message(tr("No response from the car. Check myHyundai before trying again.", "Bilen svarte ikke. Kontroller myHyundai før du prøver igjen."))
                default: break
                }
            }
        }
        throw CarError.commandUnconfirmed
    }
}
