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
                XCTAssertEqual(control?.title, locked ? "Lås opp" : "Lås")
            }
        }
        XCTAssertEqual(s.lockActionTitle(at: now.addingTimeInterval(300)), "Åpne bil")
        s.locked = nil
        XCTAssertEqual(s.lockActionTitle(at: now), "Åpne bil")
        s.locked = true
        s.readFailed = true
        XCTAssertEqual(s.lockActionTitle(at: now), "Åpne bil")
    }

    func testLockSymbolFollowsReportAndUncertainStateIsNeutral() {
        var s = snapshot()
        XCTAssertEqual(s.lockSymbol(at: now), "lock.fill")
        s.locked = false
        XCTAssertEqual(s.lockSymbol(at: now), "lock.open.fill")
        XCTAssertEqual(s.lockStatusText(at: now.addingTimeInterval(1801)), "Sist ulåst")
        s.readFailed = true
        XCTAssertEqual(s.lockSymbol(at: now), "questionmark.circle")
        s.readFailed = false
        s.activity = WidgetActivity(action: .lock, vehicleID: "fixture", phase: .waiting, startedAt: now)
        XCTAssertEqual(s.lockStatusText(at: now), "Låsestatus ukjent")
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
