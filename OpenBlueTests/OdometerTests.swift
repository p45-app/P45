import XCTest
@testable import OpenBlue

final class OdometerTests: XCTestCase {
    func testCapturedEuropeanStatusContainsKilometres() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "eu-ioniq5-status", withExtension: "json"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let status = VehicleStatus.parse(object.object("resMsg").object("vehicleStatusInfo"))
        XCTAssertEqual(status.odometerKM, 32673.6)
        XCTAssertNotEqual(status.odometerKM, status.rangeKM)
    }

    func testKilometresMilesAndZeroKeepTheirMeaning() throws {
        for (unit, expected) in [(1, 100.0), (2, 160.9344), (3, 160.9344)] {
            let status = VehicleStatus.parse(["odometer": ["value": 100, "unit": unit]])
            XCTAssertEqual(try XCTUnwrap(status.odometerKM), expected, accuracy: 0.0001)
        }
        XCTAssertEqual(VehicleStatus.parse(["odometer": ["value": 0, "unit": 1]]).odometerKM, 0)
        XCTAssertEqual(VehicleStatus.parse(["odometer": ["value": "43210.5", "unit": "1"]]).odometerKM, 43210.5)
        XCTAssertEqual(VehicleStatus.parse(["vehicleStatus": ["odometer": ["value": 321, "unit": 1]]]).odometerKM, 321)
    }

    func testMissingInvalidOrUnknownUnitsDoNotInventOdometer() {
        let invalid: [[String: Any]] = [[:], ["value": 100], ["value": 100, "unit": 0],
            ["value": 100, "unit": 99], ["value": -10, "unit": 1],
            ["value": Double.nan, "unit": 1], ["value": Double.infinity, "unit": 1],
            ["value": Double.greatestFiniteMagnitude, "unit": 3]]
        for odometer in invalid {
            XCTAssertNil(VehicleStatus.parse(["odometer": odometer]).odometerKM)
        }
        XCTAssertNil(VehicleStatus.parse([:]).odometerKM)
    }
}
