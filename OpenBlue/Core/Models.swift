import Foundation

struct Vehicle: Identifiable, Equatable {
    let id: String
    let name: String
    let model: String
    let protocolVersion: Int
    var displayName: String {
        let custom = UserDefaults.standard.string(forKey: "p45.name." + id)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.flatMap { $0.isEmpty ? nil : $0 } ?? name
    }
}

struct Coordinate: Equatable {
    let latitude: Double
    let longitude: Double
}

struct VehicleStatus: Equatable {
    var battery: Double?
    var rangeKM: Double?
    var locked: Bool?
    var charging: Bool?
    var pluggedIn: Bool?
    var climateOn: Bool?
    var cabinTarget: Double?
    var acLimit: Int?
    var dcLimit: Int?
    var reportedAt: Date?
    var coordinate: Coordinate?
    var heatedWheel: Bool?
    var odometerKM: Double?
    var panels = CarPanels()

    static func parse(_ info: [String: Any]) -> Self {
        let status = info.object("vehicleStatus")
        let ev = status.object("evStatus")
        let limits = ev.object("reservChargeInfos")["targetSOClist"] as? [[String: Any]] ?? []
        let range = (ev["drvDistance"] as? [[String: Any]])?.first?
            .object("rangeByFuel").object("totalAvailableRange") ?? [:]
        let coord = info.object("vehicleLocation").object("coord")
        let lat = coord.number("lat"), lon = coord.number("lon")
        let coordinate: Coordinate?
        if let lat, let lon, (-90...90).contains(lat), (-180...180).contains(lon), lat != 0 || lon != 0 {
            coordinate = Coordinate(latitude: lat, longitude: lon)
        } else { coordinate = nil }
        let battery = ev.number("batteryStatus").flatMap { (0...100).contains($0) ? $0 : nil }
        let rawRange = range.number("value")
        // The EU API uses 1 for kilometres, 3 for miles. Preserve unknown units as unknown.
        let rangeKM = range.number("unit").flatMap { unit -> Double? in
            guard let rawRange, rawRange >= 0 else { return nil }
            return unit == 1 ? rawRange : (unit == 3 ? rawRange * 1.609344 : nil)
        }
        let odometer = info.object("odometer").isEmpty ? status.object("odometer") : info.object("odometer")
        let odometerKM: Double?
        if let value = odometer.number("value"), value.isFinite, value >= 0,
           let unit = odometer.number("unit"), [1, 2, 3].contains(unit) {
            let kilometres = unit == 1 ? value : value * 1.609344
            odometerKM = kilometres.isFinite ? kilometres : nil
        } else { odometerKM = nil }
        let temp = status.object("airTemp")
        let hex = (temp["value"] as? String)?.replacingOccurrences(of: "H", with: "")
        let target = hex.flatMap { Int($0, radix: 16) }.flatMap { (0...35).contains($0) ? 14 + Double($0) / 2 : nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Europe/Oslo")
        formatter.dateFormat = "yyyyMMddHHmmss"
        return Self(
            battery: battery, rangeKM: rangeKM, locked: status.flag("doorLock"),
            charging: ev.flag("batteryCharge"), pluggedIn: ev.number("batteryPlugin").map { $0 > 0 },
            climateOn: status.flag("airCtrlOn"), cabinTarget: temp.number("unit") == 0 ? target : nil,
            acLimit: limits.first { $0.number("plugType") == 1 }?.number("targetSOClevel").map(Int.init),
            dcLimit: limits.first { $0.number("plugType") == 0 }?.number("targetSOClevel").map(Int.init),
            reportedAt: (status["time"] as? String).flatMap(formatter.date(from:)), coordinate: coordinate,
            heatedWheel: status.number("steerWheelHeat").flatMap { $0 == 1 ? true : ([0, 2].contains($0) ? false : nil) },
            odometerKM: odometerKM,
            panels: CarPanels(frontLeft: status.object("doorOpen").flag("frontLeft"),
                              frontRight: status.object("doorOpen").flag("frontRight"),
                              rearLeft: status.object("doorOpen").flag("backLeft"),
                              rearRight: status.object("doorOpen").flag("backRight"),
                              hood: status.flag("hoodOpen"), tailgate: status.flag("trunkOpen"))
        )
    }

    static let demo = Self(battery: 62, rangeKM: 309, locked: true, charging: true,
                           pluggedIn: true, climateOn: false, cabinTarget: 22,
                           acLimit: 80, dcLimit: 90, reportedAt: Date(),
                           coordinate: Coordinate(latitude: 59.9139, longitude: 10.7522),
                           odometerKM: 52840,
                           panels: CarPanels(frontLeft: false, frontRight: false, rearLeft: false, rearRight: false, hood: false, tailgate: false))
}

enum CarPanel: String, CaseIterable, Identifiable {
    case frontLeft = "door_fl", frontRight = "door_fr", rearLeft = "door_rl", rearRight = "door_rr"
    case hood, tailgate
    var id: String { rawValue }
    var title: String {
        switch self {
        case .frontLeft: return tr("Front left door", "Venstre fordør")
        case .frontRight: return tr("Front right door", "Høyre fordør")
        case .rearLeft: return tr("Rear left door", "Venstre bakdør")
        case .rearRight: return tr("Rear right door", "Høyre bakdør")
        case .hood: return "Frunk"
        case .tailgate: return tr("Tailgate", "Bakluke")
        }
    }
}

enum CarPanelState: Equatable {
    case open, closed, unknown
    init(_ reportedOpen: Bool?) {
        switch reportedOpen {
        case true?: self = .open
        case false?: self = .closed
        case nil: self = .unknown
        }
    }
    var title: String {
        switch self {
        case .open: return tr("Open", "Åpen")
        case .closed: return tr("Closed", "Lukket")
        case .unknown: return tr("Unknown", "Ukjent")
        }
    }
}

struct CarPanels: Equatable {
    var frontLeft: Bool?
    var frontRight: Bool?
    var rearLeft: Bool?
    var rearRight: Bool?
    var hood: Bool?
    var tailgate: Bool?
    subscript(_ panel: CarPanel) -> Bool? {
        switch panel {
        case .frontLeft: return frontLeft
        case .frontRight: return frontRight
        case .rearLeft: return rearLeft
        case .rearRight: return rearRight
        case .hood: return hood
        case .tailgate: return tailgate
        }
    }
    func state(of panel: CarPanel) -> CarPanelState { CarPanelState(self[panel]) }
    var accessibilitySummary: String {
        CarPanel.allCases.map { "\($0.title): \(state(of: $0).title.lowercased())" }.joined(separator: ", ")
    }
    var open: [CarPanel] { CarPanel.allCases.filter { self[$0] == true } }
    var complete: Bool { CarPanel.allCases.allSatisfy { self[$0] != nil } }
    var summary: String {
        if open.count == 1 { return tr("\(open[0].title) open", "\(open[0].title) åpen") + (complete ? "" : tr(" · partial status", " · delvis status")) }
        if open.count > 1 { return tr("\(open.count) doors or hatches open", "\(open.count) dører/luker åpne") + (complete ? "" : tr(" · partial status", " · delvis status")) }
        return complete ? tr("Doors and hatches closed", "Dører og luker lukket") : tr("Door status incomplete", "Dør-/lukestatus delvis eller ukjent")
    }
}

enum StatusAge: Equatable {
    case fresh, aging, old, unknown
    static func resolve(_ reportedAt: Date?, now: Date = Date()) -> Self {
        guard let reportedAt else { return .unknown }
        let age = now.timeIntervalSince(reportedAt)
        guard age >= -30 else { return .unknown }
        if age < 300 { return .fresh }
        if age < 1800 { return .aging }
        return .old
    }
}

struct AccountSession: Codable {
    let deviceID: String
    let accessToken: String
    let expiresAt: Date
    // Optional so existing installations decode their old Keychain item.
    var renewal: CCICredentials? = nil
}

enum ClimateDisplayState: Equatable {
    case on, off, staleOn, staleOff, unknown, starting, stopping, waitingForOn, waitingForOff

