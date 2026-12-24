import SwiftUI

struct DepartureScheduleView: View {
    @EnvironmentObject private var store: CarStore
    @Environment(\.dismiss) private var dismiss
    @State private var source: DepartureScheduleSnapshot?
    @State private var drafts = [DepartureDraft(), DepartureDraft()]
    @State private var index = 0
    @State private var pin = ""
    @State private var loaded = false
    @State private var errorDetails = false
    @FocusState private var enteringPIN: Bool

    private var draft: Binding<DepartureDraft> { $drafts[index] }
    private var changed: Bool { source.map { drafts[index] != $0.plans[index].draft } ?? false }
    private var canSave: Bool {
        source != nil && changed && drafts[index].valid && !store.busy && !store.departureAwaitingVerification
            && (store.demo || HyundaiEUClient.validDeparturePIN(pin))
    }
    private var clock: Binding<Date> {
        Binding(get: {
            Self.calendar.date(from: DateComponents(year: 2001, month: 1, day: 15,
                hour: drafts[index].hour, minute: drafts[index].minute))!
        }, set: {
            let parts = Self.calendar.dateComponents([.hour, .minute], from: $0)
            drafts[index].hour = parts.hour ?? 0
            drafts[index].minute = parts.minute ?? 0
        })
    }
    private static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Europe/Oslo")!
        return value
    }

    var body: some View {
        NavigationStack {
            GeometryReader { viewport in
                let compact = viewport.size.height < 740
                VStack(spacing: compact ? 6 : 16) {
                    if let source {
                        if !enteringPIN {
                            Picker(tr("Departure schedule", "Avreiseplan"), selection: $index) {
                                Text("Plan 1").tag(0)
                                Text("Plan 2").tag(1)
                            }.pickerStyle(.segmented).disabled(store.busy)
                            feedback
                            Toggle(tr("Scheduled climate", "Planlagt klima"), isOn: draft.enabled).tint(.mint).disabled(store.busy)
                            VStack(spacing: compact ? 6 : 16) {
                                DatePicker(tr("Ready to leave", "Klar til avreise"), selection: clock, displayedComponents: [.hourAndMinute])
                                    .datePickerStyle(.compact)
                                    .environment(\.timeZone, Self.calendar.timeZone)
                                    .environment(\.locale, displayOptions.locale)
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(tr("Weekly · Oslo time", "Gjenta hver uke · norsk tid")).font(.caption).foregroundStyle(.secondary)
                                    HStack(spacing: 5) {
                                        ForEach(DepartureWeekday.allCases) { day in
                                            let selected = drafts[index].days.contains(day.rawValue)
                                            Button {
                                                if selected { drafts[index].days.removeAll { $0 == day.rawValue } }
                                                else { drafts[index].days.append(day.rawValue); drafts[index].days.sort() }
                                            } label: {
                                                Text(day.shortName).font(.system(size: 13, weight: .medium))
                                                    .frame(maxWidth: .infinity, minHeight: 36)
                                                    .background(selected ? Color.mint.opacity(0.22) : Color.appCard,
                                                        in: RoundedRectangle(cornerRadius: 10))
                                            }.buttonStyle(.plain).accessibilityLabel(day.title)
                                                .accessibilityValue(selected ? tr("Selected", "Valgt") : tr("Not selected", "Ikke valgt"))
                                        }
                                    }
                                }
                                Stepper(tr("Temperature", "Temperatur") + " " + displayOptions.temperature(drafts[index].temperature), value: draft.temperature, in: 17...27, step: 0.5)
                                Toggle(tr("Front defrost", "Avising foran"), isOn: draft.defrost).tint(.mint)
                            }.disabled(!drafts[index].enabled || store.busy)
                            Text(tr("The car manages preconditioning while connected to an AC charger. Departure time also affects scheduled charging.", "Bilen styrer forvarmingen før avreise. Krever tilkoblet AC-lader. Avreisetiden brukes også av eventuell planlagt lading."))
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text("Plan \(index + 1) · \(drafts[index].enabled ? displayOptions.time(clock.wrappedValue, zone: Self.calendar.timeZone) : tr("climate off", "klima av")) · \(displayOptions.temperature(drafts[index].temperature))")
                                .font(.subheadline)
                            feedback
                        }
                        if store.departureAwaitingVerification {
                            Button(tr("Use current schedule", "Bruk gjeldende plan")) {
                                store.useReportedDeparturePlan()
                                if !store.departureAwaitingVerification, let snapshot = store.departureSchedule {
                                    self.source = snapshot
                                    drafts = snapshot.plans.map(\.draft)
                                }
                            }.disabled(!store.canUseReportedDeparturePlan)
                            Text(tr("A change already sent to the car will still apply.", "Dette trekker ikke tilbake en sendt endring.")).font(.caption2).foregroundStyle(.secondary)
                        } else if !store.demo {
                            SecureField(tr("Bluelink PIN · 4 digits", "Bluelink-PIN · 4 siffer"), text: $pin)
                                .keyboardType(.numberPad).textContentType(.password)
                                .focused($enteringPIN).padding(12).background(Color.appCard, in: RoundedRectangle(cornerRadius: 12))
                                .disabled(store.busy || store.departureAwaitingVerification)
                            Text(tr("The PIN is used only when saving.", "PIN brukes ved lagring og lagres ikke.")).font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        HStack(spacing: 12) {
                            Button(tr("Fetch from car", "Hent fra bilen")) { Task { await load(wake: true) } }
                                .buttonStyle(.bordered).disabled(store.busy)
                            Button {
                                enteringPIN = false
                                let selected = index
                                let selectedDraft = drafts[selected]
                                let code = pin
                                pin = ""
                                Task {
                                    await store.saveDepartureSchedule(index: selected, draft: selectedDraft, expected: source, pin: code)
                                    if store.departureState == .verified, let updated = store.departureSchedule {
                                        self.source = updated
                                        drafts[selected] = updated.plans[selected].draft
                                    }
                                }
                            } label: {
                                if store.busy { ProgressView() }
                                else { Text(tr("Save schedule \(index + 1)", "Lagre plan \(index + 1)")).bold() }
                            }.buttonStyle(.borderedProminent).disabled(!canSave)
                        }
                    } else {
                        Spacer(minLength: 0)
                        if store.busy || !loaded { ProgressView(tr("Fetching schedule …", "Henter avreiseplan …")) }
                        else {
                            Text(store.departureError ?? tr("Schedule not yet loaded.", "Planen er ikke hentet ennå.")).font(.callout).multilineTextAlignment(.center)
                            Button(tr("Fetch from car", "Hent fra bilen")) { Task { await load(wake: true) } }.buttonStyle(.borderedProminent)
                        }
                        Spacer(minLength: 0)
                    }
                }.padding(compact ? 16 : 22).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.appBackground.ignoresSafeArea().onTapGesture { enteringPIN = false })
            }
            .navigationTitle(tr("Departure schedule", "Avreiseplan")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(tr("Done", "Ferdig")) { dismiss() }.disabled(store.busy) }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button(tr("Done", "Ferdig")) { enteringPIN = false } }
            }
            .interactiveDismissDisabled(store.busy)
            .sheet(isPresented: $errorDetails) { InformationSheet(title: tr("Departure schedule", "Avreiseplan"), text: store.departureError ?? "") }
            .task { await load(wake: false) }
        }
    }

    private var feedback: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                if store.busy { ProgressView().controlSize(.small) }
                else { Image(systemName: store.departureState == .verified && !changed ? "checkmark.circle.fill" : "calendar.badge.clock") }
                Text(feedbackTitle).font(.subheadline.weight(.medium))
                if store.departureError != nil {
                    Spacer(minLength: 0)
                    Button { errorDetails = true } label: { Image(systemName: "info.circle.fill").foregroundStyle(.orange) }
                        .accessibilityLabel(tr("Show full Hyundai message", "Vis hele meldingen fra Hyundai"))
                }
            }.foregroundStyle(store.departureState == .verified && !changed ? Color.mint : .secondary)
            if store.demo { Text(tr("Demo · no vehicle connection", "Demo · ingen bil kontaktes")).font(.caption).foregroundStyle(.orange) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var feedbackTitle: String {
        switch store.departureState {
        case .sending: return tr("Sending schedule …", "Sender avreiseplan …")
        case .verifying: return tr("Verifying with Hyundai …", "Kontrollerer hos Hyundai …")
        case .unverified: return tr("Sent · unverified", "Sendt · ikke verifisert")
        case .verified where !changed: return store.demo ? tr("Saved in demo", "Lagret i demo") : tr("Confirmed by Hyundai", "Bekreftet fra Hyundai")
        default:
            if store.departureError != nil { return tr("Check departure schedule", "Kontroller avreiseplanen") }
            return changed ? tr("Unsaved changes", "Ulagrede endringer") : tr("Fetched from Hyundai", "Hentet fra Hyundai")
        }
    }

    private func load(wake: Bool) async {
        enteringPIN = false
        pin = ""
        await store.loadDepartureSchedule(wake: wake)
        loaded = true
        if store.departureError == nil, let snapshot = store.departureSchedule {
            // Loading is explicit and restores the values actually reported by Hyundai.
            source = snapshot
            drafts = snapshot.plans.map(\.draft)
        }
    }
}
