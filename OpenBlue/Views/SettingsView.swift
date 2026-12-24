import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: CarStore
    @Environment(\.dismiss) private var dismiss
    @Bindable private var preferences = DisplayPreferences.shared
    @AppStorage("p45.lockApp") private var lockApp = false
    @AppStorage("p45.hidePreview") private var hidePreview = true

    var body: some View {
        VStack(spacing: 0) {
            section(tr("General", "Generelt"), "slider.horizontal.3") { general }
            section(tr("Car", "Bil"), "car") { car }
            section(tr("Widget", "Widget"), "square.grid.2x2") { widget }
            section(tr("Signing", "Signering"), "checkmark.seal") { SigningView() }
            section(tr("Security & privacy", "Sikkerhet og personvern"), "lock.shield") { privacy }
            section(tr("About", "Om"), "info.circle") {
                Text("P45 0.15.0").font(.title.bold())
                Text(tr("Independent European myHyundai client. Unaffiliated with Hyundai.", "Uavhengig app for myHyundai i Europa. Ikke tilknyttet Hyundai."))
            }
            Spacer(minLength: 8)
            Button(store.demo ? tr("Exit demo", "Avslutt demo") : tr("Sign out", "Logg ut"), role: .destructive) {
                Task { await store.logout(); dismiss() }
            }.disabled(store.busy)
        }
        .padding(22).background(Color.appBackground.ignoresSafeArea())
        .navigationTitle(tr("Settings", "Innstillinger")).navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("Done", "Ferdig")) { dismiss() } } }
    }

    @ViewBuilder private func section<Content: View>(_ title: String, _ symbol: String, @ViewBuilder content: @escaping () -> Content) -> some View {
        NavigationLink {
            VStack(alignment: .leading, spacing: 20) {
                content()
                Spacer(minLength: 0)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
                .background(Color.appBackground.ignoresSafeArea()).navigationTitle(title)
        } label: {
            HStack {
                Image(systemName: symbol).frame(width: 28).foregroundStyle(.mint)
                Text(title)
                Spacer()
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
            }.frame(minHeight: 48).contentShape(Rectangle())
        }.buttonStyle(.plain)
        Divider()
    }

    private var general: some View {
        VStack(spacing: 16) {
            LabeledContent(tr("Language", "Språk")) {
                LanguagePicker()
            }
            LabeledContent(tr("Time format", "Klokkeformat")) {
                Picker("Time", selection: $preferences.options.clock) {
                    Text("System").tag(DisplayOptions.Clock.system)
                    Text("24 h").tag(DisplayOptions.Clock.twentyFour)
                    Text("12 h").tag(DisplayOptions.Clock.twelve)
                }.labelsHidden()
            }
            LabeledContent(tr("Temperature", "Temperatur")) {
                Picker("Temperature", selection: $preferences.options.fahrenheit) {
                    Text("°C").tag(false)
                    Text("°F").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 135)
            }
            LabeledContent(tr("Distance", "Avstand")) {
                Picker("Distance", selection: $preferences.options.miles) {
                    Text("km").tag(false)
                    Text("mi").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 135)
            }
            LabeledContent(tr("Appearance", "Utseende")) {
                Picker("Appearance", selection: $preferences.options.theme) {
                    Text("System").tag(DisplayOptions.Theme.system)
                    Text(tr("Dark", "Mørk")).tag(DisplayOptions.Theme.dark)
                    Text(tr("Light", "Lys")).tag(DisplayOptions.Theme.light)
                }.labelsHidden()
            }
            Toggle(tr("Tab haptics", "Vibrasjon ved fanebytte"), isOn: $preferences.options.haptics)
        }
    }

    @ViewBuilder private var car: some View {
        if let vehicle = store.vehicle {
            VehicleNameEditor(vehicle: vehicle).id(vehicle.id)
        }
        if store.vehicles.count > 1 {
            Menu(tr("Select default car", "Velg standardbil")) {
                ForEach(store.vehicles) { car in
                    Button(car.name) { Task { await store.select(car) } }
                }
            }.disabled(store.busy)
        }
        LabeledContent(tr("Refresh while open", "Oppdater mens åpen")) {
            Picker("Refresh", selection: $preferences.options.refreshSeconds) {
                Text(tr("Off", "Av")).tag(0)
                Text("45 s").tag(45)
                Text("2 min").tag(120)
                Text("5 min").tag(300)
            }.labelsHidden()
        }
        Text(tr("Home screen presets", "Favoritter på bilsiden")).font(.headline)
        Toggle(tr("Summer", "Sommer"), isOn: $preferences.options.summer)
        Toggle(tr("Winter", "Vinter"), isOn: $preferences.options.winter)
        Text(tr("Edit presets in Climate. They stay on this phone after sign-out.", "Rediger favoritter under Klima. De blir på telefonen ved utlogging.")).font(.footnote).foregroundStyle(.secondary)
    }

    @ViewBuilder private var widget: some View {
        Text(tr("Distance shown", "Vis avstand")).font(.headline)
        Picker("Distance", selection: $preferences.options.showMileage) {
            Text(tr("Range", "Rekkevidde")).tag(false)
            Text(tr("Odometer", "Kilometerstand")).tag(true)
        }.pickerStyle(.segmented)
        Text(tr("Small widget preset", "Favoritt i liten widget")).font(.headline)
        Picker("Preset", selection: $preferences.options.widgetPreset) {
            Text(tr("Per widget", "Per widget")).tag(nil as WidgetFavorite?)
            Text(tr("Summer", "Sommer")).tag(Optional(WidgetFavorite.summer))
            Text(tr("Winter", "Vinter")).tag(Optional(WidgetFavorite.winter))
        }.pickerStyle(.segmented)
        Text(WidgetSharing.liveStorage().available
             ? tr("Choose Per widget to keep the preset selected on each Home Screen widget.", "Velg Per widget for å bruke favoritten du har valgt på hver widget.")
             : tr("Enable the shared App Group for both targets in Xcode.", "Aktiver felles App Group for begge mål i Xcode."))
            .font(.footnote).foregroundStyle(.secondary)
    }

    @ViewBuilder private var privacy: some View {
        Toggle(tr("Authenticate on open", "Bekreft identitet ved åpning"), isOn: $lockApp)
        Toggle(tr("Hide app preview", "Skjul i appveksleren"), isOn: $hidePreview)
        Label(tr("Unlocking always requires Face ID or passcode.", "Opplåsing krever alltid Face ID eller kode."), systemImage: "faceid")
        Text(tr("Tokens are stored in Keychain. P45 never saves your password. Widgets may show status on your Home Screen.", "Nøkler lagres i Nøkkelring. P45 lagrer aldri passordet. Widgeter kan vise status på hjemskjermen.")).font(.footnote).foregroundStyle(.secondary)
    }
}

struct LanguagePicker: View {
    @Bindable private var preferences = DisplayPreferences.shared
    var body: some View {
        Picker(tr("Language", "Språk"), selection: $preferences.options.language) {
            Text("System").tag(DisplayOptions.Language.system)
            Text("English").tag(DisplayOptions.Language.english)
            Text("Norsk").tag(DisplayOptions.Language.norwegian)
        }.labelsHidden()
    }
}

private struct VehicleNameEditor: View {
    let vehicle: Vehicle
    @AppStorage private var nickname: String
    init(vehicle: Vehicle) {
        self.vehicle = vehicle
        _nickname = AppStorage(wrappedValue: "", "p45.name." + vehicle.id)
    }
    var body: some View {
        TextField(vehicle.name, text: $nickname).textFieldStyle(.roundedBorder)
            .accessibilityLabel(tr("Car name", "Bilnavn"))
            .onChange(of: nickname) { _, name in nickname = String(name.prefix(30)) }
        Text(vehicle.model).font(.footnote).foregroundStyle(.secondary)
    }
}
