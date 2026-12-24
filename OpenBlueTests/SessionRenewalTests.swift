import XCTest
@testable import OpenBlue

final class SessionRenewalTests: XCTestCase {
    private func credentials() -> CCICredentials {
        CCICredentials(response: ["accessToken": "cci-v1", "refreshToken": "refresh-v1",
            "exchangeableAccessToken": "exchange-v1", "exchangeableRefreshToken": "exchange-refresh-v1",
            "nonCcsToken": "non-v1", "nonCcsRefreshToken": "non-refresh-v1", "idToken": "id-v1"])
    }
    private func stored(expired: Bool = true, renewable: Bool = true) -> AccountSession {
        AccountSession(deviceID: "fixture-device", accessToken: "vehicle-v1",
            expiresAt: Date().addingTimeInterval(expired ? -60 : 3600), renewal: renewable ? credentials() : nil)
    }
    private var refresh: AuthReply { .json(200, ["accessToken": "cci-v2", "refreshToken": "refresh-v2"]) }
    private var exchange: AuthReply { .json(200, ["accessToken": "vehicle-v2", "expiresTime": 3600]) }
    private var vehicles: AuthReply { .json(200, ["retCode": "S", "resMsg": ["vehicles": []]]) }
    private var accepted: AuthReply { .json(200, ["retCode": "S", "msgId": "command-1"]) }
    private var car: Vehicle { Vehicle(id: "fixture", name: "Test", model: "IONIQ 5", protocolVersion: 0) }

