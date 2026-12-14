import XCTest
@testable import OpenBlue

final class RefreshTests: XCTestCase {
    private func response(live: Bool, battery: Int) throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "eu-ioniq5-status", withExtension: "json"))
        let captured = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var info = captured.object("resMsg").object("vehicleStatusInfo")
        var status = info.object("vehicleStatus")
        var ev = status.object("evStatus")
        ev["batteryStatus"] = battery
        status["evStatus"] = ev
        if live { status["time"] = "20261105181400" }
        info["vehicleStatus"] = status
        return try JSONSerialization.data(withJSONObject: ["retCode": "S", "resCode": "0000",
            "resMsg": live ? status : ["vehicleStatusInfo": info]])
    }

    private func client(_ replies: [RefreshReply]) -> HyundaiEUClient {
        RefreshProtocol.recorder.reset(replies)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RefreshProtocol.self]
        return HyundaiEUClient(http: URLSession(configuration: config),
            session: AccountSession(deviceID: "fixture-device", accessToken: "fixture-token", expiresAt: Date().addingTimeInterval(3600)))
    }

    private func isolatedDefaults() throws -> UserDefaults {
        let name = "p45.activation.tests.\(UUID().uuidString)"
        let values = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { values.removePersistentDomain(forName: name) }
        return values
    }

    private func vehicleList() throws -> Data {
        try JSONSerialization.data(withJSONObject: ["retCode": "S", "resMsg": ["vehicles": [
            ["vehicleId": "fixture", "nickname": "Test", "vehicleName": "IONIQ 5", "ccuCCS2ProtocolSupport": 0]]]])
    }

    @MainActor
    func testOpeningOldStatusWakesOnceAndManualPullJoinsIt() async throws {
        let started = expectation(description: "Automatic live read started")
        let api = client([.data(try vehicleList()), .data(try response(live: false, battery: 30)), .hold(try response(live: true, battery: 42), started)])
        let store = CarStore(client: api, defaults: try isolatedDefaults())
        await store.restore()
        let automatic = Task { @MainActor in await store.becameActive() }
        await fulfillment(of: [started], timeout: 2)
        let manual = Task { @MainActor in await store.refreshFromUser() }
        automatic.cancel() // A SwiftUI lifecycle task change must not cancel this read.
        await Task.yield()
        RefreshProtocol.recorder.release()
        await automatic.value
        await manual.value
        XCTAssertEqual(store.status.battery, 42)
        XCTAssertNil(store.error)
        XCTAssertEqual(RefreshProtocol.recorder.paths.filter { $0.hasSuffix("/status") }.count, 1)
        XCTAssertEqual(RefreshProtocol.recorder.paths.count, 3)
    }

    @MainActor
    func testOpeningFreshCachedStatusDoesNotWake() async throws {
        let now = Date()
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier: "Europe/Oslo")
        formatter.dateFormat = "yyyyMMddHHmmss"
        let fresh = try JSONSerialization.data(withJSONObject: ["retCode": "S", "resCode": "0000",
            "resMsg": ["vehicleStatusInfo": ["vehicleStatus": ["time": formatter.string(from: now), "doorLock": 1]]]])
        let api = client([.data(try vehicleList()), .data(fresh)])
        let store = CarStore(client: api, defaults: try isolatedDefaults())
        await store.restore()
        await store.becameActive(now: now)
        XCTAssertEqual(RefreshProtocol.recorder.paths.count, 2)
        XCTAssertFalse(store.busy)
    }

    @MainActor
    func testShortAbsenceReadsCachedStatusWithoutAnotherWake() async throws {
        let now = Date()
        let api = client([.data(try vehicleList()), .data(try response(live: false, battery: 30)), .data(try response(live: true, battery: 42)),
                          .data(try response(live: false, battery: 30))])
        let store = CarStore(client: api, defaults: try isolatedDefaults())
        await store.restore()
        await store.becameActive(now: now)
        store.enteredBackground(now: now)
        await store.becameActive(now: now.addingTimeInterval(60))
        XCTAssertEqual(RefreshProtocol.recorder.paths.filter { $0.hasSuffix("/status") }.count, 1)
        XCTAssertEqual(RefreshProtocol.recorder.paths.filter { $0.hasSuffix("/latest") }.count, 2)
        XCTAssertEqual(store.status.battery, 42)
    }

    @MainActor
    func testBackgroundDuringCachedReadPreventsAutomaticWake() async throws {
        let now = Date()
        let started = expectation(description: "Cached read started")
        let api = client([.data(try vehicleList()), .data(try response(live: false, battery: 30)), .hold(try response(live: false, battery: 31), started)])
        let store = CarStore(client: api, defaults: try isolatedDefaults())
        await store.restore()
        let opening = Task { @MainActor in await store.becameActive(now: now.addingTimeInterval(3)) }
        await fulfillment(of: [started], timeout: 2)
        store.enteredBackground(now: now.addingTimeInterval(4))
        RefreshProtocol.recorder.release()
        await opening.value
        XCTAssertFalse(store.busy)
        XCTAssertEqual(RefreshProtocol.recorder.paths.filter { $0.hasSuffix("/status") }.count, 0)
    }

    @MainActor
    func testLiveReadKeepsOdometerButVehicleChangeClearsIt() async throws {
        let live = try response(live: true, battery: 42)
        let secondCar = try JSONSerialization.data(withJSONObject: ["retCode": "S", "resCode": "0000",
            "resMsg": ["vehicleStatusInfo": ["vehicleStatus": ["time": "20261105181400", "doorLock": 1]]]])
        let api = client([.data(try response(live: false, battery: 30)), .data(live), .data(secondCar)])
        let store = CarStore(client: api)
        await store.select(Vehicle(id: "first", name: "First", model: "IONIQ 5", protocolVersion: 0))
        XCTAssertEqual(store.status.odometerKM, 32673.6)
        await store.refresh(wake: true)
        XCTAssertEqual(store.status.battery, 42)
        XCTAssertEqual(store.status.odometerKM, 32673.6)
        await store.select(Vehicle(id: "second", name: "Second", model: "IONIQ 5", protocolVersion: 0))
        XCTAssertNil(store.status.odometerKM)
        XCTAssertNil(store.error)
    }

    @MainActor
    func testOlderCachedReadCanSupplyOdometerWithoutRegressingLiveStatus() async throws {
        let first = try JSONSerialization.data(withJSONObject: ["retCode": "S", "resCode": "0000",
            "resMsg": ["vehicleStatusInfo": ["vehicleStatus": ["time": "20261105181400", "doorLock": 1]]]])
        let api = client([.data(first), .data(try response(live: false, battery: 30))])
        let store = CarStore(client: api)
        await store.select(Vehicle(id: "first", name: "First", model: "IONIQ 5", protocolVersion: 0))
        let latestTimestamp = store.status.reportedAt
        XCTAssertNil(store.status.odometerKM)
        await store.refresh()
        XCTAssertEqual(store.status.odometerKM, 32673.6)
        XCTAssertEqual(store.status.reportedAt, latestTimestamp)
        XCTAssertNil(store.status.battery)
        XCTAssertEqual(store.status.locked, true)
    }

    @MainActor
    func testCancelledReadPreservesSnapshotWithoutAnAlert() async throws {
        let api = client([.data(try response(live: false, battery: 30)), .error(URLError(.cancelled))])
        let store = CarStore(client: api)
        await store.select(Vehicle(id: "fixture", name: "Test", model: "IONIQ 5", protocolVersion: 0))
        let before = store.status
        let lastRead = store.lastStatusReadAt
        await store.refresh(wake: true)
        XCTAssertNil(store.error)
        XCTAssertFalse(store.statusReadFailed)
        XCTAssertFalse(store.busy)
        XCTAssertEqual(store.status, before)
        XCTAssertEqual(store.lastStatusReadAt, lastRead)
    }

    @MainActor
    func testRealNetworkFailureStillReachesTheUser() async throws {
        let api = client([.data(try response(live: false, battery: 30)), .error(URLError(.networkConnectionLost))])
        let store = CarStore(client: api)
        await store.select(Vehicle(id: "fixture", name: "Test", model: "IONIQ 5", protocolVersion: 0))
        await store.refresh(wake: true)
        XCTAssertNotNil(store.error)
        XCTAssertTrue(store.statusReadFailed)
        XCTAssertFalse(store.busy)
        XCTAssertEqual(store.status.battery, 30)
    }

    @MainActor
    func testUserRefreshSurvivesCallerCancellationAndCoalescesPulls() async throws {
        let started = expectation(description: "Live request started")
        let api = client([.data(try response(live: false, battery: 30)),
            .hold(try response(live: true, battery: 42), started)])
        let store = CarStore(client: api)
        await store.select(Vehicle(id: "fixture", name: "Test", model: "IONIQ 5", protocolVersion: 0))
        let first = Task { @MainActor in await store.refreshFromUser() }
        await fulfillment(of: [started], timeout: 2)
        let second = Task { @MainActor in await store.refreshFromUser() }
        first.cancel()
        await Task.yield()
        XCTAssertTrue(store.busy)
        RefreshProtocol.recorder.release()
        await first.value
        await second.value
        XCTAssertEqual(store.status.battery, 42)
        XCTAssertNil(store.error)
        XCTAssertFalse(store.busy)
        XCTAssertEqual(RefreshProtocol.recorder.paths.filter { $0.hasSuffix("/status") }.count, 1)
    }

    @MainActor
    func testPullWaitsForCachedReadRatherThanBeingDropped() async throws {
        let cachedStarted = expectation(description: "Cached read started")
        let api = client([.data(try response(live: false, battery: 30)),
            .hold(try response(live: false, battery: 31), cachedStarted),
            .data(try response(live: true, battery: 42))])
        let store = CarStore(client: api)
        await store.select(Vehicle(id: "fixture", name: "Test", model: "IONIQ 5", protocolVersion: 0))
        let cached = Task { @MainActor in await store.refresh(silent: true) }
        await fulfillment(of: [cachedStarted], timeout: 2)
        let pull = Task { @MainActor in await store.refreshFromUser() }
        await Task.yield()
        XCTAssertFalse(RefreshProtocol.recorder.paths.contains { $0.hasSuffix("/status") })
        RefreshProtocol.recorder.release()
        await cached.value
        await pull.value
        XCTAssertEqual(store.status.battery, 42)
        XCTAssertNil(store.error)
        XCTAssertFalse(store.busy)
        XCTAssertEqual(RefreshProtocol.recorder.paths.filter { $0.hasSuffix("/status") }.count, 1)
    }
}

