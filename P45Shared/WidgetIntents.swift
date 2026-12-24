#if canImport(AppIntents)
import AppIntents
import Foundation

extension WidgetAction: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Vehicle action" }
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] {
        [.lock: "Lock", .unlock: "Unlock", .summer: "Summer", .winter: "Winter",
         .stopClimate: "Stop climate", .refreshStatus: "Refresh status", .openClimate: "Climate", .openApp: "Open P45"]
    }
}
extension WidgetFavorite: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Climate preset" }
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] { [.summer: "Summer", .winter: "Winter"] }
}

struct P45WidgetConfiguration: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "P45 widget" }
    static var description: IntentDescription { "Choose the climate preset for the small widget." }
    @Parameter(title: "Climate preset", default: .winter) var favorite: WidgetFavorite
}

struct RefreshStatusWidgetIntent: AppIntent {
    static var title: LocalizedStringResource { "Refresh status" }
    static var isDiscoverable: Bool { false }
    @Parameter(title: "Car") var vehicleID: String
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
    static var title: LocalizedStringResource { "P45 widget action" }
    static var isDiscoverable: Bool { false }
    @Parameter(title: "Action") var action: WidgetAction
    @Parameter(title: "Car") var vehicleID: String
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
    static var title: LocalizedStringResource { "Unlock with P45" }
    static var openAppWhenRun: Bool { true }
    static var isDiscoverable: Bool { false }
    @Parameter(title: "Car") var vehicleID: String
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
    var errorDescription: String? { "Open P45 to continue." }
}
#endif
