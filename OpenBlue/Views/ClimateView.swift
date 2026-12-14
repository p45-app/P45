import SwiftUI

struct ClimateView: View {
    @EnvironmentObject private var store: CarStore
    @State private var season: PresetSeason? = .winter
    @State private var draft = ClimatePreset.winter
    @State private var editing: PresetSeason?
    @State private var features = false
    @State private var departurePlan = false

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.height < 560
            VStack(spacing: compact ? 6 : 18) {
                CompactStatusLine(climate: true)
                HStack(spacing: 12) {
                    preset(.summer)
                    preset(.winter)
                }
                HStack {
                    Button { adjust(-0.5) } label: { Image(systemName: "minus.circle").font(.system(size: 32)) }.accessibilityLabel("Senk temperatur")
                    Spacer()
                    VStack(spacing: 0) {
                        Text("\(draft.temperature.formatted(.number.precision(.fractionLength(0...1))))°")
                            .font(.system(size: compact ? 56 : 82, weight: .light)).monospacedDigit()
                        Text(season.map { draft == store.presets[$0] ? "Ønsket temperatur" : "Tilpasset · ikke lagret" } ?? "Ønsket temperatur").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { adjust(0.5) } label: { Image(systemName: "plus.circle").font(.system(size: 32)) }.accessibilityLabel("Øk temperatur")
                }.padding(.horizontal, 10)
                VStack(spacing: 0) {
                    option("Avising foran", symbol: "windshield.front.and.heat.waves", value: $draft.defrost, compact: compact)
                    Divider().padding(.leading, 44)
                    option("Speil og bakrute", symbol: "windshield.rear.and.heat.waves", value: $draft.heatedRear, compact: compact)
                    Divider().padding(.leading, 44)
                    option("Rattvarme", symbol: "steeringwheel", value: $draft.heatedWheel, compact: compact)
                }.background(Color.appCard, in: RoundedRectangle(cornerRadius: 20))
                HStack {
                    Button("Om varmefunksjonene") { features = true }.font(.caption)
                    Spacer()
                    if let season {
                        Button("Rediger \(season.title.lowercased())") { editing = season }.font(.caption)
                    }
                }
                Button { departurePlan = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "calendar.badge.clock")
                        Text("Avreiseplan")
                        Spacer()
                        Text("Tid og ukedager").foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }.font(.system(size: 13)).frame(minHeight: 36)
                }.buttonStyle(.plain).disabled(store.busy)
                Spacer(minLength: 0)
                HStack(spacing: 12) {
                    if store.status.climateOn == true && store.pendingClimate != false {
                        Button { Task { await store.perform(.climateStop) } } label: {
                            Label("Stopp", systemImage: "power").frame(maxWidth: .infinity).padding(.vertical, 10)
                        }.buttonStyle(.bordered).tint(.white).disabled(store.busy)
                    }
                    ClimateStartButton(preset: draft, season: season.flatMap { draft == store.presets[$0] ? $0 : nil })
                }
            }.padding(.horizontal, 22).padding(.vertical, compact ? 8 : 14)
        }.background(Color.appBackground)
            .onAppear {
                if let run = store.climateRun, store.status.climateOn == true || store.pendingClimate == true {
                    season = run.season
                    draft = run.preset
                } else if let season { draft = store.presets[season] }
            }
            .onChange(of: store.presets) { _, _ in if let season { draft = store.presets[season] } }
            .sheet(item: $editing) { PresetEditor(season: $0) }
            .sheet(isPresented: $departurePlan) { DepartureScheduleView() }
            .sheet(isPresented: $features) {
                InformationSheet(title: "Varme og komfort", text: "En roterende vifte betyr at bilen nylig har rapportert klima på. Sommer/vinter viser favoritten du startet fra P45. Hyundai-statusen sier ikke sikkert om anlegget akkurat varmer eller kjøler. Ved eldre status stopper animasjonen.\n\nAvising, speil-/bakrutevarme og rattvarme sendes sammen med klimastart. Rattvarme må først testes på din bil. At kommandoen blir godkjent betyr ikke at alle valg nødvendigvis blir utført.\n\nSetevarme og setekjøling er ikke tilgjengelig i denne versjonen. Vi har ikke en bekreftet fjernkommando for dem på din 2021-modell.\n\nTemperaturen er ønsket innstilling, ikke en måling av kupeen. Presetene lagres bare på denne telefonen.")
            }
    }
    private func adjust(_ amount: Double) { draft.temperature = min(31.5, max(14, draft.temperature + amount)) }
    private func preset(_ value: PresetSeason) -> some View {
        Button { season = value; draft = store.presets[value] } label: {
            HStack(spacing: 10) {
                Image(systemName: value.symbol).foregroundStyle(value == .summer ? .orange : .cyan)
                Text(value.title).font(.system(size: 15, weight: .medium))
                Spacer(minLength: 0)
                Text("\(store.presets[value].temperature.formatted())°").font(.caption).foregroundStyle(.secondary)
            }.padding(16).background(Color.appCard, in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(season == value ? Color.mint : .clear, lineWidth: 1))
        }.buttonStyle(.plain)
    }
    private func option(_ title: String, symbol: String, value: Binding<Bool>, compact: Bool) -> some View {
        Toggle(isOn: value) { Label(title, systemImage: symbol).font(.system(size: 14)) }
            .tint(.orange).padding(.horizontal, 16).padding(.vertical, compact ? 4 : 9)
    }
}

struct PresetEditor: View {
    @EnvironmentObject private var store: CarStore
    @Environment(\.dismiss) private var dismiss
    let season: PresetSeason
    @State private var draft = ClimatePreset.summer
    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                Image(systemName: season.symbol).font(.largeTitle).foregroundStyle(season == .summer ? .orange : .cyan)
                Stepper("Temperatur: \(draft.temperature.formatted()) °C", value: $draft.temperature, in: 14...31.5, step: 0.5)
                Toggle("Avising foran", isOn: $draft.defrost)
                Toggle("Speil og bakrute", isOn: $draft.heatedRear)
                Toggle("Rattvarme", isOn: $draft.heatedWheel)
                Text("Lagring starter ikke klima. Favoritten kan startes fra Bil eller Klima.").font(.footnote).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("Lagre favoritt") { store.savePreset(draft, season: season); dismiss() }
                    .buttonStyle(.borderedProminent).frame(maxWidth: .infinity)
            }.padding(24).background(Color.appBackground)
                .navigationTitle("\(season.title)favoritt").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Avbryt") { dismiss() } } }
                .onAppear { draft = store.presets[season] }
        }
    }
}