    static func resolve(status: VehicleStatus, readFailed: Bool, pending: Bool?, acknowledged: Bool, now: Date = Date()) -> Self {
        if let pending {
            if acknowledged { return pending ? .waitingForOn : .waitingForOff }
            return pending ? .starting : .stopping
        }
        guard let on = status.climateOn else { return .unknown }
        let recent = status.reportedAt.map { (-30...90).contains(now.timeIntervalSince($0)) } ?? false
        if readFailed || !recent { return on ? .staleOn : .staleOff }
        return on ? .on : .off
    }

    var title: String {
        switch self {
        case .on: return tr("Climate on", "Klima på")
        case .off: return tr("Climate off", "Klima er av")
        case .staleOn: return tr("Last reported on", "Sist meldt på")
        case .staleOff: return tr("Last reported off", "Sist rapportert: av")
        case .unknown: return tr("Climate unknown", "Klimastatus ukjent")
        case .starting: return tr("Starting climate …", "Starter klima …")
        case .stopping: return tr("Stopping climate …", "Stopper klima …")
        case .waitingForOn: return tr("Start confirmed · awaiting status", "Start bekreftet · venter på ny status")
        case .waitingForOff: return tr("Stop confirmed · awaiting status", "Stopp bekreftet · venter på ny status")
        }
    }
    var pending: Bool {
        [.starting, .stopping, .waitingForOn, .waitingForOff].contains(self)
    }
    var uncertain: Bool { [.staleOn, .staleOff, .unknown].contains(self) }
}

enum CarCommand {
    case lock, unlock, climateStart(temperature: Double, defrost: Bool, heatedWheel: Bool = false, heatedRear: Bool = false), climateStop
    case chargeLimits(ac: Int, dc: Int)

