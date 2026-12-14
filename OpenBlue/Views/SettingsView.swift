import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: CarStore
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Innstillinger", selection: $page) {
                Text("Bil").tag(0)
                Text("Personvern").tag(1)
                Text("Om").tag(2)
            }.pickerStyle(.segmented)
            if page == 0 {
                Text(store.vehicle?.name ?? "IONIQ 5").font(.title2.bold())
                Text(store.vehicle?.model ?? "").foregroundStyle(.secondary)
                if store.vehicles.count > 1 {
                    Menu("Bytt bil") {
                        ForEach(store.vehicles) { car in Button(car.name) { Task { await store.select(car) } } }
                    }.disabled(store.busy)
                }
                Label("Klimafavoritter lagres på denne telefonen", systemImage: "sun.max").font(.footnote)
                Text("Rediger sommer og vinter fra Klimafanen. Valgene blir liggende når du logger ut.").font(.footnote).foregroundStyle(.secondary)
                Label("Widget med siste bilstatus", systemImage: "square.grid.2x2").font(.footnote)
                Text(WidgetSharing.liveStorage().available
                    ? "Legg til P45 fra widgetlisten. Hold inne den lille widgeten og velg Rediger widget for å velge sommer eller vinter som favoritt."
                    : "Widgetens datadeling er ikke tilgjengelig i denne installasjonen. Installer med widgeten og felles App Group inkludert.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if page == 1 {
                Label("Face ID eller skjermkode før opplåsing", systemImage: "faceid")
                Text("Passordet lagres ikke. Innloggings- og fornyelsesnøkler lagres i Nøkkelring på denne iPhonen. Ingen egen server eller analyseverktøy.").font(.footnote).foregroundStyle(.secondary)
                Text("Innloggingen fornyes automatisk når Hyundai tillater det. Hvis Hyundai krever ny innlogging, vises innloggingsskjermen. Ved nettverksfeil beholdes nøklene.").font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("P45").font(.system(size: 36, weight: .light))
                Text("Versjon 0.13.1").foregroundStyle(.secondary)
                Text("Uoffisiell klient for myHyundai i Europa. Ikke tilknyttet Hyundai.").font(.footnote)

            }
            Spacer(minLength: 0)
            Button(store.demo ? "Avslutt demo" : "Logg ut", role: .destructive) { Task { await store.logout(); dismiss() } }
                .disabled(store.busy)
        }.padding(24).background(Color.appBackground)
            .navigationTitle("Innstillinger").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Ferdig") { dismiss() } } }
    }
}
