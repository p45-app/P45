import XCTest
@testable import OpenBlue

final class WidgetControlTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func snapshot() -> WidgetSnapshot {
        WidgetSnapshot(availability: .ready, vehicleName: "IONIQ 5", battery: 62, rangeKM: 309,
            charging: false, reportedAt: now, readFailed: false, demo: false, vehicleID: "fixture",
            locked: true, climateOn: false, summerTemperature: 20, winterTemperature: 23)
    }

    func testSmallHasLockAndTheChosenFavoriteWhileMediumHasBothPresets() {
        let s = snapshot()
        XCTAssertEqual(WidgetControl.resolve(s, small: true, favorite: .summer, now: now).map(\.action), [.openApp, .summer])
        XCTAssertEqual(WidgetControl.resolve(s, small: true, favorite: .winter, now: now).map(\.action), [.openApp, .winter])
        XCTAssertEqual(WidgetControl.resolve(s, small: false, favorite: .winter, now: now).map(\.action), [.openApp, .summer, .winter])
        var unlocked = s; unlocked.locked = false
        XCTAssertEqual(WidgetControl.resolve(unlocked, small: true, favorite: .winter, now: now).first?.action, .openApp)
    }

    func testLockControlNamesNextActionAndLinksToCar() {
        var s = snapshot()
        for small in [true, false] {
            for locked in [true, false] {
                s.locked = locked
                let control = WidgetControl.resolve(s, small: small, favorite: .summer, now: now).first
                XCTAssertEqual(control?.action, .openApp)
                XCTAssertEqual(control?.symbol, locked ? "lock.fill" : "lock.open.fill")
                XCTAssertEqual(control?.title, locked ? "Unlock" : "Lock")
            }
        }
        XCTAssertEqual(s.lockActionTitle(at: now.addingTimeInterval(300)), "Open car")
        s.locked = nil
        XCTAssertEqual(s.lockActionTitle(at: now), "Open car")
        s.locked = true
        s.readFailed = true
        XCTAssertEqual(s.lockActionTitle(at: now), "Open car")
    }

    func testLockSymbolFollowsReportAndUncertainStateIsNeutral() {
        var s = snapshot()
        XCTAssertEqual(s.lockSymbol(at: now), "lock.fill")
        s.locked = false
        XCTAssertEqual(s.lockSymbol(at: now), "lock.open.fill")
        XCTAssertEqual(s.lockStatusText(at: now.addingTimeInterval(1801)), "Last unlocked")
        s.readFailed = true
        XCTAssertEqual(s.lockSymbol(at: now), "questionmark.circle")
        s.readFailed = false
        s.activity = WidgetActivity(action: .lock, vehicleID: "fixture", phase: .waiting, startedAt: now)
        XCTAssertEqual(s.lockStatusText(at: now), "Lock unknown")
    }

    func testStopOnlyAppearsForFreshReportedOn() {
        var s = snapshot()
        s.climateOn = true
        XCTAssertEqual(WidgetControl.resolve(s, small: true, favorite: .winter, now: now).map(\.action), [.openApp, .stopClimate])
        XCTAssertEqual(WidgetControl.resolve(s, small: false, favorite: .winter, now: now).map(\.action), [.openApp, .openClimate, .stopClimate])
        s.reportedAt = now.addingTimeInterval(-91)
        XCTAssertEqual(WidgetControl.resolve(s, small: true, favorite: .winter, now: now).map(\.action), [.openApp, .openClimate])
        s.reportedAt = now; s.climateOn = nil
        XCTAssertFalse(WidgetControl.resolve(s, small: false, favorite: .summer, now: now).contains { $0.action == .stopClimate })
    }

    func testUnknownLockDoesNotChooseUnlockAndAccountAbsenceHasNoControls() {
        var s = snapshot(); s.locked = nil
        XCTAssertEqual(WidgetControl.resolve(s, small: true, favorite: .summer, now: now).first?.action, .openApp)
        s.vehicleID = nil
        XCTAssertEqual(WidgetControl.resolve(s, small: true, favorite: .summer, now: now).map(\.action), [.openApp])
        XCTAssertEqual(WidgetControl.resolve(.signedOut, small: false, favorite: .winter, now: now).map(\.action), [.openApp])
    }

    func testPendingAndAmbiguousActionsCannotBeRepeatedFromWidget() {
        var s = snapshot()
        s.activity = WidgetActivity(action: .winter, vehicleID: "fixture", phase: .sending, startedAt: now)
        XCTAssertTrue(WidgetControl.resolve(s, small: false, favorite: .winter, now: now).allSatisfy(\.disabled))
        let expired = WidgetControl.resolve(s, small: true, favorite: .winter, now: now.addingTimeInterval(151))
        XCTAssertEqual(expired.map(\.action), [.openApp])
        s.activity?.phase = .unverified
        XCTAssertEqual(WidgetControl.resolve(s, small: false, favorite: .winter, now: now).map(\.action), [.openApp])
    }

    func testConfirmationRequiresANewerActualReportAndMatchingTemperature() {
        let activity = WidgetActivity(action: .winter, vehicleID: "fixture", phase: .waiting,
            startedAt: now, previousReport: now.addingTimeInterval(-10), targetTemperature: 23)
        XCTAssertFalse(activity.matches(locked: true, climateOn: true, temperature: 23, reportedAt: now.addingTimeInterval(-10)))
        XCTAssertFalse(activity.matches(locked: true, climateOn: false, temperature: 23, reportedAt: now))
        XCTAssertFalse(activity.matches(locked: true, climateOn: true, temperature: 20, reportedAt: now))
        XCTAssertTrue(activity.matches(locked: true, climateOn: true, temperature: 23, reportedAt: now))
    }
}

final class DisplayOptionsTests: XCTestCase {
    func testClockDoesNotDependOnLanguage() throws {
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let midnight = Date(timeIntervalSince1970: 0)
        let afternoon = midnight.addingTimeInterval(13 * 3600 + 300)
        for language in [DisplayOptions.Language.norwegian, .english] {
            var options = DisplayOptions(language: language, clock: .twentyFour)
            XCTAssertEqual(options.time(midnight, zone: utc), "00:00")
            XCTAssertEqual(options.time(afternoon, zone: utc), "13:05")
            options.clock = .twelve
            XCTAssertEqual(options.time(midnight, zone: utc), "12:00 AM")
            XCTAssertEqual(options.time(afternoon, zone: utc), "1:05 PM")
        }
    }

    func testDisplayUnitsAndPersistence() throws {
        var options = DisplayOptions(language: .english)
        XCTAssertEqual(options.temperature(20), "20°C")
        XCTAssertEqual(options.distance(10), "10 km")
        options.fahrenheit = true
        options.miles = true
        XCTAssertEqual(options.temperature(20), "68°F")
        XCTAssertEqual(options.distance(1.609344), "1 mi")
        let data = try JSONEncoder().encode(options)
        XCTAssertEqual(try JSONDecoder().decode(DisplayOptions.self, from: data), options)
    }
}
