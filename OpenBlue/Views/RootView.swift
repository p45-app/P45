import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: CarStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var settings = false
    @State private var starting = true
    @StateObject private var signing = SigningMonitor()

    var body: some View {
        Group {
            if starting && !store.connected && !store.requiresLogin {
                VStack(spacing: 20) {
                    BlendedCarArtwork(asset: "P45Brand", horizontalFade: 0.14, verticalFade: 0.20)
                        .frame(height: 132).accessibilityHidden(true)
                    ProgressView().tint(.mint).accessibilityLabel(tr("Restoring session", "Gjenoppretter innlogging"))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.appBackground.ignoresSafeArea())
            } else if store.connected && !store.requiresLogin {
                TabView(selection: $store.selectedTab) {
                    screen(HomeView(), title: store.vehicle?.displayName ?? "P45").tabItem { Label(tr("Car", "Bil"), systemImage: "car.fill") }.tag(AppTab.car)
                    screen(ClimateView(), title: tr("Climate", "Klima")).tabItem { Label(tr("Climate", "Klima"), systemImage: "wind") }.tag(AppTab.climate)
                    screen(ChargingView(), title: tr("Charging", "Lading")).tabItem { Label(tr("Charging", "Lading"), systemImage: "bolt.fill") }.tag(AppTab.charging)
                    screen(LocationView(), title: tr("Map", "Kart"), pullToRefresh: false).tabItem { Label(tr("Map", "Kart"), systemImage: "map") }.tag(AppTab.map)
                }
            } else { NavigationStack { LoginView() } }
        }
        .onChange(of: store.connected) { _, connected in
            if connected { starting = false }
        }
        .onChange(of: settings) { _, presented in
            if !presented { WidgetStatusPublisher.publish(store.widgetSnapshot) }
        }
        .sheet(isPresented: $settings) { NavigationStack { SettingsView() }.environmentObject(signing) }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { signing.check() }
            if phase == .background { store.enteredBackground() }
        }
        .task(id: "\(scenePhase)-\(displayOptions.language)-\(displayOptions.clock)") {
            if scenePhase == .active { await signing.scheduleReminder() }
        }
        .task(id: "\(scenePhase)-\(store.connected)-\(store.requiresLogin)-\(displayOptions.refreshSeconds)") {
            guard scenePhase == .active, !store.requiresLogin else { return }
            await store.becameActive()
            guard !Task.isCancelled else { return }
            starting = false
            WidgetActionCoordinator.shared.reviewWhenOpened()
            guard store.connected, !store.requiresLogin else { return }
            while !Task.isCancelled && displayOptions.refreshSeconds > 0 {
                do { try await Task.sleep(for: .seconds(displayOptions.refreshSeconds)) } catch { return }
                guard !Task.isCancelled, !store.requiresLogin else { return }
                await store.refresh(silent: true)
            }
        }
        .alert("P45", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK", role: .cancel) { store.error = nil }
        } message: { Text(store.error ?? "") }
    }

    private func screen<Content: View>(_ content: Content, title: String, pullToRefresh: Bool = true) -> some View {
        NavigationStack {
            refreshableContent(content, enabled: pullToRefresh)
                .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar(.hidden, for: .navigationBar)
                .safeAreaInset(edge: .top, spacing: 0) {
                    ZStack {
                        Text(title).font(.system(size: 18, weight: .semibold))
                            .lineLimit(1).minimumScaleFactor(0.75).padding(.horizontal, 74)
                            .accessibilityAddTraits(.isHeader)
                        HStack {
                            Text("P45").font(.system(size: 18, weight: .semibold))
                            Spacer()
                            Button { settings = true } label: {
                                Image(systemName: "slider.horizontal.3").font(.system(size: 18))
                                    .frame(width: 44, height: 44)
                            }.buttonStyle(.plain).accessibilityLabel(tr("Settings", "Innstillinger"))
                        }
                    }.padding(.horizontal, 22).frame(height: 50).background(Color.appBackground)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { StatusBanner() }
        }
    }

    @ViewBuilder
    private func refreshableContent<Content: View>(_ content: Content, enabled: Bool) -> some View {
        if enabled {
            PullToRefreshView(content: content)
                .accessibilityAction(named: Text(tr("Refresh from car", "Oppdater fra bilen"))) {
                    Task { await store.refreshFromUser() }
                }
                .background(Color.appBackground)
        } else {
            content
        }
    }
}