private enum RefreshReply {
    case data(Data), error(URLError), hold(Data, XCTestExpectation)
}
private final class RefreshRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var replies = [RefreshReply]()
    private var requestedPaths = [String]()
    private var held: (RefreshProtocol, Data)?
    var paths: [String] { lock.lock(); defer { lock.unlock() }; return requestedPaths }
    func reset(_ replies: [RefreshReply]) {
        lock.lock(); defer { lock.unlock() }
        self.replies = replies
        requestedPaths = []
        held = nil
    }
    func receive(_ loader: RefreshProtocol) {
        lock.lock()
        requestedPaths.append(loader.request.url!.path)
        let reply = replies.isEmpty ? .error(URLError(.resourceUnavailable)) : replies.removeFirst()
        if case let .hold(data, started) = reply {
            held = (loader, data)
            lock.unlock()
            started.fulfill()
            return
        }
        lock.unlock()
        switch reply {
        case .data(let data): loader.finish(data)
        case .error(let error): loader.client?.urlProtocol(loader, didFailWithError: error)
        case .hold: break
        }
    }
    func release() {
        lock.lock()
        let pending = held
        held = nil
        lock.unlock()
        if let (loader, data) = pending { loader.finish(data) }
    }
}
private final class RefreshProtocol: URLProtocol {
    static let recorder = RefreshRecorder()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { Self.recorder.receive(self) }
    override func stopLoading() {}
    func finish(_ data: Data) {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}
