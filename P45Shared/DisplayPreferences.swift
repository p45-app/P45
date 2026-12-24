import Foundation
import Observation
import WidgetKit

struct DisplayOptions: Codable, Equatable {
    enum Language: String, Codable { case system, english, norwegian }
    enum Clock: String, Codable { case system, twelve, twentyFour }
    enum Theme: String, Codable { case system, light, dark }
    var language: Language = .system
    var clock: Clock = .system
    var theme: Theme = .dark
    var fahrenheit = false
    var miles = false
    var showMileage = false
    var widgetPreset: WidgetFavorite?
    var haptics = true
    var refreshSeconds = 45
    var summer = true
    var winter = true

    var norwegian: Bool {
        switch language {
        case .norwegian: return true
        case .english: return false
        case .system:
            let code = Locale.preferredLanguages.first?.prefix(2).lowercased() ?? ""
            return ["no", "nb", "nn"].contains(code)
        }
    }

    var twelveHour: Bool {
        switch clock {
        case .twelve: return true
        case .twentyFour: return false
        case .system:
            let format = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .autoupdatingCurrent)
            return format?.contains("a") == true
        }
    }

    var locale: Locale {
        let language = norwegian ? "nb-NO" : "en-GB"
        return Locale(identifier: language + (twelveHour ? "-u-hc-h12" : "-u-hc-h23"))
    }

    func time(_ date: Date, seconds: Bool = false, zone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        let suffix = seconds ? ":ss" : ""
        formatter.dateFormat = twelveHour ? "h:mm" + suffix + " a" : "HH:mm" + suffix
        return formatter.string(from: date)
    }

    func timestamp(_ date: Date, seconds: Bool = false) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).locale(locale)) + " " + time(date, seconds: seconds)
    }

    func temperature(_ celsius: Double, unit: Bool = true) -> String {
        let value = fahrenheit ? celsius * 1.8 + 32 : celsius
        let number = value.formatted(.number.locale(locale).precision(.fractionLength(0...1)))
        return number + "°" + (unit ? (fahrenheit ? "F" : "C") : "")
    }

    func distance(_ km: Double?) -> String {
        let value = km.map { miles ? $0 / 1.609344 : $0 }
        let number = value?.formatted(.number.locale(locale).precision(.fractionLength(0))) ?? "—"
        return number + (miles ? " mi" : " km")
    }
}

@Observable
final class DisplayPreferences {
    private static let key = "P45.display.v1"
    private static let defaults: UserDefaults = {
        for group in WidgetSharing.groupCandidates(info: Bundle.main.infoDictionary ?? [:]) {
            if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil,
               let suite = UserDefaults(suiteName: group) { return suite }
        }
        return .standard
    }()

    static func load() -> DisplayOptions {
        guard let data = defaults.data(forKey: key),
              let options = try? JSONDecoder().decode(DisplayOptions.self, from: data) else { return DisplayOptions() }
        return options
    }

    static let shared = DisplayPreferences()
    var options = DisplayPreferences.load() {
        didSet {
            guard oldValue != options, let data = try? JSONEncoder().encode(options) else { return }
            Self.defaults.set(data, forKey: Self.key)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetSharing.kind)
        }
    }
}

var displayOptions: DisplayOptions {
    #if P45_WIDGET_EXTENSION
    return DisplayPreferences.load()
    #else
    return DisplayPreferences.shared.options
    #endif
}

func tr(_ english: String, _ norwegian: String) -> String {
    displayOptions.norwegian ? norwegian : english
}
