import XCTest
@testable import OpenBlue

final class ProtocolTests: XCTestCase {
    func testClimateButtonsWaitForActualOnAndOnlyActivateTheirOwnFavorite() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let run = ClimateRun(preset: .winter, season: .winter, sentAt: now)
        var status = VehicleStatus(climateOn: false, cabinTarget: 23, reportedAt: now)
        for display in [ClimateDisplayState.starting, .waitingForOn, .stopping, .waitingForOff] {
            let button = ClimateButtonPresentation.resolve(display: display, status: status, run: run, preset: .winter, favorite: .winter)
            XCTAssertTrue(button.showsProgress)
            XCTAssertFalse(button.animatesActivity)
            XCTAssertTrue(button.preventsStart)
        }
        status.climateOn = true
        let editedWhileWaiting = ClimateButtonPresentation.resolve(display: .waitingForOn, status: status, run: run, preset: .summer)
        XCTAssertEqual(editedWhileWaiting.phase, .waitingForOn)
        XCTAssertFalse(editedWhileWaiting.animatesActivity)
        let active = ClimateButtonPresentation.resolve(display: .on, status: status, run: run, preset: .winter, favorite: .winter)
        XCTAssertTrue(active.animatesActivity)
        XCTAssertEqual(active.title, "Winter climate on")
        // Even identical preset values must not mark both seasonal buttons active.
        let other = ClimateButtonPresentation.resolve(display: .on, status: status, run: run, preset: .winter, favorite: .summer)
        XCTAssertEqual(other.phase, .ready)
        XCTAssertFalse(other.animatesActivity)
    }

    func testClimateButtonsDoNotAnimateOldMissingOrMismatchedReports() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let run = ClimateRun(preset: .summer, season: .summer, sentAt: now)
        var status = VehicleStatus(climateOn: true, cabinTarget: 20, reportedAt: now)
        let stale = ClimateButtonPresentation.resolve(display: .staleOn, status: status, run: run, preset: .summer)
        XCTAssertEqual(stale.phase, .stale)
        XCTAssertFalse(stale.animatesActivity)
        XCTAssertFalse(stale.preventsStart)
        for display in [ClimateDisplayState.off, .staleOff, .unknown] {
            XCTAssertFalse(ClimateButtonPresentation.resolve(display: display, status: status, run: run, preset: .summer).animatesActivity)
        }
        status.cabinTarget = 23
        XCTAssertEqual(ClimateButtonPresentation.resolve(display: .on, status: status, run: run, preset: .summer).phase, .ready)
        status.cabinTarget = 20
        status.reportedAt = now.addingTimeInterval(-30)
        XCTAssertFalse(ClimateButtonPresentation.resolve(display: .on, status: status, run: run, preset: .summer).animatesActivity)
        status.reportedAt = now
        status.cabinTarget = nil
        XCTAssertFalse(ClimateButtonPresentation.resolve(display: .on, status: status, run: run, preset: .summer).animatesActivity)
        XCTAssertEqual(ClimateButtonPresentation.resolve(display: .on, status: status, run: nil, preset: .summer).phase, .ready)
    }

    func testCustomClimateTemperatureDoesNotInventHeatingOrCoolingMode() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for temperature in [14.0, 22, 31.5] {
            var preset = ClimatePreset.summer
            preset.temperature = temperature
            let run = ClimateRun(preset: preset, season: nil, sentAt: now)
            let status = VehicleStatus(climateOn: true, cabinTarget: temperature, reportedAt: now)
            let button = ClimateButtonPresentation.resolve(display: .on, status: status, run: run, preset: preset)
            XCTAssertTrue(button.animatesActivity)
            XCTAssertEqual(button.title, "Climate on")
            XCTAssertNil(button.season)
        }
    }

    func testFreshnessBoundariesAndMissingStatus() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(StatusAge.resolve(now.addingTimeInterval(-299), now: now), .fresh)
        XCTAssertEqual(StatusAge.resolve(now.addingTimeInterval(-300), now: now), .aging)
        XCTAssertEqual(StatusAge.resolve(now.addingTimeInterval(-1799), now: now), .aging)
        XCTAssertEqual(StatusAge.resolve(now.addingTimeInterval(-1800), now: now), .old)
        XCTAssertEqual(StatusAge.resolve(nil, now: now), .unknown)
        XCTAssertEqual(StatusAge.resolve(now.addingTimeInterval(300), now: now), .unknown)

    }

    func testPanelsDistinguishOpenClosedAndUnknown() {
        let status = VehicleStatus.parse(["vehicleStatus": [
            "doorOpen": ["frontLeft": 1, "frontRight": 0, "backLeft": 0, "backRight": 0],
            "hoodOpen": false, "trunkOpen": true
        ]])
        XCTAssertTrue(status.panels.complete)
        XCTAssertEqual(status.panels.open, [.frontLeft, .tailgate])
        XCTAssertEqual(status.panels[.hood], false)
        let missing = VehicleStatus.parse([:]).panels
        XCTAssertFalse(missing.complete)
        XCTAssertNil(missing[.hood])
        XCTAssertNotEqual(missing.summary, "Doors and hatches closed")
        XCTAssertNil(VehicleStatus.parse(["vehicleStatus": ["hoodOpen": 255]]).panels[.hood])
    }

    func testDoorIndicatorNeverTreatsMissingReportsAsClosed() {
        let missing = CarPanels()
        for panel in CarPanel.allCases { XCTAssertEqual(missing.state(of: panel), .unknown) }
        XCTAssertTrue(missing.accessibilitySummary.contains("Front left door: unknown"))
        XCTAssertTrue(missing.accessibilitySummary.contains("Tailgate: unknown"))
        let mixed = CarPanels(frontLeft: true, frontRight: false, rearLeft: nil,
                              rearRight: false, hood: false, tailgate: true)
        XCTAssertEqual(mixed.state(of: .frontLeft), .open)
        XCTAssertEqual(mixed.state(of: .frontRight), .closed)
        XCTAssertEqual(mixed.state(of: .rearLeft), .unknown)
        XCTAssertEqual(mixed.state(of: .tailgate), .open)
        XCTAssertEqual(mixed.open, [.frontLeft, .tailgate])
        XCTAssertTrue(mixed.accessibilitySummary.contains("Tailgate: open"))
        XCTAssertFalse(mixed.complete)
        XCTAssertEqual(VehicleStatus.demo.panels.summary, "Doors and hatches closed")
    }

    func testEuropeanHeatingCombinations() throws {
        for (wheel, rear, expected) in [(false, false, 0), (false, true, 2), (true, false, 3), (true, true, 4)] {
            let payload = try HyundaiEUClient.climatePayload(temperature: 23, defrost: true, heatedWheel: wheel, heatedRear: rear)
            XCTAssertEqual(payload.object("options")["heating1"] as? Int, expected)
            XCTAssertEqual(payload["tempCode"] as? String, "12H")
            XCTAssertNil(payload["seatClimateInfo"])
            XCTAssertNil(payload["seatHeaterVentCMD"])
        }
    }

    func testPresetsPersistAndRejectInvalidTemperature() throws {
        let name = "p45.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var presets = ClimatePresets.load(from: defaults)
        XCTAssertEqual(presets.winter, .winter)
        XCTAssertEqual(presets.summer, .summer)
        presets.summer.temperature = 21.5
        presets.winter.heatedRear = false
        try presets.save(to: defaults)
        XCTAssertEqual(ClimatePresets.load(from: defaults), presets)
        var invalid = presets
        invalid.summer.temperature = 32
        XCTAssertThrowsError(try invalid.save(to: defaults))
        XCTAssertEqual(ClimatePresets.load(from: defaults), presets)
        defaults.set(Data("broken-json".utf8), forKey: ClimatePresets.storageKey)
        XCTAssertEqual(ClimatePresets.load(from: defaults), ClimatePresets())
    }

    func testReportedSteeringHeatIsNotInferredFromRequestedPreset() {
        XCTAssertEqual(VehicleStatus.parse(["vehicleStatus": ["steerWheelHeat": 1]]).heatedWheel, true)
        XCTAssertEqual(VehicleStatus.parse(["vehicleStatus": ["steerWheelHeat": 2]]).heatedWheel, false)
        XCTAssertNil(VehicleStatus.parse([:]).heatedWheel)
        XCTAssertNil(VehicleStatus.parse(["vehicleStatus": ["steerWheelHeat": 99]]).heatedWheel)
    }

    func testClimateStateDistinguishesFreshStaleAndPending() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var status = VehicleStatus(climateOn: true, reportedAt: now.addingTimeInterval(-20))
        XCTAssertEqual(ClimateDisplayState.resolve(status: status, readFailed: false, pending: nil, acknowledged: false, now: now), .on)
        status.reportedAt = now.addingTimeInterval(-120)
        XCTAssertEqual(ClimateDisplayState.resolve(status: status, readFailed: false, pending: nil, acknowledged: false, now: now), .staleOn)
        status.reportedAt = now
        XCTAssertEqual(ClimateDisplayState.resolve(status: status, readFailed: true, pending: nil, acknowledged: false, now: now), .staleOn)
        XCTAssertEqual(ClimateDisplayState.resolve(status: status, readFailed: false, pending: false, acknowledged: false, now: now), .stopping)
        XCTAssertEqual(ClimateDisplayState.resolve(status: status, readFailed: false, pending: false, acknowledged: true, now: now), .waitingForOff)
        status.climateOn = false
        XCTAssertEqual(ClimateDisplayState.resolve(status: status, readFailed: false, pending: nil, acknowledged: false, now: now), .off)
        XCTAssertEqual(ClimateDisplayState.resolve(status: status, readFailed: false, pending: true, acknowledged: false, now: now), .starting)
        XCTAssertEqual(ClimateDisplayState.resolve(status: status, readFailed: false, pending: true, acknowledged: true, now: now), .waitingForOn)
        status.reportedAt = nil
        XCTAssertEqual(ClimateDisplayState.resolve(status: status, readFailed: false, pending: nil, acknowledged: false, now: now), .staleOff)
        status.climateOn = nil
        XCTAssertEqual(ClimateDisplayState.resolve(status: status, readFailed: false, pending: nil, acknowledged: false, now: now), .unknown)
    }

    func testCapturedEuropeanIoniq5Status() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "eu-ioniq5-status", withExtension: "json"))
        let response = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let status = VehicleStatus.parse(response.object("resMsg").object("vehicleStatusInfo"))
        XCTAssertEqual(status.battery, 9)
        XCTAssertEqual(status.rangeKM, 27)
        XCTAssertEqual(status.locked, true)
        XCTAssertEqual(status.charging, false)
        XCTAssertEqual(status.cabinTarget, 15)
        XCTAssertEqual(status.acLimit, 100)
        XCTAssertEqual(status.dcLimit, 100)
        XCTAssertNotNil(status.reportedAt)
    }

    func testMissingStatusDoesNotInventSafeStates() {
        let status = VehicleStatus.parse([:])
        XCTAssertNil(status.battery)
        XCTAssertNil(status.locked)
        XCTAssertNil(status.charging)
        XCTAssertNil(status.coordinate)
        XCTAssertNil(status.reportedAt)
        XCTAssertNil(status.acLimit)
    }

    func testInvalidBatteryAndZeroCoordinateAreUnknown() {
        let status = VehicleStatus.parse([
            "vehicleStatus": ["evStatus": ["batteryStatus": 255]],
            "vehicleLocation": ["coord": ["lat": 0, "lon": 0]]
        ])
        XCTAssertNil(status.battery)
        XCTAssertNil(status.coordinate)
    }

    func testClimateEncodingAndValidation() throws {
        let payload = try HyundaiEUClient.climatePayload(temperature: 22, defrost: true)
        XCTAssertEqual(payload["tempCode"] as? String, "10H")
        XCTAssertEqual(payload["unit"] as? String, "C")
        XCTAssertEqual(payload.object("options")["defrost"] as? Bool, true)
        XCTAssertThrowsError(try HyundaiEUClient.climatePayload(temperature: 22.1, defrost: false))
        XCTAssertThrowsError(try HyundaiEUClient.climatePayload(temperature: .nan, defrost: false))
        XCTAssertThrowsError(try HyundaiEUClient.climatePayload(temperature: 32, defrost: false))
    }

    func testFingerprintMatchesReferenceHMACVector() {
        let headers = ["client-id": "com.hyundai.oneapp.eu", "client-name": "HyundaiEU",
                       "client-version": "1.4.0", "client-os-code": "android", "client-os-version": "14",
                       "X-Timestamp": "1793808000000"]
        XCTAssertEqual(EUIdentity.fingerprint(headers: headers), "192c01554f640d757c22040f19c3e22023e5cd15b4718a766f390a7dcb92dd8a")
    }

    func testFormEncodingProtectsEmailAndPasswordCharacters() {
        let data = HyundaiEUClient.formEncoded(["username": "a+b@example.no", "password": "x&y=z+ æ"])
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "password=x%26y%3Dz%2B%20%C3%A6&username=a%2Bb%40example.no")
    }

    func testTokenCodePreservesPlusAndReservedCharacters() throws {
        let url = HyundaiEUClient.tokenURL(code: "a+b/c==&value=1")
        let parts = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(parts.percentEncodedQuery, "code=a%2Bb%2Fc%3D%3D%26value%3D1")
        XCTAssertEqual(parts.queryItems?.first?.value, "a+b/c==&value=1")
        XCTAssertEqual(parts.queryItems?.count, 1)
    }

    func testTokenExchangePOSTHasExplicitEmptyBody() {
        let request = HyundaiEUClient.makeRequest(URL(string: "https://example.com/token")!,
                                                 method: "POST", headers: [:], body: nil)
        XCTAssertEqual(request.httpBody, Data())
        XCTAssertEqual(request.httpMethod, "POST")
        let get = HyundaiEUClient.makeRequest(URL(string: "https://example.com/certs")!,
                                             method: "GET", headers: [:], body: nil)
        XCTAssertNil(get.httpBody)
    }

    func testFailureIncludesStepAndOnlyNumericErrorCode() {
        let body = Data(#"{"code":9036,"message":"token=private email=driver@example.no","accessToken":"private"}"#.utf8)
        let message = HyundaiDiagnostics.failure(operation: .accountToken, status: 400, data: body)
        XCTAssertTrue(message.contains("[CCI-TOKEN]"))
        XCTAssertTrue(message.contains("HTTP 400"))
        XCTAssertTrue(message.contains("code 9036"))
        XCTAssertFalse(message.contains("private"))
        XCTAssertFalse(message.contains("driver@"))
        XCTAssertFalse(message.contains("accessToken"))
    }

    func testFailureRejectsUntrustedCodeAndNonJSONBody() {
        for text in [#"{"code":"token-secret"}"#, #"{"code":"123456789"}"#, "<html>private token</html>"] {
            let message = HyundaiDiagnostics.failure(operation: .vehicleToken, status: 400, data: Data(text.utf8))
            XCTAssertTrue(message.contains("[CCI-CCS]"))
            XCTAssertFalse(message.contains("code"))
            XCTAssertFalse(message.contains("private"))
            XCTAssertFalse(message.contains("secret"))
        }
    }

    func testDeviceRegistrationOmitsUnregisteredDeviceAndAuthorization() {
        let headers = HyundaiEUClient.registrationHeaders()
        XCTAssertNil(headers["ccsp-device-id"])
        XCTAssertNil(headers["Authorization"])
        XCTAssertNil(headers["Ccuccs2protocolsupport"])
        XCTAssertNotNil(headers["ccsp-service-id"])
        XCTAssertNotNil(headers["ccsp-application-id"])
        XCTAssertNotNil(headers["Stamp"])
    }

    func testRegistrationUsesServerIssuedID() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SuccessfulRegistrationProtocol.self]
        let client = HyundaiEUClient(http: URLSession(configuration: configuration))
        let deviceID = try await client.registerDevice()
        XCTAssertEqual(deviceID, "server-issued-device")
    }

    func testRejectedRegistrationIsNotSilentlyReplacedWithRandomID() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RejectedRegistrationProtocol.self]
        let client = HyundaiEUClient(http: URLSession(configuration: configuration))
        do {
            _ = try await client.registerDevice()
            XCTFail("Rejected registration must stop login")
        } catch let error as HyundaiHTTPFailure {
            XCTAssertEqual(error.code, "4002")
            XCTAssertEqual(error.operation, .registration)
        }
    }
}

private class SuccessfulRegistrationProtocol: URLProtocol {
    class var reject: Bool { false }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        let invalidHeader = request.value(forHTTPHeaderField: "ccsp-device-id") != nil || request.value(forHTTPHeaderField: "Authorization") != nil
        let rejected = Self.reject || invalidHeader
        let body = rejected
            ? #"{"retCode":"F","resCode":"4002","resMsg":"Invalid deviceId"}"#
            : #"{"retCode":"S","resCode":"0000","resMsg":{"deviceId":"server-issued-device"}}"#
        let response = HTTPURLResponse(url: url, statusCode: rejected ? 400 : 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private final class RejectedRegistrationProtocol: SuccessfulRegistrationProtocol {
    override class var reject: Bool { true }
}
