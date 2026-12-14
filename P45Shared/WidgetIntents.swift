#if canImport(AppIntents)
import AppIntents
import Foundation

extension WidgetAction: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Bilhandling" }
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] {
        [.lock: "Lås", .unlock: "Lås opp", .summer: "Sommer", .winter: "Vinter",
         .stopClimate: "Stopp klima", .refreshStatus: "Hent status", .openClimate: "Klima", .openApp: "Åpne P45"]
    }
}
extension WidgetFavorite: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Klimafavoritt" }
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] { [.summer: "Sommer", .winter: "Vinter"] }
}

struct P45WidgetConfiguration: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "P45-widget" }
    static var description: IntentDescription { "Velg klimafavoritt for den lille widgeten." }
    @Parameter(title: "Klimafavoritt", default: .winter) var favorite: WidgetFavorite
}

struct RefreshStatusWidgetIntent: AppIntent {
    static var title: LocalizedStringResource { "Hent status" }
    static var isDiscoverable: Bool { false }
    @Parameter(title: "Bil") var vehicleID: String
    @Parameter(title: "Demo") var demo: Bool
    init() {}
    init(vehicleID: String, demo: Bool) {
        self.vehicleID = vehicleID
        self.demo = demo
    }

    func perform() async throws -> some IntentResult {
        #if P45_WIDGET_EXTENSION
        try WidgetIntentError.requireAppProcess()
        #else
        let worker = await WidgetActionCoordinator.shared
        if await worker.run(.refreshStatus, vehicleID: vehicleID, demo: demo, foreground: false) == .foregroundRequired {
            try await requestToContinueInForeground()
            _ = await worker.run(.refreshStatus, vehicleID: vehicleID, demo: demo, foreground: true)
        }
        #endif
        return .result()
    }
}

struct VehicleWidgetIntent: AppIntent {
    static var title: LocalizedStringResource { "Bilhandling fra P45-widget" }
    static var isDiscoverable: Bool { false }
    @Parameter(title: "Handling") var action: WidgetAction
    @Parameter(title: "Bil") var vehicleID: String
    @Parameter(title: "Demo") var demo: Bool

    init() {}
    init(action: WidgetAction, vehicleID: String, demo: Bool) {
        self.action = action; self.vehicleID = vehicleID; self.demo = demo
    }

    func perform() async throws -> some IntentResult {
        #if P45_WIDGET_EXTENSION
        try WidgetIntentError.requireAppProcess()
        #else
        if action == .unlock { throw WidgetIntentError.openApp }
        let outcome = await WidgetActionCoordinator.shared.run(action, vehicleID: vehicleID, demo: demo, foreground: false)
        if outcome == .foregroundRequired {
            try await requestToContinueInForeground()
            _ = await WidgetActionCoordinator.shared.run(action, vehicleID: vehicleID, demo: demo, foreground: true)
        } else if outcome == .reviewRequired {
            try await requestToContinueInForeground()
        }
        #endif
        return .result()
    }
}

struct UnlockFromWidgetIntent: AppIntent {
    static var title: LocalizedStringResource { "Lås opp med P45" }
    static var openAppWhenRun: Bool { true }
    static var isDiscoverable: Bool { false }
    @Parameter(title: "Bil") var vehicleID: String
    @Parameter(title: "Demo") var demo: Bool
    init() {}
    init(vehicleID: String, demo: Bool) { self.vehicleID = vehicleID; self.demo = demo }
    func perform() async throws -> some IntentResult {
        #if P45_WIDGET_EXTENSION
        try WidgetIntentError.requireAppProcess()
        #else
        await MainActor.run { CarStore.shared.selectedTab = .car }
        #endif
        return .result()
    }
}

#if !P45_WIDGET_EXTENSION
@available(iOSApplicationExtension, unavailable)
extension VehicleWidgetIntent: ForegroundContinuableIntent {}
@available(iOSApplicationExtension, unavailable)
extension RefreshStatusWidgetIntent: ForegroundContinuableIntent {}
#endif

private enum WidgetIntentError: LocalizedError {
    case openApp
    static func requireAppProcess() throws { throw Self.openApp }
    var errorDescription: String? { "Åpne P45 for å fortsette." }
}
#endif
