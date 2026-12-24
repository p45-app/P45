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
                    Button { adjust(-0.5) } label: { Image(systemName: "minus.circle").font(.system(size: 32)) }.accessibilityLabel("Lower temperature")
                    Spacer()
                    VStack(spacing: 0) {
                        Text("\(draft.temperature.formatted(.number.precision(.fractionLength(0...1))))°")
                            .font(.system(size: compact ? 56 : 82, weight: .light)).monospacedDigit()
                        Text(season.map { draft == store.presets[$0] ? "Target temperature" : "Custom · unsaved" } ?? "Target temperature").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { adjust(0.5) } label: { Image(systemName: "plus.circle").font(.system(size: 32)) }.accessibilityLabel("Raise temperature")
                }.padding(.horizontal, 10)
                VStack(spacing: 0) {
                    option("Front defrost", symbol: "windshield.front.and.heat.waves", value: $draft.defrost, compact: compact)
                    Divider().padding(.leading, 44)
                    option("Mirrors and rear window", symbol: "windshield.rear.and.heat.waves", value: $draft.heatedRear, compact: compact)
                    Divider().padding(.leading, 44)
                    option("Heated steering wheel", symbol: "steeringwheel", value: $draft.heatedWheel, compact: compact)
                }.background(Color.appCard, in: RoundedRectangle(cornerRadius: 20))
                HStack {
                    Button("About heating") { features = true }.font(.caption)
                    Spacer()
                    if let season {
                        Button("Edit \(season.title.lowercased())") { editing = season }.font(.caption)
                    }
                }
                Button { departurePlan = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "calendar.badge.clock")
                        Text("Departure schedule")
                        Spacer()
                        Text("Time and weekdays").foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }.font(.system(size: 13)).frame(minHeight: 36)
                }.buttonStyle(.plain).disabled(store.busy)
                Spacer(minLength: 0)
                HStack(spacing: 12) {
                    if store.status.climateOn == true && store.pendingClimate != false {
                        Button { Task { await store.perform(.climateStop) } } label: {
                            Label("Stop", systemImage: "power").frame(maxWidth: .infinity).padding(.vertical, 10)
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
                InformationSheet(title: "Heating and comfort", text: "A spinning fan means the car recently reported climate on. Summer and Winter show the preset started in P45. Hyundai does not reliably report whether the car is heating or cooling. Refresh to check an older reading.")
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
                Stepper("Temperature: \(draft.temperature.formatted()) °C", value: $draft.temperature, in: 14...31.5, step: 0.5)
                Toggle("Front defrost", isOn: $draft.defrost)
                Toggle("Mirrors and rear window", isOn: $draft.heatedRear)
                Toggle("Heated steering wheel", isOn: $draft.heatedWheel)
                Text("Save this preset to use later from Car or Climate.").font(.footnote).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("Save preset") { store.savePreset(draft, season: season); dismiss() }
                    .buttonStyle(.borderedProminent).frame(maxWidth: .infinity)
            }.padding(24).background(Color.appBackground)
                .navigationTitle("\(season.title)favoritt").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
                .onAppear { draft = store.presets[season] }
        }
    }
}
