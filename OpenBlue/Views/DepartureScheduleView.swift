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
                            Picker("Departure schedule", selection: $index) {
                                Text("Plan 1").tag(0)
                                Text("Plan 2").tag(1)
                            }.pickerStyle(.segmented).disabled(store.busy)
                            feedback
                            Toggle("Scheduled climate", isOn: draft.enabled).tint(.mint).disabled(store.busy)
                            VStack(spacing: compact ? 6 : 16) {
                                DatePicker("Ready to leave", selection: clock, displayedComponents: [.hourAndMinute])
                                    .datePickerStyle(.compact)
                                    .environment(\.timeZone, Self.calendar.timeZone)
                                    .environment(\.locale, Locale(identifier: "en_GB"))
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Weekly · Oslo time").font(.caption).foregroundStyle(.secondary)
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
                                                .accessibilityValue(selected ? "Selected" : "Not selected")
                                        }
                                    }
                                }
                                Stepper("Temperature: \(drafts[index].temperature.formatted()) °C", value: draft.temperature, in: 17...27, step: 0.5)
                                Toggle("Front defrost", isOn: draft.defrost).tint(.mint)
                            }.disabled(!drafts[index].enabled || store.busy)
                            Text("The car manages preconditioning while connected to an AC charger. Departure time also affects scheduled charging.")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text("Plan \(index + 1) · \(drafts[index].enabled ? drafts[index].timeText : "climate off") · \(drafts[index].temperature.formatted()) °C")
                                .font(.subheadline)
                            feedback
                        }
                        if store.departureAwaitingVerification {
                            Button("Use current schedule") {
                                store.useReportedDeparturePlan()
                                if !store.departureAwaitingVerification, let snapshot = store.departureSchedule {
                                    self.source = snapshot
                                    drafts = snapshot.plans.map(\.draft)
                                }
                            }.disabled(!store.canUseReportedDeparturePlan)
                            Text("A change already sent to the car will still apply.").font(.caption2).foregroundStyle(.secondary)
                        } else if !store.demo {
                            SecureField("Bluelink PIN · 4 digits", text: $pin)
                                .keyboardType(.numberPad).textContentType(.password)
                                .focused($enteringPIN).padding(12).background(Color.appCard, in: RoundedRectangle(cornerRadius: 12))
                                .disabled(store.busy || store.departureAwaitingVerification)
                            Text("The PIN is used only when saving.").font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        HStack(spacing: 12) {
                            Button("Fetch from car") { Task { await load(wake: true) } }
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
                                else { Text("Save schedule \(index + 1)").bold() }
                            }.buttonStyle(.borderedProminent).disabled(!canSave)
                        }
                    } else {
                        Spacer(minLength: 0)
                        if store.busy || !loaded { ProgressView("Fetching schedule …") }
                        else {
                            Text(store.departureError ?? "Schedule not yet loaded.").font(.callout).multilineTextAlignment(.center)
                            Button("Fetch from car") { Task { await load(wake: true) } }.buttonStyle(.borderedProminent)
                        }
                        Spacer(minLength: 0)
                    }
                }.padding(compact ? 16 : 22).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.appBackground.ignoresSafeArea().onTapGesture { enteringPIN = false })
            }
            .navigationTitle("Departure schedule").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.disabled(store.busy) }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { enteringPIN = false } }
            }
            .interactiveDismissDisabled(store.busy)
            .sheet(isPresented: $errorDetails) { InformationSheet(title: "Departure schedule", text: store.departureError ?? "") }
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
                        .accessibilityLabel("Show full Hyundai message")
                }
            }.foregroundStyle(store.departureState == .verified && !changed ? Color.mint : .secondary)
            if store.demo { Text("Demo · no vehicle connection").font(.caption).foregroundStyle(.orange) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var feedbackTitle: String {
        switch store.departureState {
        case .sending: return "Sending schedule …"
        case .verifying: return "Verifying with Hyundai …"
        case .unverified: return "Sent · unverified"
        case .verified where !changed: return store.demo ? "Saved in demo" : "Confirmed by Hyundai"
        default:
            if store.departureError != nil { return "Check departure schedule" }
            return changed ? "Unsaved changes" : "Fetched from Hyundai"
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
