import Foundation

enum WidgetAction: String, Codable, CaseIterable, Hashable, Sendable {
    case lock, unlock, summer, winter, stopClimate, refreshStatus, openClimate, openApp
}

enum WidgetFavorite: String, Codable, CaseIterable, Hashable, Sendable { case summer, winter }

struct WidgetActivity: Codable, Equatable {
    enum Phase: String, Codable { case checking, sending, waiting, confirmed, unverified, failed }
    var action: WidgetAction
    var vehicleID: String
    var phase: Phase
    var startedAt: Date
    var previousReport: Date?
    var targetTemperature: Double?

    var pending: Bool { phase == .checking || phase == .sending || phase == .waiting }
    func needsReview(at date: Date) -> Bool { phase == .unverified || (pending && date.timeIntervalSince(startedAt) > 150) }
    func title(at date: Date) -> String {
        if needsReview(at: date) { return phase == .checking ? tr("Refresh in P45", "Hent status i P45") : tr("Check status in P45", "Status må sjekkes i P45") }
        switch phase {
        case .checking: return tr("Refreshing …", "Henter status …")
        case .sending: return tr("Sending …", "Sender …")
        case .waiting: return tr("Waiting for car …", "Venter på bilen …")
        case .confirmed: return tr("Confirmed by car", "Bekreftet fra bilen")
        case .unverified: return tr("Check status in P45", "Status må sjekkes i P45")
        case .failed: return tr("Action failed · open P45", "Kunne ikke utføre · åpne P45")
        }
    }

    func matches(locked: Bool?, climateOn: Bool?, temperature: Double?, reportedAt: Date?) -> Bool {
        guard let reportedAt, reportedAt >= startedAt.addingTimeInterval(-5),
              previousReport.map({ reportedAt > $0 }) ?? true else { return false }
        switch action {
        case .lock: return locked == true
        case .unlock: return locked == false
        case .stopClimate: return climateOn == false
        case .summer, .winter:
            guard climateOn == true, let targetTemperature, let temperature else { return false }
            return abs(temperature - targetTemperature) < 0.25
        default: return false
        }
    }
}

struct WidgetActionReceiptStorage {
    let directory: URL?
    private var file: URL? { directory?.appendingPathComponent("p45-widget-action.json") }
    func load() -> WidgetActivity? {
        guard let file, let data = try? Data(contentsOf: file), data.count < 8192 else { return nil }
        return try? JSONDecoder().decode(WidgetActivity.self, from: data)
    }
    func save(_ activity: WidgetActivity) throws {
        guard let file else { throw CocoaError(.fileWriteNoPermission) }
        var options: Data.WritingOptions = [.atomic]
        #if canImport(Darwin)
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try JSONEncoder().encode(activity).write(to: file, options: options)
    }
    func clear() throws {
        guard let file, FileManager.default.fileExists(atPath: file.path) else { return }
        try FileManager.default.removeItem(at: file)
    }
}

struct WidgetControl: Equatable {
    let action: WidgetAction
    let title: String
    let symbol: String
    var disabled = false

    static func resolve(_ snapshot: WidgetSnapshot, small: Bool, favorite: WidgetFavorite, now: Date) -> [Self] {
        guard snapshot.availability == .ready, snapshot.vehicleID != nil else {
            return [Self(action: .openApp, title: tr("Open P45", "Åpne P45"), symbol: "arrow.up.forward.app")]
        }
        let lock = Self(action: .openApp, title: snapshot.lockActionTitle(at: now), symbol: snapshot.lockSymbol(at: now))
        if let activity = snapshot.activity {
            if activity.needsReview(at: now) {
                return [Self(action: .openApp, title: tr("Check status", "Sjekk status"), symbol: "arrow.up.forward.app")]
            }
            if activity.pending {
                return [Self(action: .openApp, title: activity.title(at: now), symbol: "ellipsis", disabled: true)]
            }
        }
        guard snapshot.freshForControls(at: now) else {
            return [lock, Self(action: .openClimate, title: tr("Climate", "Klima"), symbol: "fanblades")]
        }
        if snapshot.climateOn == true {
            let stop = Self(action: .stopClimate, title: tr("Stop climate", "Stopp klima"), symbol: "power")
            return small ? [lock, stop] : [lock, Self(action: .openClimate, title: tr("Climate on", "Klima på"), symbol: "fanblades.fill"), stop]
        }
        guard snapshot.climateOn == false else {
            return [lock, Self(action: .openClimate, title: tr("Climate", "Klima"), symbol: "fanblades")]
        }
        func preset(_ favorite: WidgetFavorite) -> Self {
            let temp = favorite == .summer ? snapshot.summerTemperature : snapshot.winterTemperature
            let label = favorite == .summer ? tr("Summer", "Sommer") : tr("Winter", "Vinter")
            return Self(action: favorite == .summer ? .summer : .winter,
                title: label + (temp.map { " " + displayOptions.temperature($0, unit: false) } ?? ""),
                symbol: favorite == .summer ? "sun.max" : "snowflake")
        }
        return small ? [lock, preset(favorite)] : [lock, preset(.summer), preset(.winter)]
    }
}
