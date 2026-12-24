import Foundation

/// Deliberately contains no account tokens, PIN, VIN or location.
struct WidgetSnapshot: Codable, Equatable {
    enum Availability: String, Codable { case ready, signedOut, loginRequired }
    enum Freshness: Equatable { case fresh, aging, old, unknown }
    var version = 1
    var availability: Availability
    var vehicleName: String
    var battery: Double?
    var rangeKM: Double?
    var charging: Bool?
    var reportedAt: Date?
    var readFailed: Bool
    var demo: Bool
    var vehicleID: String?
    var locked: Bool?
    var climateOn: Bool?
    var summerTemperature: Double?
    var winterTemperature: Double?
    var activity: WidgetActivity?
    var cabinTarget: Double?

    static let signedOut = Self(availability: .signedOut, vehicleName: "IONIQ 5", readFailed: false, demo: false)

    func sanitized() -> Self {
        guard availability == .ready else {
            var empty = Self.signedOut
            empty.availability = availability
            return empty
        }
        var result = self
        result.vehicleName = String(vehicleName.prefix(60))
        if battery.map({ !$0.isFinite || !(0...100).contains($0) }) == true { result.battery = nil }
        if rangeKM.map({ !$0.isFinite || $0 < 0 }) == true { result.rangeKM = nil }
        if summerTemperature.map({ !$0.isFinite || !(14...31.5).contains($0) }) == true { result.summerTemperature = nil }
        if winterTemperature.map({ !$0.isFinite || !(14...31.5).contains($0) }) == true { result.winterTemperature = nil }
        if cabinTarget.map({ !$0.isFinite || !(14...31.5).contains($0) }) == true { result.cabinTarget = nil }
        return result
    }

    func freshness(at date: Date) -> Freshness {
        guard let reportedAt else { return .unknown }
        let age = date.timeIntervalSince(reportedAt)
        guard age >= -30 else { return .unknown }
        if age >= 1800 { return .old }
        if readFailed { return .aging }
        if age < 300 { return .fresh }
        return .aging
    }

    private func reportedLock(at date: Date) -> Bool? {
        guard availability == .ready, !readFailed, freshness(at: date) != .unknown else { return nil }
        if let activity, activity.action == .lock || activity.action == .unlock {
            if activity.pending || activity.phase == .unverified { return nil }
        }
        return locked
    }

    func lockSymbol(at date: Date) -> String {
        guard let locked = reportedLock(at: date) else { return "questionmark.circle" }
        return locked ? "lock.fill" : "lock.open.fill"
    }

    func lockActionTitle(at date: Date) -> String {
        guard freshness(at: date) == .fresh, let locked = reportedLock(at: date) else { return "Open car" }
        return locked ? "Unlock" : "Lock"
    }

    func lockStatusText(at date: Date) -> String {
        guard let locked = reportedLock(at: date) else { return "Lock unknown" }
        if freshness(at: date) == .fresh { return locked ? "Locked" : "Unlocked" }
        return locked ? "Last locked" : "Last unlocked"
    }

    var batteryText: String { battery.map { "\(Int($0.rounded()))%" } ?? "—%" }
    var rangeText: String {
        rangeKM.map { $0.formatted(.number.precision(.fractionLength(0))) + " km" } ?? "— km"
    }
    var chargingText: String {
        charging.map { $0 ? "Charging" : "Not charging" } ?? "Charge status unknown"
    }

    func freshForControls(at date: Date) -> Bool {
        guard !readFailed, let reportedAt else { return false }
        return (-30...90).contains(date.timeIntervalSince(reportedAt))
    }

    /// Future entries update the age color even if iOS delays the next provider call.
    func transitionDates(after date: Date) -> [Date] {
        var dates = [Date]()
        if let reportedAt, date.timeIntervalSince(reportedAt) >= -30 {
            dates = [reportedAt.addingTimeInterval(91), reportedAt.addingTimeInterval(300), reportedAt.addingTimeInterval(1800)]
        }
        if let activity, activity.pending { dates.append(activity.startedAt.addingTimeInterval(151)) }
        return dates.filter { $0 > date }.sorted()
    }
}
