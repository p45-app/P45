import Foundation

/// Only timestamps/opaque vehicle IDs are saved here. Authentication stays in Keychain.
struct ForegroundRefreshPolicy {
    static let absence: TimeInterval = 600
    static let statusAge: TimeInterval = 300
    private let defaults: UserDefaults
    private var active = false

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    mutating func becameActive(now: Date) -> Bool {
        guard !active else { return false }
        active = true
        let previous = defaults.object(forKey: "p45.lastSeen") as? Date
        defaults.set(now, forKey: "p45.lastSeen")
        // A first launch also qualifies, but fresh cached status prevents a wake.
        return previous.map { now.timeIntervalSince($0) >= Self.absence } ?? true
    }

    mutating func enteredBackground(now: Date) {
        guard active else { return }
        active = false
        defaults.set(now, forKey: "p45.lastSeen")
    }

    func shouldWake(vehicleID: String, reportedAt: Date?, readFailed: Bool, now: Date) -> Bool {
        guard !readFailed else { return false }
        if defaults.string(forKey: "p45.lastLiveVehicle") == vehicleID,
           let last = defaults.object(forKey: "p45.lastLiveRead") as? Date,
           now.timeIntervalSince(last) < Self.absence { return false }
        if let reportedAt, (-30..<Self.statusAge).contains(now.timeIntervalSince(reportedAt)) { return false }
        return true
    }

    func recordLiveRead(vehicleID: String, now: Date) {
        // Record attempts too: a timeout may still have woken the vehicle.
        defaults.set(vehicleID, forKey: "p45.lastLiveVehicle")
        defaults.set(now, forKey: "p45.lastLiveRead")
    }
}