struct LoginView: View {
    @EnvironmentObject private var store: CarStore
    @State private var email = ""
    @State private var password = ""
    @State private var details = false
    private enum Field: Hashable { case email, password }
    @FocusState private var focusedField: Field?
    var body: some View {
        VStack(spacing: 18) {
            if focusedField == nil {
                Spacer(minLength: 0)
                BlendedCarArtwork(asset: "P45Brand", horizontalFade: 0.14, verticalFade: 0.20)
                    .frame(maxWidth: .infinity).frame(height: 132)
                    .accessibilityHidden(true)
                Text("P45").font(.system(size: 40, weight: .light))
                LanguagePicker()
            }
            VStack(spacing: 0) {
                TextField(tr("Email", "E-post"), text: $email).textContentType(.username).keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().padding(16)
                    .focused($focusedField, equals: .email).submitLabel(.next)
                    .onSubmit { focusedField = .password }
                Divider().padding(.horizontal, 16)
                SecureField(tr("Password", "Passord"), text: $password).textContentType(.password).padding(16)
                    .focused($focusedField, equals: .password).submitLabel(.done)
                    .onSubmit { focusedField = nil }
            }.background(Color.appCard, in: RoundedRectangle(cornerRadius: 20))
            Button {
                focusedField = nil
                Task { await store.login(email: email, password: password); password = "" }
            } label: {
                HStack { Spacer(); if store.busy { ProgressView() } else { Text(tr("Sign in with myHyundai", "Logg inn med myHyundai")).bold() }; Spacer() }.padding(10)
            }.buttonStyle(.borderedProminent)
                .disabled(store.busy || email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
            Button(tr("Explore demo car", "Utforsk med demobil"), action: exploreDemo)
                .frame(minHeight: 44).disabled(store.busy)
            if store.canRetryStoredLogin {
                Button(tr("Retry saved sign-in", "Prøv lagret innlogging igjen")) { Task { await store.restore() } }
                    .font(.footnote).frame(minHeight: 44).disabled(store.busy)
            }
            if focusedField == nil {
                Spacer(minLength: 0)
                Button(tr("About P45 and privacy", "Om P45 og personvern")) { details = true }.font(.footnote)
            }
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                Color.appBackground.ignoresSafeArea()
                    .onTapGesture { focusedField = nil }
            }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Button(tr("Demo car", "Demobil"), action: exploreDemo).disabled(store.busy)
                        .accessibilityLabel(tr("Explore demo car", "Utforsk med demobil"))
                    Spacer()
                    Button(tr("Done", "Ferdig")) { focusedField = nil }
                }
            }
            .sheet(isPresented: $details) { InformationSheet(title: tr("About P45", "Om P45"), text: tr("Independent iPhone app for European myHyundai accounts. Login tokens are stored in Keychain on this iPhone. P45 does not store passwords or use analytics. Unaffiliated with Hyundai.", "Uoffisiell iPhone-app for europeisk myHyundai. Passordet lagres ikke. Innloggings- og fornyelsesnøkler lagres i Nøkkelring på denne iPhonen. Ingen egen server eller analyseverktøy. Appen er ikke tilknyttet Hyundai.")) }
    }

    private func exploreDemo() {
        focusedField = nil
        password = ""
        store.enterDemo()
    }
}

extension Color {
    static let appBackground = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .light ? .systemGroupedBackground : UIColor(red: 11/255, green: 16/255, blue: 23/255, alpha: 1)
    })
    static let appCard = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .light ? .white : UIColor(red: 0.075, green: 0.09, blue: 0.105, alpha: 1)
    })
}

struct InformationSheet: View {
    let title: String
    let text: String
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) { Text(text); Spacer(minLength: 0) }
                .padding(24).background(Color.appBackground)
                .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("Done", "Ferdig")) { dismiss() } } }
        }
    }
}

struct StatusBanner: View {
    @EnvironmentObject private var store: CarStore
    @State private var details = false
    var body: some View {
        if store.commandName != nil || store.message != nil {
            HStack(spacing: 10) {
                if store.commandName != nil { ProgressView().controlSize(.small) }
                Button { details = true } label: {
                    Text(store.commandName.map { "\($0) …" } ?? store.message ?? "")
                        .font(.caption).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.plain)
                if store.commandName == nil {
                    Button { store.message = nil } label: { Image(systemName: "xmark") }.accessibilityLabel(tr("Dismiss", "Lukk melding"))
                }
            }.padding(.horizontal, 20).padding(.vertical, 10).background(Color.appCard)
                .sheet(isPresented: $details) {
                    InformationSheet(title: store.commandName ?? tr("Last action", "Siste handling"), text: store.message ?? tr("Waiting for the car.", "Venter på svar fra bilen."))
                }
        }
    }
}

