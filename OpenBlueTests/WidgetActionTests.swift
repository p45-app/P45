import XCTest
@testable import OpenBlue

final class WidgetActionTests: XCTestCase {
    private func cached(locked: Bool?, climate: Bool? = false, target: Double = 23, age: TimeInterval = -10, live: Bool = false) throws -> Data {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Europe/Oslo")
        formatter.dateFormat = "yyyyMMddHHmmss"
        var state: [String: Any] = ["time": formatter.string(from: Date().addingTimeInterval(age)),
            "airTemp": ["value": String(format: "%02XH", Int((target - 14) * 2)), "unit": 0],
            "evStatus": ["batteryStatus": 62]]
        if let locked { state["doorLock"] = locked ? 1 : 0 }
        if let climate { state["airCtrlOn"] = climate ? 1 : 0 }
        return try JSONSerialization.data(withJSONObject: ["retCode": "S", "resMsg": live ? state : ["vehicleStatusInfo": ["vehicleStatus": state]]])
    }
    private var cars: ActionReply { .json(["retCode": "S", "resMsg": ["vehicles": [["vehicleId": "fixture", "nickname": "Test", "vehicleName": "IONIQ 5", "ccuCCS2ProtocolSupport": 0]]]]) }
    private var accepted: ActionReply { .json(["retCode": "S", "msgId": "command-1"]) }
    private var confirmed: ActionReply { .json(["resMsg": [["recordId": "command-1", "result": "success"]]]) }

