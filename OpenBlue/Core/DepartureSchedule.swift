import Foundation

enum DepartureWeekday: Int, CaseIterable, Identifiable, Sendable {
    case monday = 1, tuesday, wednesday, thursday, friday, saturday, sunday = 0
    var id: Int { rawValue }
    var shortName: String { [tr("Su", "Sø"), tr("Mo", "Ma"), tr("Tu", "Ti"), tr("We", "On"), tr("Th", "To"), "Fr", tr("Sa", "Lø")][rawValue] }
    var title: String { [tr("Sunday", "Søndag"), tr("Monday", "Mandag"), tr("Tuesday", "Tirsdag"), tr("Wednesday", "Onsdag"), tr("Thursday", "Torsdag"), tr("Friday", "Fredag"), tr("Saturday", "Lørdag")][rawValue] }
}

struct DepartureDraft: Equatable, Sendable {
    var enabled = false
    var hour = 7
    var minute = 30
    var days = [1, 2, 3, 4, 5]
    var temperature = 22.0
    var defrost = false
    var timeText: String { String(format: "%02d:%02d", hour, minute) }
    var valid: Bool {
        !enabled || ((0...23).contains(hour) && (0...59).contains(minute)
            && !days.isEmpty && days.allSatisfy { (0...6).contains($0) }
            && Set(days).count == days.count && temperature.isFinite
            && (17...27).contains(temperature) && temperature * 2 == (temperature * 2).rounded())
    }
}

struct DeparturePlan: Equatable, Sendable {
    let departureEnabled: Bool
    let climateEnabled: Bool
    let hour: Int
    let minute: Int
    let days: [Int]
    let temperature: Double
    let defrost: Bool
    let heating: Int
    var active: Bool { departureEnabled && climateEnabled }
    var unused: Bool { !departureEnabled && !climateEnabled && days == [9] }

    func sameUneditedPlan(as other: Self) -> Bool {
        if self == other { return true }
        // An unused legacy slot reports a 14 °C placeholder. The reservation
        // writer's range is 17–27 °C; this is not an enabled climate setting.
        return unused && other.unused && hour == other.hour && minute == other.minute
            && defrost == other.defrost && heating == other.heating
            && min(27, max(17, temperature)) == min(27, max(17, other.temperature))
    }

    var draft: DepartureDraft {
        DepartureDraft(enabled: active, hour: hour, minute: minute,
            days: days == [9] ? [1, 2, 3, 4, 5] : days,
            temperature: active ? temperature : min(27, max(17, temperature)), defrost: defrost)
    }
}

struct DepartureScheduleSnapshot: Equatable, Sendable {
    let plans: [DeparturePlan]
    let reportedAt: Date?
    let fetchedAt: Date
    // Immutable JSON keeps settings that the editor does not expose intact.
    private let settings: Data

    private static func incomplete(_ field: String) -> CarError {
        .message(tr("Hyundai returned incomplete departure settings (\(field)). Fetch the schedule again.", "Hyundai sendte ufullstendige eller ukjente avreiseinnstillinger (\(field)). Ingen plan er endret. Prøv Hent fra bilen."))
    }

