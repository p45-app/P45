import SwiftUI
import WidgetKit
import AppIntents

private struct StatusEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    let favorite: WidgetFavorite
}

private struct StatusProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> StatusEntry {
        StatusEntry(date: Date(), snapshot: WidgetSnapshot(availability: .ready, vehicleName: "IONIQ 5",
            battery: 62, rangeKM: 309, charging: true, reportedAt: Date(), readFailed: false, demo: true,
            vehicleID: "demo", locked: true, climateOn: false, summerTemperature: 20, winterTemperature: 23), favorite: .winter)
    }

    func snapshot(for configuration: P45WidgetConfiguration, in context: Context) async -> StatusEntry {
        StatusEntry(date: Date(), snapshot: context.isPreview ? placeholder(in: context).snapshot : WidgetSharing.liveStorage().load(), favorite: configuration.favorite)
    }

    func timeline(for configuration: P45WidgetConfiguration, in context: Context) async -> Timeline<StatusEntry> {
        let now = Date()
        let snapshot = WidgetSharing.liveStorage().load()
        let dates = [now] + (snapshot?.transitionDates(after: now) ?? [])
        let entries = dates.map { StatusEntry(date: $0, snapshot: snapshot, favorite: configuration.favorite) }
        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(900)))
    }
}

@main
struct P45Widgets: Widget {
    let kind = WidgetSharing.kind

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: P45WidgetConfiguration.self, provider: StatusProvider()) { entry in
            StatusWidgetView(entry: entry)
                .containerBackground(Color(red: 11 / 255.0, green: 16 / 255.0, blue: 23 / 255.0), for: .widget)
                .widgetURL(URL(string: "p45://car"))
        }
        .configurationDisplayName(Text(tr("P45 – Vehicle status", "P45 – bilstatus")))
        .description(Text(tr("Vehicle status, locking and climate presets.", "Bilstatus, låsing og klimafavoritter fra P45.")))
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