    private func api(_ replies: [AuthReply], vault: MemorySessionVault) -> HyundaiEUClient {
        AuthProtocol.recorder.reset(replies)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AuthProtocol.self]
        return HyundaiEUClient(http: URLSession(configuration: config), vault: vault)
    }

    func testLegacyKeychainDecodesWithoutRefreshCredentials() throws {
        let legacy = #"{"deviceID":"legacy","accessToken":"old","expiresAt":900000000}"#
        let session = try JSONDecoder().decode(AccountSession.self, from: Data(legacy.utf8))
        XCTAssertNil(session.renewal)
        let current = stored()
        let decoded = try JSONDecoder().decode(AccountSession.self, from: JSONEncoder().encode(current))
        XCTAssertEqual(decoded.renewal, current.renewal)
    }

    func testRestoreRenewsSignsBodyAndPersistsRotatedKeys() async throws {
        let vault = MemorySessionVault(stored())
        let client = api([refresh, exchange, vehicles], vault: vault)
        let restored = try await client.restore()
        XCTAssertTrue(restored)
        _ = try await client.vehicles()
        let requests = AuthProtocol.recorder.requests
        XCTAssertEqual(requests.map { $0.request.url!.path }, ["/auth/v2/token-refresh", "/auth/v1/token-exchange", "/api/v1/spa/vehicles"])
        XCTAssertEqual(requests[0].request.httpMethod, "POST")
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: requests[0].body) as? [String: Any])
        XCTAssertEqual(payload["refreshToken"] as? String, "refresh-v1")
        XCTAssertEqual(payload["nonCcsRefreshToken"] as? String, "non-refresh-v1")
        XCTAssertNil(payload["password"])
        XCTAssertEqual(requests[0].request.value(forHTTPHeaderField: "X-Fingerprint"),
            EUIdentity.fingerprint(headers: requests[0].request.allHTTPHeaderFields ?? [:], body: String(decoding: requests[0].body, as: UTF8.self)))
        XCTAssertEqual(requests[1].request.value(forHTTPHeaderField: "Authorization"), "Bearer cci-v2")
        XCTAssertEqual(requests[1].request.value(forHTTPHeaderField: "exchangeable-token"), "exchange-v1")
        XCTAssertEqual(requests[2].request.value(forHTTPHeaderField: "Authorization"), "Bearer vehicle-v2")
        XCTAssertEqual(vault.value?.renewal?.refreshToken, "refresh-v2")
        XCTAssertEqual(vault.value?.renewal?.exchangeableRefreshToken, "exchange-refresh-v1")
        XCTAssertEqual(vault.value?.deviceID, "fixture-device")
        XCTAssertEqual(vault.value?.accessToken, "vehicle-v2")
        XCTAssertTrue(try XCTUnwrap(vault.value?.expiresAt) > Date())
    }

    func testFreshLegacySessionNeedsNoRenewalAndExpiredLegacyRequestsLogin() async throws {
        let vault = MemorySessionVault(stored(expired: false, renewable: false))
        let client = api([vehicles], vault: vault)
        let restored = try await client.restore()
        XCTAssertTrue(restored)
        _ = try await client.vehicles()
        XCTAssertEqual(AuthProtocol.recorder.requests.count, 1)
        let old = api([], vault: MemorySessionVault(stored(renewable: false)))
        let restoredOld = try await old.restore()
        XCTAssertFalse(restoredOld)
        XCTAssertEqual(AuthProtocol.recorder.requests.count, 0)
    }

    func testConcurrentRequestsShareOneRenewal() async throws {
        let started = expectation(description: "Renewal started")
        let client = api([.hold(["accessToken": "cci-v2", "refreshToken": "refresh-v2"], started), exchange, vehicles, vehicles],
                         vault: MemorySessionVault(stored()))
        let restore = Task { try await client.restore() }
        await fulfillment(of: [started], timeout: 2)
        let first = Task { try await client.vehicles() }
        let second = Task { try await client.vehicles() }
        await Task.yield()
        AuthProtocol.recorder.release()
        _ = try await restore.value
        _ = try await first.value
        _ = try await second.value
        XCTAssertEqual(AuthProtocol.recorder.requests.filter { $0.request.url!.path == "/auth/v2/token-refresh" }.count, 1)
        XCTAssertEqual(AuthProtocol.recorder.requests.count, 4)
    }

    func testRead401RenewsAndRetriesReadOnlyOnce() async throws {
        let client = api([.json(401, [:]), refresh, exchange, vehicles], vault: MemorySessionVault(stored(expired: false)))
        _ = try await client.restore()
        _ = try await client.vehicles()
        XCTAssertEqual(AuthProtocol.recorder.requests.filter { $0.request.httpMethod == "GET" }.count, 2)
        XCTAssertEqual(AuthProtocol.recorder.requests.last?.request.value(forHTTPHeaderField: "Authorization"), "Bearer vehicle-v2")
    }

    func testSecondRead401RequiresLoginWithoutAThirdAttempt() async throws {
        let client = api([.json(401, [:]), refresh, exchange, .json(401, [:])], vault: MemorySessionVault(stored(expired: false)))
        _ = try await client.restore()
        do { _ = try await client.vehicles(); XCTFail("Must request login") }
        catch CarError.authenticationRequired {} catch { XCTFail("Unexpected error") }
        XCTAssertEqual(AuthProtocol.recorder.requests.count, 4)
    }

    func testLegacyAuthenticationCodeRenewsWithoutReplayingWrites() async throws {
        let rejected = AuthReply.json(200, ["retCode": "F", "resCode": "7501", "resMsg": "private account detail"])
        let client = api([rejected, refresh, exchange, vehicles], vault: MemorySessionVault(stored(expired: false)))
        _ = try await client.restore()
        _ = try await client.vehicles()
        XCTAssertEqual(AuthProtocol.recorder.requests.count, 4)
        let writer = api([rejected], vault: MemorySessionVault(stored(expired: false)))
        _ = try await writer.restore()
        do { _ = try await writer.command(.lock, vehicle: car); XCTFail("Must fail") }
        catch { XCTAssertFalse(error.localizedDescription.contains("private account")) }
        XCTAssertEqual(AuthProtocol.recorder.requests.count, 1)
    }

    @MainActor
    func testStartupNetworkFailureOffersStoredLoginRetry() async throws {
        let vault = MemorySessionVault(stored())
        let client = api([.error(URLError(.notConnectedToInternet))], vault: vault)
        let store = CarStore(client: client)
        await store.restore()
        XCTAssertTrue(store.canRetryStoredLogin)
        XCTAssertFalse(store.requiresLogin)
        XCTAssertFalse(store.connected)
        XCTAssertEqual(vault.value?.renewal?.refreshToken, "refresh-v1")
    }

    func testSignatureRejectionIsNotTreatedAsRevokedLogin() async throws {
        let client = api([.json(403, ["code": "9036"])], vault: MemorySessionVault(stored()))
        do { _ = try await client.restore(); XCTFail("Must fail") }
        catch let failure as HyundaiHTTPFailure { XCTAssertEqual(failure.code, "9036") }
        catch { XCTFail("Must preserve diagnostic") }
    }

    func testInvalidExchangeLifetimeDoesNotSendVehicleCommand() async throws {
        let client = api([refresh, .json(200, ["accessToken": "vehicle-v2", "expiresTime": 0])], vault: MemorySessionVault(stored()))
        do { _ = try await client.restore(); XCTFail("Must fail") } catch {}
        XCTAssertEqual(AuthProtocol.recorder.requests.count, 2)
    }

    func testExpiredSessionRenewsBeforeSendingCommandOnce() async throws {
        let client = api([refresh, exchange, accepted], vault: MemorySessionVault(stored()))
        _ = try await client.restore()
        let id = try await client.command(.lock, vehicle: car)
        XCTAssertEqual(id, "command-1")
        XCTAssertEqual(AuthProtocol.recorder.requests.filter { $0.request.url!.path.contains("/vehicles/") }.count, 1)
    }

    func testCommand401IsNeverReplayedAndNextExplicitAttemptCanRenew() async throws {
        let client = api([.json(401, [:]), refresh, exchange, accepted], vault: MemorySessionVault(stored(expired: false)))
        _ = try await client.restore()
        do { _ = try await client.command(.lock, vehicle: car); XCTFail("Must reject") }
        catch { XCTAssertTrue(error is HyundaiHTTPFailure) }
        XCTAssertEqual(AuthProtocol.recorder.requests.count, 1)
        _ = try await client.command(.lock, vehicle: car)
        XCTAssertEqual(AuthProtocol.recorder.requests.count, 4)
        XCTAssertEqual(AuthProtocol.recorder.requests.filter { $0.request.url!.path.contains("/vehicles/") }.count, 2)
    }

    func testNetworkFailureRetainsKeysAndDoesNotRequestPassword() async throws {
        let vault = MemorySessionVault(stored())
        let client = api([.error(URLError(.notConnectedToInternet))], vault: vault)
        do { _ = try await client.restore(); XCTFail("Must fail") }
        catch { XCTAssertTrue(error is URLError) }
        XCTAssertEqual(vault.value?.renewal?.refreshToken, "refresh-v1")
        XCTAssertEqual(AuthProtocol.recorder.requests.count, 1)
    }

    func testRotatedRefreshKeySurvivesFailedCCSExchange() async throws {
        let vault = MemorySessionVault(stored())
        let client = api([refresh, .json(503, [:])], vault: vault)
        do { _ = try await client.restore(); XCTFail("Must fail") } catch {}
        XCTAssertEqual(vault.value?.renewal?.refreshToken, "refresh-v2")
        XCTAssertEqual(vault.value?.renewal?.nonCcsRefreshToken, "non-refresh-v1")
        XCTAssertEqual(AuthProtocol.recorder.requests.count, 2)
    }

    func testRevokedRefreshRequiresLoginWithoutDiscardingKeychain() async throws {
        let vault = MemorySessionVault(stored())
        let client = api([.json(401, [:])], vault: vault)
        let restored = try await client.restore()
        XCTAssertFalse(restored)
        XCTAssertNotNil(vault.value)
        XCTAssertEqual(AuthProtocol.recorder.requests.count, 1)
    }

    func testLogoutDuringRenewalCannotRestoreTheSession() async throws {
        let started = expectation(description: "Renewal started")
        let vault = MemorySessionVault(stored())
        let client = api([.hold(["accessToken": "cci-v2"], started)], vault: vault)
        let restore = Task { try await client.restore() }
        await fulfillment(of: [started], timeout: 2)
        try await client.logout()
        AuthProtocol.recorder.release()
        do { _ = try await restore.value; XCTFail("Must be cancelled") } catch {}
        XCTAssertNil(vault.value)
        XCTAssertEqual(AuthProtocol.recorder.requests.count, 1)
    }
}