    var label: String {
        switch self {
        case .lock: return tr("Lock", "Lås")
        case .unlock: return tr("Unlock", "Lås opp")
        case .climateStart: return tr("Climate start", "Start av klima")
        case .climateStop: return tr("Climate stop", "Stopp av klima")
        case .chargeLimits: return tr("Charge limits", "Ladegrenser")
        }
    }
}

struct ClimateRun: Equatable {
    let preset: ClimatePreset
    let season: PresetSeason?
    let sentAt: Date

    func matchesReport(_ status: VehicleStatus) -> Bool {
        guard let target = status.cabinTarget, let reported = status.reportedAt else { return false }
        return abs(target - preset.temperature) < 0.25 && reported >= sentAt.addingTimeInterval(-5)
    }
}

struct ClimateButtonPresentation: Equatable {
    enum Phase { case ready, starting, waitingForOn, running, stale, stopping, waitingForOff }
    let phase: Phase
    let season: PresetSeason?

    static func resolve(display: ClimateDisplayState, status: VehicleStatus, run: ClimateRun?,
                        preset: ClimatePreset, favorite: PresetSeason? = nil) -> Self {
        guard let run,
              (run.preset == preset && (favorite == nil || favorite == run.season)) || (favorite == nil && display.pending) else {
            return Self(phase: .ready, season: nil)
        }
        let phase: Phase
        switch display {
        case .starting: phase = .starting
        case .waitingForOn: phase = .waitingForOn
        case .stopping: phase = .stopping
        case .waitingForOff: phase = .waitingForOff
        case .on: phase = run.matchesReport(status) ? .running : .ready
        case .staleOn: phase = run.matchesReport(status) ? .stale : .ready
        default: phase = .ready
        }
        return Self(phase: phase, season: run.season)
    }

