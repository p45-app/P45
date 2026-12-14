import XCTest
@testable import OpenBlue

final class DepartureScheduleTests: XCTestCase {
    private func info() throws -> [String: Any] {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "eu-ioniq5-status", withExtension: "json"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return object.object("resMsg").object("vehicleStatusInfo")
    }
    private func snapshot() throws -> DepartureScheduleSnapshot { try .parse(info()) }
    private func jsonData(_ value: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    }
    private func enabledDraft(hour: Int = 7, minute: Int = 30) -> DepartureDraft {
        DepartureDraft(enabled: true, hour: hour, minute: minute, days: [1, 2, 3, 4, 5], temperature: 23, defrost: true)
    }
    private func asInfo(_ payload: [String: Any]) -> [String: Any] {
        ["vehicleStatus": ["evStatus": ["reservChargeInfos": [
            "reservChargeInfo": ["reservChargeInfoDetail": payload.object("reservChargeInfo1")],
            "reserveChargeInfo2": ["reservChargeInfoDetail": payload.object("reservChargeInfo2")],
            "reservFlag": payload["reservFlag"]!, "offpeakPowerInfo": payload.object("offPeakPowerInfo")]]]]
    }
    func testCapturedSchedulesParseAndUntouchedSettingsSurvive() throws {
        let original = try snapshot()
        XCTAssertEqual(original.plans.count, 2)
        XCTAssertFalse(original.plans[0].active)
        XCTAssertEqual(original.plans[1].temperature, 14)
        XCTAssertEqual(original.plans[1].days, [9])
        let unchanged = try original.payload(editing: 0, draft: original.plans[0].draft)
        let updated = try original.payload(editing: 0, draft: enabledDraft())
        XCTAssertEqual(updated.number("reservFlag"), 0)
        XCTAssertEqual(updated.object("offPeakPowerInfo").number("offPeakPowerFlag"), 0)
        XCTAssertEqual(try jsonData(updated.object("offPeakPowerInfo")), try jsonData(unchanged.object("offPeakPowerInfo")))
        XCTAssertEqual(try jsonData(updated.object("reservChargeInfo2")), try jsonData(unchanged.object("reservChargeInfo2")))
        XCTAssertEqual(updated.object("reservChargeInfo2").object("reservFatcSet").object("airTemp")["value"] as? String, "17.0")
        XCTAssertEqual(Set(updated.keys), Set(["reservChargeInfo1", "reservChargeInfo2", "offPeakPowerInfo", "reservFlag"]))
    }
    func testDisableClimateKeepsDepartureAndChargeWindow() throws {
        let base = try snapshot()
        var payload = try base.payload(editing: 0, draft: enabledDraft())
        payload["reservFlag"] = 1
        var offPeak = payload.object("offPeakPowerInfo")
        offPeak["offPeakPowerFlag"] = 2
        offPeak["retainedOption"] = "unit-test"
        payload["offPeakPowerInfo"] = offPeak
        let active = try DepartureScheduleSnapshot.parse(asInfo(payload))
        var disabled = enabledDraft(hour: 23, minute: 59)
        disabled.enabled = false
        disabled.days = []
        let stopped = try active.payload(editing: 0, draft: disabled)
        XCTAssertEqual(stopped.object("reservChargeInfo1").flag("reservChargeSet"), true)
        XCTAssertEqual(stopped.object("reservChargeInfo1").object("reservFatcSet").flag("airCtrl"), false)
        XCTAssertEqual(try jsonData(stopped.object("reservChargeInfo1").object("reservInfo")),
            try jsonData(payload.object("reservChargeInfo1").object("reservInfo")))
        XCTAssertEqual(try jsonData(stopped.object("offPeakPowerInfo")), try jsonData(offPeak))
        XCTAssertEqual(stopped.number("reservFlag"), 1)
    }
    func testConfiguredSecondPlanRemainsUnchanged() throws {
        let original = try snapshot()
        var second = enabledDraft(hour: 16, minute: 45)
        second.temperature = 21.5
        second.days = [0, 6]
        let configured = try original.demoApplying(index: 1, draft: second)
        let before = try configured.payload(editing: 0, draft: configured.plans[0].draft)
        let after = try configured.payload(editing: 0, draft: enabledDraft())
        XCTAssertEqual(try jsonData(before.object("reservChargeInfo2")), try jsonData(after.object("reservChargeInfo2")))
        XCTAssertTrue(DepartureSubmission(recordID: nil, baseline: configured, index: 0, draft: enabledDraft())
            .verified(by: try .parse(asInfo(after))))
    }
    func testMidnightNoonAndSundayRoundTripWithoutUTCConversion() throws {
        for (hour, minute, wire, section) in [(0, 0, "1200", 0), (12, 0, "1200", 1), (23, 59, "1159", 1)] {
            var draft = enabledDraft(hour: hour, minute: minute)
            draft.days = [0, 6]
            let payload = try snapshot().payload(editing: 1, draft: draft)
            let clock = payload.object("reservChargeInfo2").object("reservInfo").object("time")
            XCTAssertEqual(clock["time"] as? String, wire)
            XCTAssertEqual(clock.number("timeSection"), Double(section))
            let read = try DepartureScheduleSnapshot.parse(asInfo(payload))
            XCTAssertEqual(read.plans[1].hour, hour)
            XCTAssertEqual(read.plans[1].minute, minute)
            XCTAssertEqual(read.plans[1].days, [0, 6])
        }
        XCTAssertEqual(DepartureWeekday.allCases.map(\.rawValue), [1, 2, 3, 4, 5, 6, 0])
    }
    func testIncompleteOrUnknownReadNeverDefaultsChargingSettings() throws {
        let original = try snapshot()
        let valid = try original.payload(editing: 0, draft: enabledDraft())
        for key in ["reservChargeInfo2", "offPeakPowerInfo", "reservFlag"] {
            var missing = valid
            missing.removeValue(forKey: key)
            XCTAssertThrowsError(try DepartureScheduleSnapshot.parse(asInfo(missingWithSafeFlag(missing))))
        }
        var invalid = valid
        var offPeak = invalid.object("offPeakPowerInfo")
        offPeak["offPeakPowerFlag"] = 99
        invalid["offPeakPowerInfo"] = offPeak
        XCTAssertThrowsError(try DepartureScheduleSnapshot.parse(asInfo(invalid)))
        var slot = valid.object("reservChargeInfo1")
        slot["reservInfo"] = ["day": [9], "time": ["time": "1261", "timeSection": 0]]
        invalid = valid; invalid["reservChargeInfo1"] = slot
        XCTAssertThrowsError(try DepartureScheduleSnapshot.parse(asInfo(invalid)))
    }
    private func missingWithSafeFlag(_ payload: [String: Any]) -> [String: Any] {
        // asInfo preserves a missing flag as NSNull rather than manufacturing zero.
        var value = payload
        if value["reservFlag"] == nil { value["reservFlag"] = NSNull() }
        return value
    }
    func testDraftValidationAndReadBackVerification() throws {
        let original = try snapshot()
        var draft = enabledDraft()
        for temperature in [16.5, 27.5, 22.1, Double.nan] {
            draft.temperature = temperature
            XCTAssertThrowsError(try original.payload(editing: 0, draft: draft))
        }
        draft = enabledDraft(); draft.days = []
        XCTAssertThrowsError(try original.payload(editing: 0, draft: draft))
        draft.days = [1, 1]
        XCTAssertThrowsError(try original.payload(editing: 0, draft: draft))
        draft = enabledDraft()
        let submitted = DepartureSubmission(recordID: nil, baseline: original, index: 0, draft: draft)
        XCTAssertFalse(submitted.verified(by: original))
        let applied = try original.demoApplying(index: 0, draft: draft)
        XCTAssertTrue(submitted.verified(by: applied))
        XCTAssertFalse(original.sameSettings(as: applied))
        var payload = try applied.payload(editing: 0, draft: draft)
        payload["reservFlag"] = 1
        XCTAssertFalse(submitted.verified(by: try .parse(asInfo(payload))))
        var disabled = draft
        disabled.enabled = false
        let disableRequest = DepartureSubmission(recordID: nil, baseline: applied, index: 0, draft: disabled)
        let disabledSnapshot = try applied.demoApplying(index: 0, draft: disabled)
        XCTAssertTrue(disableRequest.verified(by: disabledSnapshot))
        var unexpected = try disabledSnapshot.payload(editing: 0, draft: disabled)
        var slot = unexpected.object("reservChargeInfo1")
        var timing = slot.object("reservInfo")
        timing["time"] = ["time": "0830", "timeSection": 0]
        slot["reservInfo"] = timing
        unexpected["reservChargeInfo1"] = slot
        XCTAssertFalse(disableRequest.verified(by: try .parse(asInfo(unexpected))))
    }
    func testScheduleURLsAndPINValidation() {
        XCTAssertEqual(HyundaiEUClient.departureURL(vehicleID: "fixture").path, "/api/v2/spa/vehicles/fixture/ccs2/reservation/chargehvac")
        XCTAssertEqual(HyundaiEUClient.departurePINURL().path, "/api/v1/user/pin")
        XCTAssertTrue(HyundaiEUClient.validDeparturePIN("1234"))
        for value in ["", "123", "12345", "１２３４", "12a4", "1234 "] { XCTAssertFalse(HyundaiEUClient.validDeparturePIN(value)) }
    }
    private func client(_ replies: [DepartureHTTPReply]) -> HyundaiEUClient {
        DepartureHTTPProtocol.recorder.reset(replies)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DepartureHTTPProtocol.self]
        return HyundaiEUClient(http: URLSession(configuration: configuration),
            session: AccountSession(deviceID: "fixture-device", accessToken: "fixture-access", expiresAt: Date().addingTimeInterval(3600)))
    }
    private func statusReply(_ snapshotInfo: [String: Any]) throws -> DepartureHTTPReply {
        .init(data: try JSONSerialization.data(withJSONObject: ["retCode": "S", "resCode": "0000", "resMsg": snapshotInfo.object("vehicleStatus")]))
    }
    func testTransportUsesOnePINCheckAndCorrectVersionWithoutReplaying() async throws {
        let original = try snapshot()
        let api = client([try statusReply(info()), .init(data: Data(#"{"controlToken":"fixture-control"}"#.utf8)),
                          .init(data: Data(#"{"retCode":"S","resCode":"0000","msgId":""}"#.utf8))])
        let result = try await api.saveDeparture(Vehicle(id: "fixture", name: "Test", model: "IONIQ 5", protocolVersion: 0),
            index: 0, draft: enabledDraft(), expected: original, pin: "1234")
        XCTAssertNil(result.recordID)
        let requests = DepartureHTTPProtocol.recorder.requests
        XCTAssertEqual(requests.map(\.method), ["GET", "PUT", "POST"])
        XCTAssertEqual(requests.map(\.url.path), ["/api/v1/spa/vehicles/fixture/status", "/api/v1/user/pin", "/api/v2/spa/vehicles/fixture/ccs2/reservation/chargehvac"])
        XCTAssertEqual(requests[2].authorization, "Bearer fixture-control")
        XCTAssertEqual(requests[2].controlAuthorization, "Bearer fixture-control")
        let posted = try XCTUnwrap(JSONSerialization.jsonObject(with: requests[2].body) as? [String: Any])
        XCTAssertEqual(posted.object("offPeakPowerInfo").number("offPeakPowerFlag"), 0)
        XCTAssertFalse(result.verified(by: original))
    }
    func testChangedBaselineOrBadPINNeverPostsSchedule() async throws {
        let original = try snapshot()
        let changed = try original.demoApplying(index: 0, draft: enabledDraft())
        let changedInfo = asInfo(try changed.payload(editing: 0, draft: enabledDraft()))
        let vehicle = Vehicle(id: "fixture", name: "Test", model: "IONIQ 5", protocolVersion: 0)
        let api = client([try statusReply(changedInfo)])
        do { _ = try await api.saveDeparture(vehicle, index: 0, draft: enabledDraft(), expected: original, pin: "1234"); XCTFail("Overwrote changed settings") }
        catch {}
        XCTAssertEqual(DepartureHTTPProtocol.recorder.requests.count, 1)
        let rejectedPIN = client([try statusReply(info()), .init(data: Data(#"{"retCode":"F","resCode":"4002","resMsg":"private pin details"}"#.utf8))])
        do { _ = try await rejectedPIN.saveDeparture(vehicle, index: 0, draft: enabledDraft(), expected: original, pin: "1234"); XCTFail("Accepted bad PIN") }
        catch {
            XCTAssertTrue(error.localizedDescription.contains("SCHEDULE-PIN"))
            XCTAssertFalse(error.localizedDescription.contains("private"))
        }
        XCTAssertEqual(DepartureHTTPProtocol.recorder.requests.map(\.method), ["GET", "PUT"])
    }
    func testAmbiguousWriteReturnsPendingChangeAndDoesNotReplay() async throws {
        let original = try snapshot()
        let api = client([try statusReply(info()), .init(data: Data(#"{"controlToken":"fixture-control"}"#.utf8)),
                          .init(error: URLError(.timedOut))])
        do {
            _ = try await api.saveDeparture(Vehicle(id: "fixture", name: "Test", model: "IONIQ 5", protocolVersion: 0),
                index: 0, draft: enabledDraft(), expected: original, pin: "1234")
            XCTFail("Assumed failure or success after timeout")
        } catch let uncertain as DepartureWriteUncertain {
            XCTAssertEqual(uncertain.submission.draft, enabledDraft())
        }
        XCTAssertEqual(DepartureHTTPProtocol.recorder.requests.filter { $0.method == "POST" }.count, 1)
    }

    @MainActor
    func testControllerDoesNotConfirmAcceptedWriteUntilReadBackMatches() async throws {
        let original = try snapshot()
        let draft = enabledDraft()
        let applied = try original.demoApplying(index: 0, draft: draft)
        let cached = DepartureHTTPReply(data: try jsonData(["retCode": "S", "resCode": "0000", "resMsg": ["vehicleStatusInfo": info()]]))
        let api = client([cached, cached, try statusReply(info()),
            .init(data: Data(#"{"controlToken":"fixture-control"}"#.utf8)),
            .init(data: Data(#"{"retCode":"S","resCode":"0000","msgId":""}"#.utf8)),
            try statusReply(info()), try statusReply(asInfo(applied.payload(editing: 0, draft: draft)))])
        let store = CarStore(client: api)
        await store.select(Vehicle(id: "fixture", name: "Test", model: "IONIQ 5", protocolVersion: 0))
        await store.loadDepartureSchedule()
        let beforeClimate = store.status.climateOn
        await store.saveDepartureSchedule(index: 0, draft: draft, expected: try XCTUnwrap(store.departureSchedule), pin: "1234")
        XCTAssertEqual(store.departureState, .unverified)
        XCTAssertTrue(store.departureAwaitingVerification)
        XCTAssertEqual(store.status.climateOn, beforeClimate)
        let sends = DepartureHTTPProtocol.recorder.requests.count
        await store.saveDepartureSchedule(index: 0, draft: draft, expected: original, pin: "1234")
        XCTAssertEqual(DepartureHTTPProtocol.recorder.requests.count, sends)
        await store.loadDepartureSchedule(wake: true)
        XCTAssertEqual(store.departureState, .verified)
        XCTAssertFalse(store.departureAwaitingVerification)
        XCTAssertTrue(try XCTUnwrap(store.departureSchedule).matches(index: 0, draft: draft))
    }

    @MainActor
    func testControllerDemoPlansDoNotStartClimateOrCallHyundai() async throws {
        let api = client([])
        let store = CarStore(client: api)
        store.enterDemo()
        await store.loadDepartureSchedule()
        let baseline = try XCTUnwrap(store.departureSchedule)
        await store.saveDepartureSchedule(index: 1, draft: enabledDraft(), expected: baseline, pin: "")
        XCTAssertEqual(store.departureState, .verified)
        XCTAssertEqual(store.status.climateOn, false)
        XCTAssertTrue(DepartureHTTPProtocol.recorder.requests.isEmpty)
        await store.logout()
        XCTAssertNil(store.departureSchedule)
        XCTAssertEqual(store.departureState, .idle)
    }

    @MainActor
    func testControllerCanUseFreshReportedPlanAfterUncertainWrite() async throws {
        let original = try snapshot()
        let cached = DepartureHTTPReply(data: try jsonData(["retCode": "S", "resCode": "0000", "resMsg": ["vehicleStatusInfo": info()]]))
        let api = client([cached, cached, try statusReply(info()),
            .init(data: Data(#"{"controlToken":"fixture-control"}"#.utf8)),
            .init(error: URLError(.timedOut)), try statusReply(info())])
        let store = CarStore(client: api)
        await store.select(Vehicle(id: "fixture", name: "Test", model: "IONIQ 5", protocolVersion: 0))
        await store.loadDepartureSchedule()
        await store.saveDepartureSchedule(index: 0, draft: enabledDraft(), expected: original, pin: "1234")
        XCTAssertEqual(store.departureState, .unverified)
        XCTAssertFalse(store.canUseReportedDeparturePlan)
        await store.loadDepartureSchedule(wake: true)
        XCTAssertTrue(store.canUseReportedDeparturePlan)
        store.useReportedDeparturePlan()
        XCTAssertFalse(store.departureAwaitingVerification)
        XCTAssertEqual(store.departureState, .idle)
        XCTAssertEqual(DepartureHTTPProtocol.recorder.requests.filter { $0.method == "POST" }.count, 1)
    }
}

private struct DepartureHTTPReply {
    var status = 200
    var data = Data()
    var error: URLError?
}
private struct DepartureCapturedRequest {
    let url: URL
    let method: String
    let body: Data
    let authorization: String?
    let controlAuthorization: String?
}
private final class DepartureHTTPRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var replies = [DepartureHTTPReply]()
    private var captured = [DepartureCapturedRequest]()
    var requests: [DepartureCapturedRequest] { lock.lock(); defer { lock.unlock() }; return captured }
    func reset(_ replies: [DepartureHTTPReply]) { lock.lock(); defer { lock.unlock() }; self.replies = replies; captured = [] }
    func take(_ request: URLRequest) -> DepartureHTTPReply {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 2048)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                body.append(contentsOf: buffer.prefix(count))
            }
        }
        lock.lock(); defer { lock.unlock() }
        captured.append(DepartureCapturedRequest(url: request.url!, method: request.httpMethod ?? "GET", body: body,
            authorization: request.value(forHTTPHeaderField: "Authorization"), controlAuthorization: request.value(forHTTPHeaderField: "AuthorizationCCSP")))
        return replies.isEmpty ? DepartureHTTPReply(error: URLError(.resourceUnavailable)) : replies.removeFirst()
    }
}
private final class DepartureHTTPProtocol: URLProtocol {
    static let recorder = DepartureHTTPRecorder()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let reply = Self.recorder.take(request)
        if let error = reply.error { client?.urlProtocol(self, didFailWithError: error); return }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
