import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

extension CarPanel {
    var svgGroupID: String {
        switch self {
        case .frontLeft: return "front-left"
        case .frontRight: return "front-right"
        case .rearLeft: return "rear-left"
        case .rearRight: return "rear-right"
        case .hood: return "hood"
        case .tailgate: return "tailgate"
        }
    }
}

/// The bundled SVG is the only source of geometry, color and proportions.
/// Visibility is resolved before interpreting its vectors for SwiftUI Canvas.
struct CarStatusSVG {
    let source: String

    static let bundled: Result<CarStatusSVG, Error> = Result {
        guard let url = Bundle.main.url(forResource: "p45-car-status", withExtension: "svg") else {
            throw CarError.message(tr("Missing status icon.", "Statusikonet mangler."))
        }
        return try CarStatusSVG(source: String(contentsOf: url, encoding: .utf8))
    }

    init(source: String) throws {
        let document = try SVGVectorDocument.parse(source)
        guard CarPanel.allCases.allSatisfy({ document.groupVisibility[$0.svgGroupID] == "hidden" }),
              document.shapes.contains(where: { $0.groupID == "vehicle" && $0.visible }) else {
            throw CarError.message(tr("Missing door or hatch groups.", "Statusikonets dør- og lukegrupper mangler."))
        }
        self.source = source
    }

    func source(for panels: CarPanels) throws -> String {
        var result = source
        for panel in CarPanel.allCases {
            let pattern = "<g\\b[^>]*\\bid=\"\(panel.svgGroupID)\"[^>]*>"
            let expression = try NSRegularExpression(pattern: pattern)
            let matches = expression.matches(in: result, range: NSRange(result.startIndex..., in: result))
            guard matches.count == 1, let range = Range(matches[0].range, in: result) else {
                throw CarError.message(tr("Invalid icon groups.", "Statusikonet har ugyldige grupper."))
            }
            let visibility = panels[panel] == true ? "visible" : "hidden"
            let tag = String(result[range]).replacingOccurrences(of: "visibility=\"hidden\"", with: "visibility=\"\(visibility)\"")
            result.replaceSubrange(range, with: tag)
        }
        return result
    }

    func drawing(for panels: CarPanels) throws -> SVGVectorDocument {
        try SVGVectorDocument.parse(source(for: panels))
    }
}

enum SVGPathCommand: Equatable {
    case move(Double, Double), line(Double, Double)
    case quadratic(Double, Double, Double, Double)
    case close

    /// Commands used by the supplied SVG: absolute M, L, Q and Z.
    /// Reject unsupported commands instead of silently changing the artwork.
    static func parse(_ source: String) throws -> [Self] {
        let tokenizer = try NSRegularExpression(pattern: #"[-+]?(?:\d*\.\d+|\d+\.?\d*)(?:[eE][-+]?\d+)?|[A-Za-z]"#)
        let matches = tokenizer.matches(in: source, range: NSRange(source.startIndex..., in: source))
        let tokens = matches.map { (source as NSString).substring(with: $0.range) }
        var remainder = source
        for match in matches.reversed() {
            guard let range = Range(match.range, in: remainder) else { throw SVGVectorDocument.invalid }
            remainder.removeSubrange(range)
        }
        guard remainder.allSatisfy({ $0.isWhitespace || $0 == "," }) else { throw SVGVectorDocument.invalid }
        var index = 0
        var command: String?
        var commands = [Self]()
        func number() throws -> Double {
            guard index < tokens.count, let value = Double(tokens[index]), value.isFinite else { throw SVGVectorDocument.invalid }
            index += 1
            return value
        }
        while index < tokens.count {
            if tokens[index].first?.isLetter == true {
                command = tokens[index]
                index += 1
            }
            switch command {
            case "M":
                commands.append(.move(try number(), try number()))
                command = "L"
            case "L": commands.append(.line(try number(), try number()))
            case "Q": commands.append(.quadratic(try number(), try number(), try number(), try number()))
            case "Z", "z": commands.append(.close); command = nil
            default: throw SVGVectorDocument.invalid
            }
        }
        guard !commands.isEmpty, case .move = commands[0] else { throw SVGVectorDocument.invalid }
        return commands
    }
}

struct SVGVectorDocument {
    struct Shape {
        let groupID: String?
        let visible: Bool
        let commands: [SVGPathCommand]
        let fill: String
        let stroke: String
        let fillOpacity: Double
        let strokeOpacity: Double
        let strokeWidth: Double
        let lineCap: String
        let lineJoin: String
    }
    let viewBox: [Double]
    let shapes: [Shape]
    let groupVisibility: [String: String]
    static var invalid: CarError { .message(tr("Unable to read the status icon.", "Statusikonet kunne ikke leses.")) }