struct CompactStatusLine: View {
    @EnvironmentObject private var store: CarStore
    var climate = false
    @State private var details = false
    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { context in
            let state = ClimateDisplayState.resolve(status: store.status, readFailed: store.statusReadFailed,
                pending: store.pendingClimate, acknowledged: store.climateAcknowledged, now: context.date)
            let age = StatusAge.resolve(store.status.reportedAt, now: context.date)
            Button { details = true } label: {
                HStack(spacing: 7) {
                    Circle().fill(tone(age)).frame(width: 7, height: 7)
                    Text(tr("Last status", "Siste status")).lineLimit(1)
                    Text(timestamp(store.status.reportedAt)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                    if climate {
                        if state == .on { ClimateActivityIcon(active: true).frame(width: 12, height: 12).foregroundStyle(.mint) }
                        Text(shortTitle(state)).lineLimit(1).foregroundStyle(.secondary).minimumScaleFactor(0.7)
                    }
                    Spacer(minLength: 0)
                    if store.busy { ProgressView().controlSize(.mini) }
                    Image(systemName: "info.circle").foregroundStyle(.secondary)
                }.font(.caption).frame(minHeight: 30)
            }.buttonStyle(.plain)
        }.sheet(isPresented: $details) { StatusDetailsView(climate: climate) }
    }
    private func tone(_ age: StatusAge) -> Color {
        switch age {
        case .fresh: return .green
        case .aging: return .orange
        case .old: return .red
        case .unknown: return .gray
        }
    }
    private func timestamp(_ date: Date?) -> String {
        guard let date else { return "—" }
        let time = displayOptions.time(date)
        if Calendar.current.isDateInToday(date) { return time }
        if Calendar.current.isDateInYesterday(date) { return tr("yesterday ", "i går ") + time }
        return displayOptions.timestamp(date)
    }
    private func shortTitle(_ state: ClimateDisplayState) -> String {
        switch state {
        case .on, .staleOn: return tr("· Climate on", "· Klima på")
        case .off, .staleOff: return tr("· Climate off", "· Klima av")
        case .starting: return tr("· Starting", "· Starter")
        case .stopping: return tr("· Stopping", "· Stopper")
        case .waitingForOn, .waitingForOff: return tr("· Waiting", "· Venter")
        case .unknown: return tr("· Climate unknown", "· Klima ukjent")
        }
    }
}

struct StatusDetailsView: View {
    @EnvironmentObject private var store: CarStore
    @Environment(\.dismiss) private var dismiss
    var climate = false
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 22) {
                if climate { Label(store.climateDisplay.title, systemImage: "wind").font(.title3.bold()) }
                if let date = store.status.reportedAt { LabeledContent(tr("Vehicle report", "Bilen rapporterte"), value: displayOptions.timestamp(date, seconds: true)) }
                if let date = store.lastStatusReadAt { LabeledContent(tr("Last checked", "Sist hentet"), value: displayOptions.time(date, seconds: true)) }
                Text(tr("P45 reads cached Hyundai status at launch and during use. Green means under 5 minutes old, orange 5–30 minutes, red over 30 minutes. Gray means the time is unknown.", "Appen leser Hyundais lagrede status når den åpnes og mens du bruker den. Denne kan være forsinket. Prikken viser bare alderen: grønn under 5 minutter, oransje 5–30 minutter, rød over 30 minutter. Grå betyr at tidspunkt mangler eller er ugyldig. Fargen betyr ikke at det er feil på bilen."))
                    .font(.footnote).foregroundStyle(.secondary)
                if store.statusReadFailed {
                    Label(tr("Last check failed", "Siste lesing mislyktes"), systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                }
                if climate {
                    LabeledContent(tr("Steering wheel heat", "Rattvarme, rapportert"), value: store.status.heatedWheel.map { $0 ? tr("On", "På") : tr("Off", "Av") } ?? tr("Unknown", "Ukjent"))
                }
                Button(tr("Read cached status", "Les lagret status")) { Task { await store.refresh() } }.buttonStyle(.bordered).disabled(store.busy)
                Button(tr("Check with car", "Kontroller mot bilen")) { Task { await store.refresh(wake: true) } }.buttonStyle(.borderedProminent).disabled(store.busy)
                Text(tr("Checking with the car wakes its modem.", "Kontroll mot bilen vekker bilens modem.")).font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }.padding(24).background(Color.appBackground)
                .navigationTitle(tr("Status details", "Statusdetaljer")).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("Done", "Ferdig")) { dismiss() } } }
        }
    }
}
