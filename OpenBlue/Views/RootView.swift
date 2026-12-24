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
                    ProgressView().tint(.mint).accessibilityLabel("Restoring session")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.appBackground.ignoresSafeArea())
            } else if store.connected && !store.requiresLogin {
                TabView(selection: $store.selectedTab) {
                    screen(HomeView(), title: store.vehicle?.name ?? "P45").tabItem { Label("Car", systemImage: "car.fill") }.tag(AppTab.car)
                    screen(ClimateView(), title: "Climate").tabItem { Label("Climate", systemImage: "wind") }.tag(AppTab.climate)
                    screen(ChargingView(), title: "Charging").tabItem { Label("Charging", systemImage: "bolt.fill") }.tag(AppTab.charging)
                    screen(LocationView(), title: "Map", pullToRefresh: false).tabItem { Label("Map", systemImage: "map") }.tag(AppTab.map)
                }
            } else { NavigationStack { LoginView() } }
        }
        .onChange(of: store.connected) { _, connected in
            if connected { starting = false }
        }
        .sheet(isPresented: $settings) { NavigationStack { SettingsView().environmentObject(signing) } }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { signing.check() }
            if phase == .background { store.enteredBackground() }
        }
        .task(id: "\(scenePhase)-\(store.connected)-\(store.requiresLogin)") {
            guard scenePhase == .active, !store.requiresLogin else { return }
            await store.becameActive()
            guard !Task.isCancelled else { return }
            starting = false
            WidgetActionCoordinator.shared.reviewWhenOpened()
            guard store.connected, !store.requiresLogin else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(45)) } catch { return }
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
                            }.buttonStyle(.plain).accessibilityLabel("Settings")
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
                .accessibilityAction(named: Text("Refresh from car")) {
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
            }
            VStack(spacing: 0) {
                TextField("Email", text: $email).textContentType(.username).keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().padding(16)
                    .focused($focusedField, equals: .email).submitLabel(.next)
                    .onSubmit { focusedField = .password }
                Divider().padding(.horizontal, 16)
                SecureField("Password", text: $password).textContentType(.password).padding(16)
                    .focused($focusedField, equals: .password).submitLabel(.done)
                    .onSubmit { focusedField = nil }
            }.background(Color.appCard, in: RoundedRectangle(cornerRadius: 20))
            Button {
                focusedField = nil
                Task { await store.login(email: email, password: password); password = "" }
            } label: {
                HStack { Spacer(); if store.busy { ProgressView() } else { Text("Sign in with myHyundai").bold() }; Spacer() }.padding(10)
            }.buttonStyle(.borderedProminent)
                .disabled(store.busy || email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
            Button("Explore demo car", action: exploreDemo)
                .frame(minHeight: 44).disabled(store.busy)
            if store.canRetryStoredLogin {
                Button("Retry saved sign-in") { Task { await store.restore() } }
                    .font(.footnote).frame(minHeight: 44).disabled(store.busy)
            }
            if focusedField == nil {
                Spacer(minLength: 0)
                Button("About P45 and privacy") { details = true }.font(.footnote)
            }
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                Color.appBackground.ignoresSafeArea()
                    .onTapGesture { focusedField = nil }
            }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Button("Demo car", action: exploreDemo).disabled(store.busy)
                        .accessibilityLabel("Explore demo car")
                    Spacer()
                    Button("Done") { focusedField = nil }
                }
            }
            .sheet(isPresented: $details) { InformationSheet(title: "About P45", text: "Independent iPhone app for European myHyundai accounts. Login tokens are stored in Keychain on this iPhone. P45 does not store passwords or use analytics. Unaffiliated with Hyundai.") }
    }

    private func exploreDemo() {
        focusedField = nil
        password = ""
        store.enterDemo()
    }
}

extension Color {
    static let appBackground = Color(red: 11 / 255.0, green: 16 / 255.0, blue: 23 / 255.0)
    static let appCard = Color(red: 0.075, green: 0.09, blue: 0.105)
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
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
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
                    Button { store.message = nil } label: { Image(systemName: "xmark") }.accessibilityLabel("Dismiss")
                }
            }.padding(.horizontal, 20).padding(.vertical, 10).background(Color.appCard)
                .sheet(isPresented: $details) {
                    InformationSheet(title: store.commandName ?? "Last action", text: store.message ?? "Waiting for the car.")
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
                    Text("Last status").lineLimit(1)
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
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(date) { return time }
        if Calendar.current.isDateInYesterday(date) { return "yesterday " + time }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
    private func shortTitle(_ state: ClimateDisplayState) -> String {
        switch state {
        case .on, .staleOn: return "· Climate on"
        case .off, .staleOff: return "· Climate off"
        case .starting: return "· Starting"
        case .stopping: return "· Stopping"
        case .waitingForOn, .waitingForOff: return "· Waiting"
        case .unknown: return "· Climate unknown"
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
                if let date = store.status.reportedAt { LabeledContent("Vehicle report", value: date.formatted(date: .abbreviated, time: .standard)) }
                if let date = store.lastStatusReadAt { LabeledContent("Last checked", value: date.formatted(date: .omitted, time: .standard)) }
                Text("P45 reads cached Hyundai status at launch and during use. Green means under 5 minutes old, orange 5–30 minutes, red over 30 minutes. Gray means the time is unknown.")
                    .font(.footnote).foregroundStyle(.secondary)
                if store.statusReadFailed {
                    Label("Last check failed", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                }
                if climate {
                    LabeledContent("Steering wheel heat", value: store.status.heatedWheel.map { $0 ? "On" : "Off" } ?? "Unknown")
                }
                Button("Read cached status") { Task { await store.refresh() } }.buttonStyle(.bordered).disabled(store.busy)
                Button("Check with car") { Task { await store.refresh(wake: true) } }.buttonStyle(.borderedProminent).disabled(store.busy)
                Text("Checking with the car wakes its modem.").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }.padding(24).background(Color.appBackground)
                .navigationTitle("Status details").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
