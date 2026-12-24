import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

extension CarStore {
    var widgetSnapshot: WidgetSnapshot {
        guard connected else { return .signedOut }
        guard !requiresLogin else {
            var snapshot = WidgetSnapshot.signedOut
            snapshot.availability = .loginRequired
            return snapshot
        }
        return WidgetSnapshot(availability: .ready, vehicleName: vehicle?.displayName ?? "IONIQ 5",
            battery: status.battery, rangeKM: status.rangeKM, charging: status.charging,
            reportedAt: status.reportedAt, readFailed: statusReadFailed, demo: demo,
            vehicleID: vehicle?.id, locked: status.locked, climateOn: status.climateOn,
            summerTemperature: presets.summer.temperature, winterTemperature: presets.winter.temperature,
            activity: widgetActivity, cabinTarget: status.cabinTarget, odometerKM: status.odometerKM).sanitized()
    }
}

@MainActor
enum WidgetStatusPublisher {
    private static var previous: WidgetSnapshot?

    static func publish(_ snapshot: WidgetSnapshot) {
        var snapshot = snapshot
        let storage = WidgetSharing.liveStorage()
        guard storage.available else { return }
        let receipts = WidgetActionReceiptStorage(directory: storage.directory)
        if snapshot.availability == .ready, var receipt = receipts.load(), receipt.vehicleID == snapshot.vehicleID,
           snapshot.activity.map({ $0.startedAt <= receipt.startedAt }) ?? true {
            if (receipt.phase == .waiting || receipt.phase == .unverified),
               snapshot.freshForControls(at: Date()), receipt.matches(locked: snapshot.locked,
                climateOn: snapshot.climateOn, temperature: snapshot.cabinTarget, reportedAt: snapshot.reportedAt) {
                receipt.phase = .confirmed
                try? receipts.save(receipt)
            }
            if snapshot.activity?.phase == .confirmed { receipt.phase = .confirmed; try? receipts.save(receipt) }
            snapshot.activity = receipt
        }
        guard snapshot != previous else { return }
        do {
            try storage.save(snapshot)
            previous = snapshot
            #if canImport(WidgetKit)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetSharing.kind)
            #endif
        } catch {
            // Widget storage must never interrupt a vehicle command or sign-in.
        }
    }

    static func clearAction() {
        try? WidgetActionReceiptStorage(directory: WidgetSharing.liveStorage().directory).clear()
    }
}