    static func parse(_ info: [String: Any], now: Date = Date()) throws -> Self {
        let reservations = info.object("vehicleStatus").object("evStatus").object("reservChargeInfos")
        guard let chargeFlag = reservations.flag("reservFlag") else { throw incomplete("charging schedule") }
        let offPeak = reservations.object("offpeakPowerInfo")
        guard let priority = offPeak.number("offPeakPowerFlag"), [0, 1, 2].contains(priority) else {
            throw incomplete("charging time")
        }
        let window = offPeak.object("offPeakPowerTime1")
        _ = try parseClock(window.object("starttime"), allowUnset: true)
        _ = try parseClock(window.object("endtime"), allowUnset: true)
        var payload: [String: Any] = ["offPeakPowerInfo": offPeak, "reservFlag": chargeFlag ? 1 : 0]
        var plans = [DeparturePlan]()
        for (index, key) in ["reservChargeInfo", "reserveChargeInfo2"].enumerated() {
            var slot = reservations.object(key).object("reservChargeInfoDetail")
            guard let enabled = slot.flag("reservChargeSet") else { throw incomplete(tr("departure \(index + 1)", "avreise \(index + 1)")) }
            var timing = slot.object("reservInfo")
            guard let rawDays = timing["day"] as? [Any], !rawDays.isEmpty else { throw incomplete("weekdays") }
            let days = try rawDays.map { value -> Int in
                guard let number = value as? NSNumber, number.doubleValue == Double(number.intValue) else {
                    throw incomplete("weekdays")
                }
                return number.intValue
            }
            guard Set(days).count == days.count,
                  days.allSatisfy({ (0...6).contains($0) }) || (!enabled && days == [9]) else {
                throw incomplete("weekdays")
            }
            let clock = try parseClock(timing.object("time"), allowUnset: !enabled)
            var climate = slot.object("reservFatcSet")
            var air = climate.object("airTemp")
            guard let on = climate.flag("airCtrl"), let defrost = climate.flag("defrost"),
                  let heating = climate.number("heating1"), (0...4).contains(heating), heating.rounded() == heating,
                  air.number("unit") == 0, let kind = air.number("hvacTempType"), [0, 1].contains(kind) else {
                throw incomplete("climate options")
            }
            let temperature = try parseTemperature(air["value"])
            plans.append(DeparturePlan(departureEnabled: enabled, climateEnabled: on,
                hour: clock.0, minute: clock.1, days: days.sorted(), temperature: temperature,
                defrost: defrost, heating: Int(heating)))
            // The v2 reservation command takes decimal temperatures, even when
            // the legacy status read encodes the same value as e.g. 12H.
            let unused = !enabled && !on && days == [9]
            let wireTemperature = unused ? min(27, max(17, temperature)) : temperature
            air["value"] = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), wireTemperature)
            air["hvacTempType"] = 1
            timing["day"] = days.sorted()
            slot["reservInfo"] = timing
            slot["reservChargeSet"] = enabled
            climate["airCtrl"] = on ? 1 : 0
            climate["defrost"] = defrost
            climate["heating1"] = Int(heating)
            climate["airTemp"] = air
            slot["reservFatcSet"] = climate
            payload["reservChargeInfo\(index + 1)"] = slot
        }
        return Self(plans: plans, reportedAt: VehicleStatus.parse(info).reportedAt, fetchedAt: now,
                    settings: try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]))
    }

    func sameSettings(as other: Self) -> Bool { settings == other.settings }

    func payload(editing index: Int, draft: DepartureDraft) throws -> [String: Any] {
        guard plans.indices.contains(index), draft.valid else {
            throw CarError.message(tr("Choose a valid departure time, at least one weekday and a temperature from 17 to 27 °C in half-degree steps.", "Velg gyldig avreisetid, minst én ukedag og 17–27 °C i halve grader."))
        }
        var payload = try basePayload()
        let key = "reservChargeInfo\(index + 1)"
        var slot = payload.object(key)
        var climate = slot.object("reservFatcSet")
        climate["airCtrl"] = draft.enabled ? 1 : 0
        if draft.enabled {
            slot["reservChargeSet"] = true
            var timing = slot.object("reservInfo")
            timing["day"] = draft.days.sorted()
            var time = timing.object("time")
            time["time"] = String(format: "%02d%02d", draft.hour % 12 == 0 ? 12 : draft.hour % 12, draft.minute)
            time["timeSection"] = draft.hour >= 12 ? 1 : 0
            timing["time"] = time
            slot["reservInfo"] = timing
            var air = climate.object("airTemp")
            air["value"] = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), draft.temperature)
            air["hvacTempType"] = 1
            air["unit"] = 0
            climate["airTemp"] = air
            climate["defrost"] = draft.defrost
        }
        // Disabling climate leaves the departure time/day/enable flag in place:
        // scheduled charging may still depend on that departure slot.
        slot["reservFatcSet"] = climate
        payload[key] = slot
        return payload
    }

    func matches(index: Int, draft: DepartureDraft) -> Bool {
        guard plans.indices.contains(index) else { return false }
        let plan = plans[index]
        if !draft.enabled { return !plan.climateEnabled }
        return plan.active && plan.hour == draft.hour && plan.minute == draft.minute
            && plan.days == draft.days.sorted() && abs(plan.temperature - draft.temperature) < 0.01
            && plan.defrost == draft.defrost
    }

    func preservesOtherSettings(from original: Self, editing index: Int) -> Bool {
        guard plans.indices.contains(index), original.plans.indices.contains(index) else { return false }
        let other = 1 - index
        guard plans[other].sameUneditedPlan(as: original.plans[other]),
              let current = try? basePayload(), let old = try? original.basePayload(),
              let currentWindow = try? JSONSerialization.data(withJSONObject: current.object("offPeakPowerInfo"), options: [.sortedKeys]),
              let oldWindow = try? JSONSerialization.data(withJSONObject: old.object("offPeakPowerInfo"), options: [.sortedKeys]) else { return false }
        return currentWindow == oldWindow
            && current.number("reservFlag") == old.number("reservFlag")
            && plans[index].heating == original.plans[index].heating
    }

    private func basePayload() throws -> [String: Any] {
        guard let value = try JSONSerialization.jsonObject(with: settings) as? [String: Any] else {
            throw Self.incomplete("schedule format")
        }
        return value
    }

    private static func parseTemperature(_ value: Any?) throws -> Double {
        let temperature: Double?
        if let string = value as? String, string.uppercased().hasSuffix("H") {
            let digits = String(string.dropLast())
            temperature = Int(digits, radix: 16).flatMap { (0...35).contains($0) ? 14 + Double($0) / 2 : nil }
        } else if let string = value as? String { temperature = Double(string) }
        else { temperature = (value as? NSNumber)?.doubleValue }
        guard let temperature, temperature.isFinite, (14...31.5).contains(temperature),
              temperature * 2 == (temperature * 2).rounded() else { throw incomplete("temperature") }
        return temperature
    }

    private static func parseClock(_ value: [String: Any], allowUnset: Bool) throws -> (Int, Int) {
        guard let text = value["time"] as? String, text.count == 4,
              text.utf8.allSatisfy({ (48...57).contains($0) }),
              let hour = Int(text.prefix(2)), let minute = Int(text.suffix(2)), (0...59).contains(minute),
              let section = value.number("timeSection"), [0, 1].contains(section) else { throw incomplete("time") }
        if hour == 0 && minute == 0 && allowUnset { return (0, 0) }
        guard (1...12).contains(hour) else { throw incomplete("time") }
        return (hour % 12 + (section == 1 ? 12 : 0), minute)
    }

    static func demo() -> Self {
        let slot: [String: Any] = ["reservChargeSet": false,
            "reservInfo": ["day": [1, 2, 3, 4, 5], "time": ["time": "0730", "timeSection": 0]],
            "reservFatcSet": ["airCtrl": 0, "defrost": false, "heating1": 0,
                "airTemp": ["value": "22.0", "unit": 0, "hvacTempType": 1]]]
        let info: [String: Any] = ["vehicleStatus": ["evStatus": ["reservChargeInfos": [
            "reservChargeInfo": ["reservChargeInfoDetail": slot],
            "reserveChargeInfo2": ["reservChargeInfoDetail": slot], "reservFlag": 0,
            "offpeakPowerInfo": ["offPeakPowerFlag": 0, "offPeakPowerTime1": [
                "starttime": ["time": "1200", "timeSection": 0], "endtime": ["time": "1200", "timeSection": 0]]]]]]]
        // This constant is a UI demo, not an API-response fixture.
        return try! parse(info)
    }

    func demoApplying(index: Int, draft: DepartureDraft) throws -> Self {
        let payload = try payload(editing: index, draft: draft)
        return try Self.parse(["vehicleStatus": ["evStatus": ["reservChargeInfos": [
            "reservChargeInfo": ["reservChargeInfoDetail": payload.object("reservChargeInfo1")],
            "reserveChargeInfo2": ["reservChargeInfoDetail": payload.object("reservChargeInfo2")],
            "reservFlag": payload["reservFlag"]!, "offpeakPowerInfo": payload.object("offPeakPowerInfo")]]]])
    }
}

struct DepartureSubmission: Sendable {
    let sentAt = Date()
    let recordID: String?
    let baseline: DepartureScheduleSnapshot
    let index: Int
    let draft: DepartureDraft
    func verified(by snapshot: DepartureScheduleSnapshot) -> Bool {
        guard snapshot.matches(index: index, draft: draft),
              snapshot.preservesOtherSettings(from: baseline, editing: index) else { return false }
        if draft.enabled { return true }
        let old = baseline.plans[index], updated = snapshot.plans[index]
        return old.departureEnabled == updated.departureEnabled && old.hour == updated.hour
            && old.minute == updated.minute && old.days == updated.days
            && old.temperature == updated.temperature && old.defrost == updated.defrost
    }
}

enum DepartureSaveState: Equatable {
    case idle, sending, verifying, verified, unverified
}

struct DepartureWriteUncertain: LocalizedError {
    let submission: DepartureSubmission
    var errorDescription: String? {
        tr("No reply received. Fetch the schedule to check whether it was saved before trying again.", "Svaret på lagringen mangler. Endringen kan være sendt til bilen. Hent fra bilen før du prøver å lagre igjen.")
    }
}
