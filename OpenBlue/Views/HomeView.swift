import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var store: CarStore
    @State private var panelDetails = false
    private var showStop: Bool { store.status.climateOn == true && store.pendingClimate != false }

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.height < 560
            let reserved: CGFloat = compact ? (showStop ? 330 : 286) : (showStop ? 392 : 344)
            VStack(spacing: compact ? 6 : 10) {
                lockRow
                CompactStatusLine(climate: true)
                VehicleOverview(panels: store.status.panels, showDetails: { panelDetails = true })
                    .frame(height: max(120, min(300, proxy.size.height - reserved)))
                BatterySummary(compact: compact)
                HStack(spacing: 12) {
                    if displayOptions.summer { quickPreset(.summer) }
                    if displayOptions.winter { quickPreset(.winter) }
                }
                if showStop {
                    Button { Task { await store.perform(.climateStop) } } label: {
                        Label(tr("Stop climate", "Stopp klima"), systemImage: "power").frame(maxWidth: .infinity).padding(.vertical, 4)
                    }.buttonStyle(.bordered).tint(.orange).disabled(store.busy)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 22).padding(.vertical, compact ? 6 : 12)
        }.background(Color.appBackground)
            .sheet(isPresented: $panelDetails) { CarPanelDetails() }
    }

    private var lockRow: some View {
        Button { Task { await store.toggleLock() } } label: {
            HStack(spacing: 12) {
                Image(systemName: store.status.locked.map { $0 ? "lock.fill" : "lock.open.fill" } ?? "questionmark.circle")
                    .font(.system(size: 19))
                    .foregroundStyle(store.status.locked == true ? Color.mint : .orange)
                Text(store.status.locked.map { $0 ? tr("Locked", "Låst") : tr("Unlocked", "Ulåst") } ?? tr("Lock unknown", "Låsestatus ukjent"))
                    .font(.system(size: 20, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                if store.demo { Text("DEMO").font(.system(size: 9, weight: .bold)).foregroundStyle(.orange) }
                Spacer(minLength: 0)
                Text(store.status.locked.map { $0 ? tr("Unlock", "Lås opp") : tr("Lock car", "Lås bilen") } ?? tr("Refresh status", "Hent status"))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(store.busy)
            .accessibilityLabel(tr("Car lock. ", "Bilens lås. ") + (store.status.locked.map { $0 ? tr("Last reported locked", "Sist rapportert låst") : tr("Last reported unlocked", "Sist rapportert ulåst") } ?? tr("Status unknown", "Status ukjent")))
            .accessibilityHint(store.status.locked.map { $0 ? tr("Unlocks after authentication", "Låser opp etter identitetskontroll") : tr("Locks the car", "Låser bilen") } ?? tr("Refreshes status only", "Henter fersk status uten å sende låsekommando"))
    }

    private func quickPreset(_ season: PresetSeason) -> some View {
        ClimateStartButton(preset: store.presets[season], season: season, favorite: season)
    }
}

struct BatterySummary: View {
    @EnvironmentObject private var store: CarStore
    var compact = false
    var body: some View {
        VStack(spacing: compact ? 8 : 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(store.status.battery.map { "\(Int($0))%" } ?? "—%")
                    .font(.system(size: compact ? 32 : 42, weight: .light)).monospacedDigit()
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    Text(displayOptions.distance(store.status.rangeKM)).font(.system(size: 20, weight: .medium))
                    Text(store.status.charging == true ? tr("Charging", "Lading") : tr("Estimated range", "Estimert rekkevidde")).font(.system(size: 10)).foregroundStyle(store.status.charging == true ? .mint : .secondary)
                }
            }
            ProgressView(value: store.status.battery ?? 0, total: 100).tint(.mint)
                .accessibilityLabel(store.status.battery == nil ? tr("Battery status unknown", "Batteristatus ukjent") : tr("Battery level", "Batterinivå"))
        }.padding(compact ? 14 : 18).background(Color.appCard, in: RoundedRectangle(cornerRadius: 22))
    }
}
