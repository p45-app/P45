import SwiftUI

struct ChargingView: View {
    @EnvironmentObject private var store: CarStore
    @State private var ac = 80.0
    @State private var dc = 90.0
    @State private var confirmSave = false
    @State private var details = false
    @State private var edited = false
    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.height < 560
            VStack(alignment: .leading, spacing: compact ? 10 : 20) {
                CompactStatusLine()
                BatterySummary(compact: compact)
                HStack {
                    Text(tr("Charge limits", "Ladegrenser")).font(.title3.weight(.medium))
                    Spacer()
                    Button { details = true } label: { Image(systemName: "info.circle") }.accessibilityLabel(tr("About charge limits", "Om ladegrenser"))
                }
                limit(tr("AC · Home charging", "AC · hjemmelading"), value: $ac)
                limit(tr("DC · Fast charging", "DC · hurtiglading"), value: $dc)
                Spacer(minLength: 0)
                Button { confirmSave = true } label: { Text(tr("Save charge limits", "Lagre ladegrenser")).frame(maxWidth: .infinity).padding(8) }
                    .buttonStyle(.borderedProminent).disabled(store.busy)
            }.padding(.horizontal, 22).padding(.vertical, compact ? 8 : 14)
        }.background(Color.appBackground)
            .onAppear { loadLimits() }
            .onChange(of: store.status.acLimit) { _, _ in if !edited { loadLimits() } }
            .onChange(of: store.status.dcLimit) { _, _ in if !edited { loadLimits() } }
            .confirmationDialog(tr("Save AC \(Int(ac))% and DC \(Int(dc))%?", "Lagre AC \(Int(ac)) % og DC \(Int(dc)) %?"), isPresented: $confirmSave, titleVisibility: .visible) {
                Button(tr("Save", "Lagre")) { Task { await store.perform(.chargeLimits(ac: Int(ac), dc: Int(dc))); edited = false } }
            }
            .sheet(isPresented: $details) {
                InformationSheet(title: tr("Charge limits", "Ladegrenser"), text: tr("AC is for home and destination charging. DC is for fast charging. The car stops charging at the selected limit. A lower daily limit can help protect the battery. Increase it before longer trips.", "AC er vanlig lading hjemme og på destinasjonsladere. DC er hurtiglading. Grensen bestemmer når bilen stopper ladingen.\n\nEn lavere grense til hverdags kan være skånsomt for batteriet. Øk ved behov før en langtur. Endringen sendes først når du trykker Lagre.\n\nLadeluke og fjernstyrt batteriforvarming er ikke aktivert i denne versjonen."))
            }
    }
    private func loadLimits() {
        if let value = store.status.acLimit, (50...100).contains(value) { ac = Double(value) }
        if let value = store.status.dcLimit, (50...100).contains(value) { dc = Double(value) }
    }
    private func limit(_ title: String, value: Binding<Double>) -> some View {
        VStack(spacing: 8) {
            HStack { Text(title).font(.system(size: 14)); Spacer(); Text("\(Int(value.wrappedValue)) %").monospacedDigit() }
            Slider(value: value, in: 50...100, step: 10, onEditingChanged: { if $0 { edited = true } }).tint(.mint).disabled(store.busy)
        }.padding(16).background(Color.appCard, in: RoundedRectangle(cornerRadius: 20))
    }
}
