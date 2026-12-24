import Foundation

/// App-process execution only. The widget extension never receives credentials.
@MainActor
final class WidgetActionCoordinator {
    enum Outcome: Equatable { case finished, foregroundRequired, reviewRequired }
    static let shared = WidgetActionCoordinator(store: CarStore.shared)
    private let store: CarStore
    private let storage: () -> WidgetSnapshotStorage
    private let publish: (WidgetSnapshot) -> Void
    private(set) var running = false

    init(store: CarStore, storage: @escaping () -> WidgetSnapshotStorage = { WidgetSharing.liveStorage() },
         publish: ((WidgetSnapshot) -> Void)? = nil) {
        self.store = store; self.storage = storage
        self.publish = publish ?? WidgetStatusPublisher.publish
    }

    func run(_ action: WidgetAction, vehicleID: String, demo: Bool, foreground: Bool) async -> Outcome {
        // Old WidgetKit timelines can still deliver these actions after an update.
        if action == .lock || action == .unlock {
            store.selectedTab = .car
            return .foregroundRequired
        }
        guard !running else { return .finished }
        guard !vehicleID.isEmpty, storage().available else { return .foregroundRequired }
        let receipts = WidgetActionReceiptStorage(directory: storage().directory)
        if action != .refreshStatus, let receipt = receipts.load(), receipt.vehicleID == vehicleID,
           receipt.pending || receipt.phase == .unverified { return .reviewRequired }
        running = true
        defer { running = false; publish(store.widgetSnapshot) }
        if store.busy && !foreground { return .foregroundRequired }
        let deadline = Date().addingTimeInterval(60)
        while store.busy {
            guard Date() < deadline, !Task.isCancelled else { return .finished }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return .finished }
        }
        if demo {
            guard !store.connected || store.demo else { return contextFailure() }
            if !store.connected { store.enterDemo() }
        } else {
            guard !store.demo else { return contextFailure() }
            if !store.connected { await store.restore() }
        }
        guard store.connected, !store.requiresLogin else { return .foregroundRequired }
        // A stale widget must never switch the selected car and then control it.
        guard store.vehicle?.id == vehicleID, store.demo == demo else { return contextFailure() }
        if foreground {
            store.selectedTab = [.summer, .winter, .stopClimate, .openClimate].contains(action) ? .climate : .car
        }
        if action == .openClimate { store.selectedTab = .climate; return .finished }
        if action == .openApp { store.selectedTab = .car; return .finished }

        var activity = WidgetActivity(action: action, vehicleID: vehicleID, phase: .checking,
            startedAt: Date(), previousReport: store.status.reportedAt)
        store.setWidgetActivity(activity)
        if action == .refreshStatus || !store.widgetSnapshot.freshForControls(at: Date()) {
            await store.refreshFromUser()
        }
        guard !store.requiresLogin else { store.setWidgetActivity(nil); return .foregroundRequired }
        guard !store.statusReadFailed, store.widgetSnapshot.freshForControls(at: Date()) else {
            activity.phase = .failed; store.setWidgetActivity(activity); return .finished
        }
        guard store.vehicle?.id == vehicleID, store.demo == demo else { return contextFailure() }
        if action == .refreshStatus {
            if let receipt = receipts.load(), receipt.matches(locked: store.status.locked, climateOn: store.status.climateOn,
                temperature: store.status.cabinTarget, reportedAt: store.status.reportedAt) { try? receipts.clear() }
            store.setWidgetActivity(nil)
            return .finished
        }
        let command: CarCommand
        var season: PresetSeason?
        switch action {
        case .stopClimate:
            guard let on = store.status.climateOn else { activity.phase = .failed; store.setWidgetActivity(activity); return .finished }
            if !on { store.setWidgetActivity(nil); return .finished }
            command = .climateStop
        case .summer, .winter:
            guard store.status.climateOn != nil else { activity.phase = .failed; store.setWidgetActivity(activity); return .finished }
            let chosen: PresetSeason = action == .summer ? .summer : .winter
            let preset = store.presets[chosen]
            guard preset.isValid else { activity.phase = .failed; store.setWidgetActivity(activity); return .finished }
            season = chosen
            command = preset.command
            activity.targetTemperature = preset.temperature
        default: store.setWidgetActivity(nil); return .finished
        }
        activity.startedAt = Date()
        activity.previousReport = store.status.reportedAt
        // A durable marker precedes every possible POST. Process death/timeout
        // cannot make an old widget interaction silently replay the command.
        activity.phase = .sending
        do { try receipts.save(activity) }
        catch { activity.phase = .failed; store.setWidgetActivity(activity); return .finished }
        store.setWidgetActivity(activity)
        let outcome = await store.perform(command, presetSeason: season, confirmationAttempts: foreground ? 24 : 2) { stage in
            activity.phase = stage == .sending ? .sending : .waiting
            try? receipts.save(activity)
            self.store.setWidgetActivity(activity)
        }
        if (outcome == .confirmed || outcome == .unconfirmed) && ((demo && outcome == .confirmed) || activity.matches(locked: store.status.locked, climateOn: store.status.climateOn,
            temperature: store.status.cabinTarget, reportedAt: store.status.reportedAt)) {
            activity.phase = .confirmed
        } else if outcome == .confirmed || outcome == .unconfirmed {
            activity.phase = .unverified
        } else { activity.phase = .failed }
        try? receipts.save(activity)
        store.setWidgetActivity(activity)
        return .finished
    }

    /// Opening the app and obtaining a newer report permits another explicit tap.
    /// This never sends or replays a command itself.
    func reviewWhenOpened() {
        guard !running, store.widgetSnapshot.freshForControls(at: Date()) else { return }
        let receipts = WidgetActionReceiptStorage(directory: storage().directory)
        guard let receipt = receipts.load(), receipt.vehicleID == store.vehicle?.id,
              receipt.needsReview(at: Date()), let reported = store.status.reportedAt,
              reported >= receipt.startedAt.addingTimeInterval(-5),
              receipt.previousReport.map({ reported > $0 }) ?? true else { return }
        try? receipts.clear()
        store.setWidgetActivity(nil)
    }

    private func contextFailure() -> Outcome {
        store.error = tr("The widget belongs to another car or demo session. Open P45 and refresh the status.", "Widgeten tilhører en annen bil eller demomodus. Åpne P45 og hent status før du prøver igjen.")
        return .finished
    }
}
