import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: CarStore
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Settings", selection: $page) {
                Text("Car").tag(0)
                Text("Privacy").tag(1)
                Text("Signing").tag(2)
                Text("About").tag(3)
            }.pickerStyle(.segmented)
            if page == 0 {
                Text(store.vehicle?.name ?? "IONIQ 5").font(.title2.bold())
                Text(store.vehicle?.model ?? "").foregroundStyle(.secondary)
                if store.vehicles.count > 1 {
                    Menu("Switch car") {
                        ForEach(store.vehicles) { car in Button(car.name) { Task { await store.select(car) } } }
                    }.disabled(store.busy)
                }
                Label("Climate presets saved on this phone", systemImage: "sun.max").font(.footnote)
                Text("Edit Summer and Winter in Climate. Presets stay on this device after sign-out.").font(.footnote).foregroundStyle(.secondary)
                Label("Vehicle status widget", systemImage: "square.grid.2x2").font(.footnote)
                Text(WidgetSharing.liveStorage().available
                    ? "Add P45 from the widget gallery. Touch and hold the small widget and choose Edit Widget to select a preset."
                    : "Widget sharing unavailable. Install both targets with the same App Group.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if page == 1 {
                Label("Face ID or passcode to unlock", systemImage: "faceid")
                Text("Login tokens are stored in Keychain on this iPhone. P45 does not store passwords or use analytics.").font(.footnote).foregroundStyle(.secondary)
                Text("P45 renews your session when Hyundai allows it. You may be asked to sign in again. Network errors leave saved tokens in place.").font(.footnote).foregroundStyle(.secondary)
            } else if page == 2 {
                SigningView()
            } else {
                Text("P45").font(.system(size: 36, weight: .light))
                Text("Version 0.14.0").foregroundStyle(.secondary)
                Text("Independent European myHyundai client. Unaffiliated with Hyundai.").font(.footnote)

            }
            Spacer(minLength: 0)
            Button(store.demo ? "Exit demo" : "Sign out", role: .destructive) { Task { await store.logout(); dismiss() } }
                .disabled(store.busy)
        }.padding(24).background(Color.appBackground)
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
}
