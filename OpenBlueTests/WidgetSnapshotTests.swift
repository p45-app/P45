import XCTest
@testable import OpenBlue

final class WidgetSnapshotTests: XCTestCase {
    private func snapshot() -> WidgetSnapshot {
        WidgetSnapshot(availability: .ready, vehicleName: "My IONIQ 5", battery: 62, rangeKM: 309,
            charging: true, reportedAt: Date(timeIntervalSince1970: 1_800_000_000), readFailed: false, demo: false)
    }
    private func storage() throws -> WidgetSnapshotStorage {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return WidgetSnapshotStorage(directory: directory)
    }

    func testSharedFileRoundTripsOnlyDisplayFields() throws {
        let store = try storage()
        try store.save(snapshot())
        XCTAssertEqual(store.load(), snapshot())
        let encoded = try JSONEncoder().encode(snapshot())
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let expected: Set<String> = ["version", "availability", "vehicleName", "battery", "rangeKM", "charging", "reportedAt", "readFailed", "demo"]
        XCTAssertEqual(Set(object.keys), expected)
        XCTAssertNil(object["accessToken"])
        XCTAssertNil(object["coordinate"])
        XCTAssertNil(object["pin"])
    }

    func testLogoutAndLoginRequiredErasePreviouslyDisplayedData() throws {
        let store = try storage()
        try store.save(snapshot())
        var logout = snapshot()
        logout.availability = .signedOut
        try store.save(logout)
        XCTAssertEqual(store.load(), .signedOut)
        var login = snapshot()
        login.availability = .loginRequired
        try store.save(login)
        XCTAssertNil(store.load()?.battery)
        XCTAssertNil(store.load()?.rangeKM)
        XCTAssertNil(store.load()?.reportedAt)
        XCTAssertFalse(try XCTUnwrap(store.load()?.demo))
    }

    func testMissingAndInvalidValuesStayUnknownWhileZeroIsValid() throws {
        let store = try storage()
        XCTAssertNil(store.load())
        var value = snapshot()
        value.battery = .infinity
        value.rangeKM = -2
        value.charging = nil
        value.reportedAt = nil
        try store.save(value)
        XCTAssertNil(store.load()?.battery)
        XCTAssertNil(store.load()?.rangeKM)
        XCTAssertNil(store.load()?.charging)
        XCTAssertEqual(store.load()?.batteryText, "—%")
        XCTAssertEqual(store.load()?.freshness(at: Date()), .unknown)
        value.battery = 0
        value.rangeKM = 0
        value.charging = false
        try store.save(value)
        XCTAssertEqual(store.load()?.batteryText, "0%")
        XCTAssertEqual(store.load()?.rangeText, "0 km")
        XCTAssertEqual(store.load()?.chargingText, "Not charging")
    }

    func testCorruptOversizeAndUnsupportedVersionsDoNotDisplayOldData() throws {
        let store = try storage()
        let file = try XCTUnwrap(store.directory).appendingPathComponent("p45-widget-status.json")
        try Data("not-json".utf8).write(to: file)
        XCTAssertNil(store.load())
        try Data(repeating: 0x20, count: 20_000).write(to: file)
        XCTAssertNil(store.load())
        var unknown = snapshot()
        unknown.version = 99
        try store.save(unknown)
        XCTAssertNil(store.load())
    }

    func testNoGroupDoesNotPretendOrdinaryAppStorageIsShared() throws {
        let store = WidgetSnapshotStorage(directory: nil)
        XCTAssertFalse(store.available)
        try store.save(snapshot())
        XCTAssertNil(store.load())
    }

    func testAltStoreGroupMappingSupportsBothBundlesWithoutUnrelatedGroups() {
        let info: [String: Any] = ["P45WidgetGroup": "group.no.openblue.p45", "ALTAppGroups": [
            "group.unrelated.app.ABC", "group.no.openblue.p45.ABC", "group.ABC.no.openblue.p45"]]
        XCTAssertEqual(WidgetSharing.groupCandidates(info: info), ["group.no.openblue.p45.ABC", "group.ABC.no.openblue.p45", "group.no.openblue.p45"])
        XCTAssertEqual(WidgetSharing.groupCandidates(info: [:]), ["group.no.openblue.p45"])
        XCTAssertEqual(WidgetSharing.groupCandidates(info: ["ALTAppGroups": "group.no.openblue.p45.ABC"]), ["group.no.openblue.p45.ABC", "group.no.openblue.p45"])
    }

    func testAgeUsesVehicleReportNotTheTimeTheWidgetLoaded() {
        var value = snapshot()
        let reported = value.reportedAt!
        XCTAssertEqual(value.freshness(at: reported.addingTimeInterval(299)), .fresh)
        XCTAssertEqual(value.freshness(at: reported.addingTimeInterval(300)), .aging)
        XCTAssertEqual(value.freshness(at: reported.addingTimeInterval(1800)), .old)
        value.readFailed = true
        XCTAssertEqual(value.freshness(at: reported.addingTimeInterval(1)), .aging)
        XCTAssertEqual(value.freshness(at: reported.addingTimeInterval(1800)), .old)
        XCTAssertEqual(value.transitionDates(after: reported), [reported.addingTimeInterval(91), reported.addingTimeInterval(300), reported.addingTimeInterval(1800)])
        XCTAssertEqual(value.transitionDates(after: reported.addingTimeInterval(-60)), [])
    }

    @MainActor
    func testAppSnapshotDistinguishesDemoAndClearsOnLogout() async {
        let store = CarStore()
        XCTAssertEqual(store.widgetSnapshot, .signedOut)
        store.enterDemo()
        XCTAssertEqual(store.widgetSnapshot.battery, 62)
        XCTAssertTrue(store.widgetSnapshot.demo)
        await store.logout()
        XCTAssertEqual(store.widgetSnapshot, .signedOut)
    }
}