    @MainActor
    private func setup(_ replies: [ActionReply], authentication: @escaping () async throws -> Bool = { true }) async throws -> (CarStore, WidgetActionCoordinator, WidgetSnapshotStorage) {
        ActionProtocol.recorder.reset([cars] + replies)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ActionProtocol.self]
        let client = HyundaiEUClient(http: URLSession(configuration: config),
            session: AccountSession(deviceID: "fixture-device", accessToken: "fixture-token", expiresAt: Date().addingTimeInterval(3600)),
            commandPollInterval: .zero)
        let store = CarStore(client: client, unlockAuthentication: authentication, widgetPublication: { _ in })
        await store.restore()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let storage = WidgetSnapshotStorage(directory: directory)
        return (store, WidgetActionCoordinator(store: store, storage: { storage }, publish: { _ in }), storage)
    }

    @MainActor
    func testOldWidgetLockAndUnlockActionsNeverAuthenticateOrSend() async throws {
        var attempts = 0
        let (_, worker, _) = try await setup([.data(cached(locked: true))], authentication: { attempts += 1; return true })
        for action in [WidgetAction.lock, .unlock] {
            for foreground in [true, false] {
                let result = await worker.run(action, vehicleID: "fixture", demo: false, foreground: foreground)
                XCTAssertEqual(result, .foregroundRequired)
            }
        }
        XCTAssertEqual(attempts, 0)
        XCTAssertTrue(ActionProtocol.recorder.posts.isEmpty)
    }

    @MainActor
    func testRefreshReadsAndCannotReplayOldUnlock() async throws {
        for state: Bool? in [nil, false, true] {
            let (_, worker, storage) = try await setup([.data(cached(locked: state)), .data(cached(locked: true, age: 0, live: true))])
            let receipt = WidgetActivity(action: .unlock, vehicleID: "fixture", phase: .unverified, startedAt: Date())
            try WidgetActionReceiptStorage(directory: storage.directory).save(receipt)
            let outcome = await worker.run(.refreshStatus, vehicleID: "fixture", demo: false, foreground: false)
            XCTAssertEqual(outcome, .finished)
            XCTAssertTrue(ActionProtocol.recorder.posts.isEmpty)
        }
    }

    @MainActor
    func testUnknownLockAndWrongVehicleCannotSendACommand() async throws {
        let (_, worker, _) = try await setup([.data(cached(locked: nil))])
        _ = await worker.run(.lock, vehicleID: "fixture", demo: false, foreground: false)
        _ = await worker.run(.winter, vehicleID: "not-owned", demo: false, foreground: false)
        XCTAssertEqual(ActionProtocol.recorder.posts.count, 0)
    }

    @MainActor
    func testUnlockRequiresForegroundAndDeviceAuthentication() async throws {
        var attempts = 0
        let (store, worker, _) = try await setup([.data(cached(locked: true))], authentication: { attempts += 1; return false })
        let background = await worker.run(.unlock, vehicleID: "fixture", demo: false, foreground: false)
        XCTAssertEqual(background, .foregroundRequired)
        XCTAssertEqual(attempts, 0)
        await store.toggleLock()
        XCTAssertEqual(attempts, 1)
        XCTAssertEqual(ActionProtocol.recorder.posts.count, 0)
        XCTAssertEqual(store.status.locked, true)
    }

    @MainActor
    func testAuthenticatedUnlockSendsOneExplicitOpenAction() async throws {
        var attempts = 0
        let (store, _, _) = try await setup([.data(cached(locked: true)), accepted, confirmed, .data(cached(locked: false, age: 1))],
            authentication: { attempts += 1; return true })
        await store.toggleLock()
        XCTAssertEqual(attempts, 1)
        XCTAssertEqual(ActionProtocol.recorder.posts.count, 1)
        XCTAssertEqual(ActionProtocol.recorder.posts.first?.body["action"] as? String, "open")
        XCTAssertEqual(store.status.locked, false)
    }

    @MainActor
    func testWinterUsesTheCurrentSavedPresetIncludingHeatingOptions() async throws {
        let defaults = UserDefaults.standard
        let before = defaults.object(forKey: ClimatePresets.storageKey)
        addTeardownBlock { if let before { defaults.set(before, forKey: ClimatePresets.storageKey) } else { defaults.removeObject(forKey: ClimatePresets.storageKey) } }
        let (store, worker, storage) = try await setup([.data(cached(locked: true)), accepted, confirmed,
            .data(cached(locked: true, climate: true, target: 24.5, age: 1))])
        store.savePreset(ClimatePreset(temperature: 24.5, defrost: true, heatedWheel: true, heatedRear: false), season: .winter)
        _ = await worker.run(.winter, vehicleID: "fixture", demo: false, foreground: false)
        let post = try XCTUnwrap(ActionProtocol.recorder.posts.first)
        XCTAssertEqual(post.body["tempCode"] as? String, "15H")
        XCTAssertEqual(post.body.object("options")["heating1"] as? Int, 3)
        XCTAssertEqual(post.body.object("options")["defrost"] as? Bool, true)
        XCTAssertEqual(WidgetActionReceiptStorage(directory: storage.directory).load()?.phase, .confirmed)
        XCTAssertEqual(WidgetControl.resolve(store.widgetSnapshot, small: true, favorite: .winter, now: Date()).last?.action, .stopClimate)
    }

    @MainActor
    func testStopCannotTurnIntoStartIfClimateAlreadyStoppedElsewhere() async throws {
        let (_, worker, _) = try await setup([.data(cached(locked: true, climate: true, age: -600)),
            .data(cached(locked: true, climate: false, age: 0, live: true))])
        _ = await worker.run(.stopClimate, vehicleID: "fixture", demo: false, foreground: false)
        XCTAssertEqual(ActionProtocol.recorder.posts.count, 0)
    }

    @MainActor
    func testDemoContextNeverControlsConnectedRealCar() async throws {
        let (_, worker, _) = try await setup([.data(cached(locked: false))])
        _ = await worker.run(.lock, vehicleID: "fixture", demo: true, foreground: false)
        XCTAssertEqual(ActionProtocol.recorder.posts.count, 0)
    }

    @MainActor
    func testTimeoutIsDurableAndCannotBeReplayedAfterCoordinatorRestart() async throws {
        let (store, worker, storage) = try await setup([.data(cached(locked: false, climate: true)), .error(URLError(.timedOut))])
        _ = await worker.run(.stopClimate, vehicleID: "fixture", demo: false, foreground: false)
        XCTAssertEqual(WidgetActionReceiptStorage(directory: storage.directory).load()?.phase, .unverified)
        let second = WidgetActionCoordinator(store: store, storage: { storage }, publish: { _ in })
        let result = await second.run(.stopClimate, vehicleID: "fixture", demo: false, foreground: false)
        XCTAssertEqual(result, .reviewRequired)
        XCTAssertEqual(ActionProtocol.recorder.posts.count, 1)
        XCTAssertEqual(store.status.locked, false)
    }

    @MainActor
    func testManualLockWaitsForNewReportBeforeDisplayingLock() async throws {
        let old = try cached(locked: false)
        let (store, _, _) = try await setup([.data(old), accepted, confirmed, .data(old)])
        await store.toggleLock()
        XCTAssertEqual(store.widgetActivity?.phase, .unverified)
        XCTAssertEqual(store.widgetSnapshot.lockSymbol(at: Date()), "questionmark.circle")
    }

    @MainActor
    func testOverlappingTapsShareOneExecutionAndMarkerPrecedesPOST() async throws {
        let started = expectation(description: "POST started")
        let (store, worker, storage) = try await setup([.data(cached(locked: false, climate: true)),
            .hold(["retCode": "S", "msgId": "command-1"], started), confirmed, .data(cached(locked: false, climate: false, age: 1))])
        let first = Task { @MainActor in await worker.run(.stopClimate, vehicleID: "fixture", demo: false, foreground: false) }
        await fulfillment(of: [started], timeout: 2)
        XCTAssertEqual(WidgetActionReceiptStorage(directory: storage.directory).load()?.phase, .sending)
        _ = await worker.run(.stopClimate, vehicleID: "fixture", demo: false, foreground: false)
        ActionProtocol.recorder.release()
        _ = await first.value
        XCTAssertEqual(ActionProtocol.recorder.posts.count, 1)
        XCTAssertEqual(store.status.climateOn, false)
    }

    @MainActor
    func testReceiptWriteFailurePreventsPhysicalCommand() async throws {
        let (store, _, storage) = try await setup([.data(cached(locked: false, climate: true))])
        let nonDirectory = try XCTUnwrap(storage.directory).appendingPathComponent("not-directory")
        try Data().write(to: nonDirectory)
        let worker = WidgetActionCoordinator(store: store, storage: { WidgetSnapshotStorage(directory: nonDirectory) }, publish: { _ in })
        _ = await worker.run(.stopClimate, vehicleID: "fixture", demo: false, foreground: false)
        XCTAssertEqual(ActionProtocol.recorder.posts.count, 0)
    }
}

