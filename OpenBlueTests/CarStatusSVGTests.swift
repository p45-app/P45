import XCTest
@testable import OpenBlue

final class CarStatusSVGTests: XCTestCase {
    private func template() throws -> CarStatusSVG {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "p45-car-status", withExtension: "svg"))
        return try CarStatusSVG(source: String(contentsOf: url, encoding: .utf8))
    }

    func testSuppliedArtworkPreservesItsGeometryAndStyles() throws {
        let svg = try template()
        let document = try SVGVectorDocument.parse(svg.source)
        XCTAssertEqual(document.viewBox, [0, 0, 240, 440])
        XCTAssertEqual(document.shapes.count, 17)
        XCTAssertEqual(document.shapes.filter(\.visible).count, 11)
        let opening = try XCTUnwrap(document.shapes.first { $0.groupID == "front-left" })
        XCTAssertEqual(opening.fill, "#12D9C7")
        XCTAssertEqual(opening.stroke, "#12D9C7")
        XCTAssertEqual(opening.fillOpacity, 0.28)
        XCTAssertEqual(opening.strokeWidth, 4)
        XCTAssertEqual(opening.lineJoin, "round")
        XCTAssertEqual(opening.commands, [.move(61, 147), .line(31, 164), .line(12, 231), .line(55, 214), .close])
        XCTAssertFalse(opening.visible)
        XCTAssertTrue(document.shapes.contains { $0.commands.contains { if case .quadratic = $0 { return true }; return false } })
    }

    func testEveryCombinationCanBeVisibleIndependentlyFromOneSVG() throws {
        let svg = try template()
        let baseline = try SVGVectorDocument.parse(svg.source)
        let expectedGroups = ["front-left", "front-right", "rear-left", "rear-right", "hood", "tailgate"]
        for mask in 0..<64 {
            let flags = (0..<6).map { mask & (1 << $0) != 0 }
            let panels = CarPanels(frontLeft: flags[0], frontRight: flags[1], rearLeft: flags[2],
                                   rearRight: flags[3], hood: flags[4], tailgate: flags[5])
            let document = try svg.drawing(for: panels)
            for index in 0..<6 {
                XCTAssertEqual(document.groupVisibility[expectedGroups[index]], flags[index] ? "visible" : "hidden", "mask \(mask)")
                XCTAssertEqual(document.shapes.filter { $0.groupID == expectedGroups[index] && $0.visible }.count, flags[index] ? 1 : 0)
            }
            XCTAssertEqual(document.shapes.filter(\.visible).count, 11 + flags.filter { $0 }.count)
            XCTAssertEqual(document.viewBox, baseline.viewBox)
            XCTAssertEqual(document.shapes.map(\.commands), baseline.shapes.map(\.commands))
        }
        // Dynamic output never mutates the source used by the next status update.
        XCTAssertEqual(try svg.drawing(for: CarPanels()).shapes.filter(\.visible).count, 11)
        XCTAssertEqual(svg.source, try template().source)
    }

    func testVehicleSensorNamesSelectTheCorrectSVGGroup() throws {
        let svg = try template()
        let examples: [([String: Any], String)] = [
            (["doorOpen": ["frontLeft": 1]], "front-left"),
            (["doorOpen": ["frontRight": 1]], "front-right"),
            (["doorOpen": ["backLeft": 1]], "rear-left"),
            (["doorOpen": ["backRight": 1]], "rear-right"),
            (["hoodOpen": 1], "hood"), (["trunkOpen": 1], "tailgate")
        ]
        for (reported, expectedGroup) in examples {
            let panels = VehicleStatus.parse(["vehicleStatus": reported]).panels
            let document = try svg.drawing(for: panels)
            let visible = document.shapes.filter { $0.groupID != "vehicle" && $0.visible }.compactMap(\.groupID)
            XCTAssertEqual(visible, [expectedGroup])
            XCTAssertFalse(panels.complete)
        }
    }

    func testClosingAndUnknownReportsHideOnlyTheirOwnGroups() throws {
        let svg = try template()
        let panels = CarPanels(frontLeft: false, frontRight: true, rearLeft: nil,
                               rearRight: true, hood: nil, tailgate: true)
        let document = try svg.drawing(for: panels)
        XCTAssertEqual(document.shapes.filter { $0.groupID != "vehicle" && $0.visible }.compactMap(\.groupID),
                       ["front-right", "rear-right", "tailgate"])
        XCTAssertEqual(panels.state(of: .rearLeft), .unknown)
        XCTAssertEqual(panels.state(of: .frontLeft), .closed)
    }

    func testUnsupportedOrBrokenArtworkIsRejected() throws {
        let svg = try template()
        XCTAssertThrowsError(try CarStatusSVG(source: "<svg/>"))
        XCTAssertThrowsError(try CarStatusSVG(source: svg.source.replacingOccurrences(of: "id=\"hood\"", with: "id=\"missing\"")))
        XCTAssertThrowsError(try SVGPathCommand.parse("M0 0 C1 2 3 4 5 6"))
        XCTAssertThrowsError(try SVGPathCommand.parse("M0 0 L1"))
        XCTAssertThrowsError(try SVGPathCommand.parse("M0 0 @ L1 2"))
    }

    func testActivityIconsRequireFreshReportedActivity() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(ReportedActivity.resolve(true, at: now, readFailed: false, now: now), .on)
        XCTAssertEqual(ReportedActivity.resolve(false, at: now, readFailed: false, now: now), .off)
        XCTAssertEqual(ReportedActivity.resolve(nil, at: now, readFailed: false, now: now), .unknown)
        XCTAssertEqual(ReportedActivity.resolve(true, at: now.addingTimeInterval(-91), readFailed: false, now: now), .staleOn)
        XCTAssertEqual(ReportedActivity.resolve(false, at: nil, readFailed: false, now: now), .staleOff)
        XCTAssertEqual(ReportedActivity.resolve(true, at: now, readFailed: true, now: now), .staleOn)
        XCTAssertEqual(ReportedActivity.resolve(true, at: now.addingTimeInterval(31), readFailed: false, now: now), .staleOn)
        XCTAssertFalse(ReportedActivity.staleOn.active)
        XCTAssertFalse(ReportedActivity.unknown.active)
    }
}