    static func parse(_ source: String) throws -> Self {
        let delegate = VectorParser()
        let parser = XMLParser(data: Data(source.utf8))
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse(), !delegate.failed, delegate.viewBox.count == 4,
              delegate.viewBox.allSatisfy(\.isFinite), delegate.viewBox[2] > 0, delegate.viewBox[3] > 0,
              !delegate.shapes.isEmpty else { throw invalid }
        return Self(viewBox: delegate.viewBox, shapes: delegate.shapes, groupVisibility: delegate.groupVisibility)
    }

    private final class VectorParser: NSObject, XMLParserDelegate {
        var viewBox = [Double]()
        var shapes = [Shape]()
        var groupVisibility = [String: String]()
        var failed = false
        var attributes = [[String: String]]()
        var groups = [String?]()

        func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?, attributes values: [String: String]) {
            var inherited = attributes.last ?? [:]
            for (key, value) in values { inherited[key] = value }
            attributes.append(inherited)
            groups.append(element == "g" ? values["id"] : (groups.last ?? nil))
            if element == "svg" { viewBox = (values["viewBox"] ?? "").split(whereSeparator: { $0.isWhitespace || $0 == "," }).compactMap { Double($0) } }
            if element == "g", let id = values["id"] {
                if groupVisibility[id] != nil { failed = true }
                groupVisibility[id] = inherited["visibility"] ?? "visible"
            }
            guard element == "path" else {
                if !["svg", "g", "title"].contains(element) { failed = true }
                return
            }
            do {
                let fill = inherited["fill"] ?? "#000000"
                let stroke = inherited["stroke"] ?? "none"
                guard [fill, stroke].allSatisfy({ $0 == "none" || ($0.count == 7 && $0.first == "#" && UInt32($0.dropFirst(), radix: 16) != nil) }) else { throw SVGVectorDocument.invalid }
                let fillOpacity = Double(inherited["fill-opacity"] ?? "1") ?? -1
                let strokeOpacity = Double(inherited["stroke-opacity"] ?? "1") ?? -1
                let width = Double(inherited["stroke-width"] ?? "1") ?? -1
                guard (0...1).contains(fillOpacity), (0...1).contains(strokeOpacity), width.isFinite, width >= 0 else { throw SVGVectorDocument.invalid }
                shapes.append(Shape(groupID: groups.last ?? nil, visible: inherited["visibility"] != "hidden",
                    commands: try SVGPathCommand.parse(values["d"] ?? ""), fill: fill, stroke: stroke,
                    fillOpacity: fillOpacity, strokeOpacity: strokeOpacity, strokeWidth: width,
                    lineCap: inherited["stroke-linecap"] ?? "butt", lineJoin: inherited["stroke-linejoin"] ?? "miter"))
            } catch { failed = true }
        }

        func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
            _ = attributes.popLast()
            _ = groups.popLast()
        }
    }
}

enum ReportedActivity: Equatable {
    case on, off, staleOn, staleOff, unknown

    static func resolve(_ reported: Bool?, at date: Date?, readFailed: Bool, now: Date) -> Self {
        guard let reported else { return .unknown }
        let fresh = date.map { (-30...90).contains(now.timeIntervalSince($0)) } ?? false
        return !readFailed && fresh ? (reported ? .on : .off) : (reported ? .staleOn : .staleOff)
    }
    var active: Bool { self == .on }
    var stale: Bool { self == .staleOn || self == .staleOff }
}