    var title: String? {
        switch phase {
        case .ready, .stale: return nil
        case .starting: return tr("Starting …", "Starter …")
        case .waitingForOn, .waitingForOff: return tr("Awaiting status", "Venter på status")
        case .running:
            switch season {
            case .summer: return tr("Summer climate on", "Sommerklima på")
            case .winter: return tr("Winter climate on", "Vinterklima på")
            case nil: return tr("Climate on", "Klima på")
            }
        case .stopping: return tr("Stopping …", "Stopper …")
        }
    }
    var detail: String? {
        switch phase {
        case .starting, .stopping: return tr("Waiting for car", "Venter på bilen")
        case .waitingForOn: return tr("Start confirmed", "Start bekreftet")
        case .waitingForOff: return tr("Stop confirmed", "Stopp bekreftet")
        case .stale: return tr("Last reported on", "Sist meldt på")
        default: return nil
        }
    }
    var animatesActivity: Bool { phase == .running }
    var showsProgress: Bool { [.starting, .waitingForOn, .stopping, .waitingForOff].contains(phase) }
    var preventsStart: Bool { phase != .ready && phase != .stale }
}

enum AppTab: Hashable { case car, climate, charging, map }

enum PresetSeason: String, Codable, CaseIterable, Identifiable {
    case summer, winter
    var id: String { rawValue }
    var title: String { self == .summer ? tr("Summer", "Sommer") : tr("Winter", "Vinter") }
    var symbol: String { self == .summer ? "sun.max.fill" : "snowflake" }
}

struct ClimatePreset: Codable, Equatable {
    var temperature: Double
    var defrost: Bool
    var heatedWheel: Bool
    var heatedRear: Bool

    static let summer = Self(temperature: 20, defrost: false, heatedWheel: false, heatedRear: false)
    static let winter = Self(temperature: 23, defrost: true, heatedWheel: true, heatedRear: true)
    var isValid: Bool {
        temperature.isFinite && (14...31.5).contains(temperature) && (temperature * 2).rounded() == temperature * 2
    }
    var command: CarCommand {
        .climateStart(temperature: temperature, defrost: defrost, heatedWheel: heatedWheel, heatedRear: heatedRear)
    }
}

struct ClimatePresets: Codable, Equatable {
    var summer: ClimatePreset = .summer
    var winter: ClimatePreset = .winter
    subscript(_ season: PresetSeason) -> ClimatePreset {
        get { season == .summer ? summer : winter }
        set { if season == .summer { summer = newValue } else { winter = newValue } }
    }
    static let storageKey = "p45.climatePresets.v1"
    static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: storageKey),
              let value = try? JSONDecoder().decode(Self.self, from: data),
              value.summer.isValid, value.winter.isValid else { return Self() }
        return value
    }
    func save(to defaults: UserDefaults = .standard) throws {
        guard summer.isValid, winter.isValid else { throw CarError.message(tr("Invalid preset temperature.", "Ugyldig temperatur i klimafavoritt.")) }
        defaults.set(try JSONEncoder().encode(self), forKey: Self.storageKey)
    }
}

enum CarError: LocalizedError {
    case message(String)
    case commandRejected
    case authenticationRequired
    case commandUnconfirmed
    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        case .commandRejected: return tr("The car could not complete the command.", "Bilen kunne ikke utføre kommandoen.")
        case .authenticationRequired: return tr("Hyundai requires you to sign in again.", "Hyundai krever ny innlogging. Logg inn igjen for å fortsette.")
        case .commandUnconfirmed: return tr("The car has not confirmed the command yet. Check myHyundai before trying again.", "Ingen bekreftelse fra bilen ennå. Kommandoen kan fortsatt bli utført. Kontroller myHyundai før du prøver igjen.")
        }
    }
}

enum CommandProgress { case sending, waiting }
enum CommandOutcome: Equatable { case notSent, confirmed, failed, unconfirmed }

extension Dictionary where Key == String, Value == Any {
    func object(_ key: String) -> [String: Any] { self[key] as? [String: Any] ?? [:] }
    func number(_ key: String) -> Double? {
        if let number = self[key] as? NSNumber { return number.doubleValue }
        if let text = self[key] as? String { return Double(text) }
        return nil
    }
    func flag(_ key: String) -> Bool? {
        guard let value = number(key), value == 0 || value == 1 else { return nil }
        return value == 1
    }
}