private enum ActionReply { case json([String: Any]), data(Data), error(URLError), hold([String: Any], XCTestExpectation) }
private struct ActionRequest { let request: URLRequest; let body: [String: Any] }
private final class ActionRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var replies = [ActionReply]()
    private var requests = [ActionRequest]()
    private var held: (ActionProtocol, [String: Any])?
    var posts: [ActionRequest] { lock.lock(); defer { lock.unlock() }; return requests.filter { $0.request.httpMethod == "POST" } }
    func reset(_ replies: [ActionReply]) { lock.lock(); defer { lock.unlock() }; self.replies = replies; requests = []; held = nil }
    func receive(_ loader: ActionProtocol) {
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
        requests.append(ActionRequest(request: loader.request, body: (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]))
        let reply = replies.isEmpty ? .error(URLError(.resourceUnavailable)) : replies.removeFirst()
        if case let .hold(object, started) = reply { held = (loader, object); lock.unlock(); started.fulfill(); return }
        lock.unlock()
        switch reply {
        case .json(let object): loader.finish(try! JSONSerialization.data(withJSONObject: object))
        case .data(let data): loader.finish(data)
        case .error(let error): loader.client?.urlProtocol(loader, didFailWithError: error)
        case .hold: break
        }
    }
    func release() { lock.lock(); let pending = held; held = nil; lock.unlock(); if let (loader, object) = pending { loader.finish(try! JSONSerialization.data(withJSONObject: object)) } }
}
private final class ActionProtocol: URLProtocol {
    static let recorder = ActionRecorder()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { Self.recorder.receive(self) }
    override func stopLoading() {}
    func finish(_ data: Data) {
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}