private struct StatusWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: StatusEntry
    private let turquoise = Color(red: 18 / 255.0, green: 217 / 255.0, blue: 199 / 255.0)

    var body: some View {
        Group {
            if let snapshot = entry.snapshot, snapshot.availability == .ready {
                switch family {
                case .accessoryCircular: circular(snapshot)
                case .accessoryRectangular: rectangular(snapshot)
                default: home(snapshot)
                }
            } else { unavailable }
        }.privacySensitive()
    }

    private func home(_ snapshot: WidgetSnapshot) -> some View {
        let small = family == .systemSmall
        let controls = WidgetControl.resolve(snapshot, small: small, favorite: displayOptions.widgetPreset ?? entry.favorite, now: entry.date)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text("P45").font(.system(size: 11, weight: .semibold)).foregroundStyle(turquoise)
                Spacer(minLength: 2)
                Text(snapshot.lockStatusText(at: entry.date))
                    .font(.system(size: 10)).lineLimit(1).minimumScaleFactor(0.7)
                if snapshot.demo { Text("DEMO").font(.system(size: 8)).foregroundStyle(.orange) }
                if let vehicleID = snapshot.vehicleID {
                    Button(intent: RefreshStatusWidgetIntent(vehicleID: vehicleID, demo: snapshot.demo)) {
                        Image(systemName: "arrow.clockwise").frame(width: 32, height: 24)
                    }.buttonStyle(.plain).accessibilityLabel(tr("Refresh status", "Hent status"))
                }
            }
            HStack(alignment: .firstTextBaseline) {
                Text(snapshot.batteryText).font(.system(size: small ? 28 : 30, weight: .light)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                Spacer(minLength: 3)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(snapshot.rangeText).font(.system(size: small ? 11 : 21, weight: .medium)).monospacedDigit()
                    if small && snapshot.charging == true { Label(tr("Charging", "Lading"), systemImage: "bolt.fill").font(.system(size: 8)) }
                    if !small { Text(displayOptions.showMileage ? tr("Odometer", "Kilometerstand") : tr("Estimated range", "Estimert rekkevidde")).font(.system(size: 9)).foregroundStyle(.white.opacity(0.6)) }
                }
            }.invalidatableContent(true)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.12))
                    if let battery = snapshot.battery {
                        Capsule().fill(turquoise).frame(width: geometry.size.width * CGFloat(battery / 100))
                    }
                }
            }.frame(height: 3).accessibilityHidden(true)
            HStack(spacing: 5) {
                ForEach(controls, id: \.action) { control in
                    controlView(control, snapshot: snapshot, small: small)
                }
            }.invalidatableContent(true)
            if let activity = snapshot.activity, activity.pending || activity.phase == .unverified || entry.date.timeIntervalSince(activity.startedAt) < 120 {
                Text(activity.title(at: entry.date)).font(.system(size: 9)).foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1).minimumScaleFactor(0.7)
            } else {
                HStack(spacing: 4) {
                    if !small { Text(snapshot.chargingText).font(.system(size: 9)).foregroundStyle(.white.opacity(0.6)); Spacer(minLength: 2) }
                    timestamp(snapshot)
                }
            }
        }.foregroundStyle(.white)
    }

    @ViewBuilder
    private func controlView(_ control: WidgetControl, snapshot: WidgetSnapshot, small: Bool) -> some View {
        Group {
            switch control.action {
            case .openApp, .openClimate:
                Link(destination: URL(string: control.action == .openClimate ? "p45://climate" : "p45://car")!) {
                    controlLabel(control, small: small)
                }
            case .lock, .unlock, .refreshStatus:
                EmptyView()
            case .summer, .winter, .stopClimate:
                Button(intent: VehicleWidgetIntent(action: control.action, vehicleID: snapshot.vehicleID ?? "", demo: snapshot.demo)) {
                    controlLabel(control, small: small)
                }
            }
        }.buttonStyle(.plain).disabled(control.disabled)
            .accessibilityLabel(control.title)
    }

    private func controlLabel(_ control: WidgetControl, small: Bool) -> some View {
        let color: Color = control.action == .summer ? .cyan : (control.action == .winter || control.action == .stopClimate ? .orange : turquoise)
        return VStack(spacing: 1) {
            Image(systemName: control.symbol).font(.system(size: 15)).foregroundStyle(color)
            Text(control.title).font(.system(size: small ? 9 : 10, weight: .medium))
                .lineLimit(1).minimumScaleFactor(0.65)
        }.padding(.horizontal, 2).frame(maxWidth: .infinity, minHeight: 44)
            .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 11))
    }

    private func timestamp(_ snapshot: WidgetSnapshot) -> some View {
        HStack(spacing: 4) {
            Circle().fill(tone(snapshot)).frame(width: 5, height: 5)
            if let date = snapshot.reportedAt {
                Text(tr("Last status ", "Siste status ") + displayOptions.timestamp(date))
            } else { Text(tr("Time unknown", "Tidspunkt ukjent")) }
        }.font(.system(size: 9)).foregroundStyle(.white.opacity(0.6)).lineLimit(1).minimumScaleFactor(0.7)
    }

    private func circular(_ snapshot: WidgetSnapshot) -> some View {
        Gauge(value: snapshot.battery ?? 0, in: 0...100) {
            Text(snapshot.demo ? "DEMO" : "P45")
        } currentValueLabel: {
            Text(snapshot.battery.map { "\(Int($0.rounded()))" } ?? "—").monospacedDigit()
        }.gaugeStyle(.accessoryCircularCapacity)
            .accessibilityLabel("P45, " + snapshot.batteryText + tr(", last reported battery level", ", siste rapporterte batterinivå"))
    }

    private func rectangular(_ snapshot: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(snapshot.demo ? "DEMO" : "P45") · \(snapshot.batteryText) · \(snapshot.rangeText)").font(.headline)
            Text(snapshot.chargingText).font(.caption)
            if let date = snapshot.reportedAt { Text(displayOptions.time(date)).font(.caption2) }
        }
    }

    private var unavailable: some View {
        Group {
            if family == .accessoryCircular {
                VStack(spacing: 2) {
                    Text("P45").font(.caption2)
                    Image(systemName: "questionmark").font(.headline)
                }.accessibilityLabel(tr("Open P45 for status", "Åpne P45 for bilstatus"))
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    Text("P45").font(.headline)
                    Text(entry.snapshot?.availability == .loginRequired ? tr("Sign in to P45", "Logg inn i P45") : tr("Open P45 for status", "Åpne P45 for bilstatus"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func tone(_ snapshot: WidgetSnapshot) -> Color {
        switch snapshot.freshness(at: entry.date) {
        case .fresh: return .green
        case .aging: return .orange
        case .old: return .red
        case .unknown: return .gray
        }
    }
}