private final class MemorySessionVault: SessionStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: AccountSession?
    init(_ session: AccountSession?) { stored = session }
    var value: AccountSession? { lock.lock(); defer { lock.unlock() }; return stored }
    func load() throws -> AccountSession? { value }
    func save(_ session: AccountSession) throws { lock.lock(); defer { lock.unlock() }; stored = session }
    func delete() throws { lock.lock(); defer { lock.unlock() }; stored = nil }
}

private struct AuthRequest { let request: URLRequest; let body: Data }
private enum AuthReply {
    case json(Int, [String: Any]), error(URLError), hold([String: Any], XCTestExpectation)
}
private final class AuthRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var replies = [AuthReply]()
    private var recorded = [AuthRequest]()
    private var held: (AuthProtocol, [String: Any])?
    var requests: [AuthRequest] { lock.lock(); defer { lock.unlock() }; return recorded }
    func reset(_ values: [AuthReply]) {
        lock.lock(); defer { lock.unlock() }
        replies = values; recorded = []; held = nil
    }
    func receive(_ loader: AuthProtocol) {
        var body = loader.request.httpBody ?? Data()
        if let stream = loader.request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                body.append(contentsOf: buffer.prefix(count))
            }
        }
        lock.lock()
        recorded.append(AuthRequest(request: loader.request, body: body))
        let reply = replies.isEmpty ? .error(URLError(.resourceUnavailable)) : replies.removeFirst()
        if case let .hold(object, started) = reply {
            held = (loader, object); lock.unlock(); started.fulfill(); return
        }
        lock.unlock()
        switch reply {
        case .json(let status, let object): loader.finish(status, object)
        case .error(let error): loader.client?.urlProtocol(loader, didFailWithError: error)
        case .hold: break
        }
    }
    func release() {
        lock.lock(); let pending = held; held = nil; lock.unlock()
        if let (loader, object) = pending { loader.finish(200, object) }
    }
}
private final class AuthProtocol: URLProtocol {
    static let recorder = AuthRecorder()
    private let stateLock = NSLock()
    private var stopped = false
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { Self.recorder.receive(self) }
    override func stopLoading() { stateLock.lock(); stopped = true; stateLock.unlock() }
    func finish(_ status: Int, _ object: [String: Any]) {
        stateLock.lock(); let cancelled = stopped; stateLock.unlock()
        guard !cancelled else { return }
        let data = try! JSONSerialization.data(withJSONObject: object)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class SigningProfileTests: XCTestCase {
    func testExpiryFromEmbeddedProfile() throws {
        let expires = Date(timeIntervalSince1970: 1800000000)
        let xml = try PropertyListSerialization.data(fromPropertyList: ["ExpirationDate": expires], format: .xml, options: 0)
        let profile = Data([0xff, 0x00]) + xml + Data([0x01, 0xff])
        XCTAssertEqual(SigningMonitor.expiration(in: profile), expires)
        XCTAssertNil(SigningMonitor.expiration(in: Data("invalid".utf8)))
    }
}
