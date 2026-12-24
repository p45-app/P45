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
                    Text("Charge limits").font(.title3.weight(.medium))
                    Spacer()
                    Button { details = true } label: { Image(systemName: "info.circle") }.accessibilityLabel("About charge limits")
                }
                limit("AC · Home charging", value: $ac)
                limit("DC · Fast charging", value: $dc)
                Spacer(minLength: 0)
                Button { confirmSave = true } label: { Text("Save charge limits").frame(maxWidth: .infinity).padding(8) }
                    .buttonStyle(.borderedProminent).disabled(store.busy)
            }.padding(.horizontal, 22).padding(.vertical, compact ? 8 : 14)
        }.background(Color.appBackground)
            .onAppear { loadLimits() }
            .onChange(of: store.status.acLimit) { _, _ in if !edited { loadLimits() } }
            .onChange(of: store.status.dcLimit) { _, _ in if !edited { loadLimits() } }
            .confirmationDialog("Save AC \(Int(ac))% and DC \(Int(dc))%?", isPresented: $confirmSave, titleVisibility: .visible) {
                Button("Save") { Task { await store.perform(.chargeLimits(ac: Int(ac), dc: Int(dc))); edited = false } }
            }
            .sheet(isPresented: $details) {
                InformationSheet(title: "Charge limits", text: "AC is for home and destination charging. DC is for fast charging. The car stops charging at the selected limit. A lower daily limit can help protect the battery. Increase it before longer trips.")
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
