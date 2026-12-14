import XCTest
@testable import OpenBlue

final class ForegroundRefreshPolicyTests: XCTestCase {
    private func defaults() throws -> UserDefaults {
        let name = "p45.foreground.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    func testOnlyFirstLaunchAndTenMinuteAbsencesQualify() throws {
        var policy = ForegroundRefreshPolicy(defaults: try defaults())
        let now = Date()
        XCTAssertTrue(policy.becameActive(now: now))
        XCTAssertFalse(policy.becameActive(now: now.addingTimeInterval(60)))
        policy.enteredBackground(now: now.addingTimeInterval(60))
        XCTAssertFalse(policy.becameActive(now: now.addingTimeInterval(659)))
        policy.enteredBackground(now: now.addingTimeInterval(659))
        XCTAssertTrue(policy.becameActive(now: now.addingTimeInterval(1259)))
    }

    func testFreshCachedStatusOrNetworkFailurePreventsWake() throws {
        let policy = ForegroundRefreshPolicy(defaults: try defaults())
        let now = Date()
        XCTAssertFalse(policy.shouldWake(vehicleID: "a", reportedAt: now.addingTimeInterval(-299), readFailed: false, now: now))
        XCTAssertTrue(policy.shouldWake(vehicleID: "a", reportedAt: now.addingTimeInterval(-300), readFailed: false, now: now))
        XCTAssertFalse(policy.shouldWake(vehicleID: "a", reportedAt: nil, readFailed: true, now: now))
        XCTAssertTrue(policy.shouldWake(vehicleID: "a", reportedAt: nil, readFailed: false, now: now))
    }

    func testLiveReadCooldownSurvivesRestartAndIsScopedToVehicle() throws {
        let values = try defaults()
        let now = Date()
        let policy = ForegroundRefreshPolicy(defaults: values)
        policy.recordLiveRead(vehicleID: "a", now: now)
        let restored = ForegroundRefreshPolicy(defaults: values)
        XCTAssertFalse(restored.shouldWake(vehicleID: "a", reportedAt: nil, readFailed: false, now: now.addingTimeInterval(599)))
        XCTAssertTrue(restored.shouldWake(vehicleID: "a", reportedAt: nil, readFailed: false, now: now.addingTimeInterval(600)))
        XCTAssertTrue(restored.shouldWake(vehicleID: "b", reportedAt: nil, readFailed: false, now: now))
    }

    func testShortColdRestartDoesNotQualify() throws {
        let values = try defaults()
        let now = Date()
        var first = ForegroundRefreshPolicy(defaults: values)
        _ = first.becameActive(now: now)
        first.enteredBackground(now: now)
        var restarted = ForegroundRefreshPolicy(defaults: values)
        XCTAssertFalse(restarted.becameActive(now: now.addingTimeInterval(30)))
    }
}
