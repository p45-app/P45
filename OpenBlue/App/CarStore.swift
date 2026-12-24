import Combine
import Foundation
import LocalAuthentication

@MainActor
final class CarStore: ObservableObject {
    static let shared = CarStore()
    @Published private(set) var connected = false
    @Published private(set) var demo = false
    @Published private(set) var busy = false
    @Published private(set) var requiresLogin = false
    @Published private(set) var canRetryStoredLogin = false
    @Published private(set) var widgetActivity: WidgetActivity?
    @Published private(set) var vehicles: [Vehicle] = []
    @Published private(set) var vehicle: Vehicle?
    @Published private(set) var status = VehicleStatus()
    @Published private(set) var lastStatusReadAt: Date?
    @Published private(set) var statusReadFailed = false
    @Published private(set) var pendingClimate: Bool?
    @Published private(set) var climateAcknowledged = false
    @Published private(set) var climateRun: ClimateRun?
    private var climateSentAt: Date?
    @Published var message: String?
    @Published var error: String?
    @Published var selectedTab: AppTab = .car
    @Published private(set) var presets = ClimatePresets.load()
    @Published private(set) var commandName: String?
    @Published private(set) var departureSchedule: DepartureScheduleSnapshot?
    @Published private(set) var departureState = DepartureSaveState.idle
    @Published private(set) var departureError: String?
    private var pendingDeparture: DepartureSubmission?
    private var manualRefreshTask: Task<Void, Never>?
    private var manualRefreshID: UUID?
    private var foregroundTask: Task<Void, Never>?
    private var foregroundID = UUID()
    private var foreground = false
    private var pendingForegroundWake = false
    private var foregroundPolicy: ForegroundRefreshPolicy
    private let preferences: UserDefaults
    private let unlockAuthentication: () async throws -> Bool
    private let widgetPublication: (WidgetSnapshot) -> Void
    let client: HyundaiEUClient

    init(client: HyundaiEUClient = HyundaiEUClient(), defaults: UserDefaults = .standard,
         unlockAuthentication: (() async throws -> Bool)? = nil, widgetPublication: ((WidgetSnapshot) -> Void)? = nil) {
        self.preferences = defaults
        self.client = client
        foregroundPolicy = ForegroundRefreshPolicy(defaults: defaults)
        self.unlockAuthentication = unlockAuthentication ?? {
            let context = LAContext()
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: tr("Unlock IONIQ 5", "Lås opp IONIQ 5"))
        }
        self.widgetPublication = widgetPublication ?? WidgetStatusPublisher.publish
    }

    private func noteAuthentication(_ error: Error) {
        if case CarError.authenticationRequired = error { requiresLogin = true }
    }

    func setWidgetActivity(_ activity: WidgetActivity?) {
        widgetActivity = activity
        widgetPublication(widgetSnapshot)
    }

    func enteredBackground(now: Date = Date()) {
        foreground = false
        foregroundPolicy.enteredBackground(now: now)
    }

    /// Store ownership keeps a connected-state/SwiftUI task change from cancelling the read.
    func becameActive(now: Date = Date()) async {
        foreground = true
        if foregroundPolicy.becameActive(now: now) { pendingForegroundWake = true }
        if let task = foregroundTask { await task.value; return }
        guard !requiresLogin else { return }
        let id = UUID()
        foregroundID = id
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            while busy {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
            guard foreground, foregroundID == id else { return }
            if !connected { await restore() }
            guard connected, !demo, !requiresLogin, foreground, foregroundID == id else { return }
            // Restore/login already fetched cached status. Avoid an immediate duplicate.
            if lastStatusReadAt.map({ now.timeIntervalSince($0) >= 2 }) ?? true {
                await refresh(silent: true)
            }
            guard foreground, foregroundID == id, !requiresLogin, pendingForegroundWake, let vehicle else { return }
            pendingForegroundWake = false
            if foregroundPolicy.shouldWake(vehicleID: vehicle.id, reportedAt: status.reportedAt,
                                           readFailed: statusReadFailed, now: now) {
                await refreshLive(silent: true)
            }
        }
        foregroundTask = task
        await task.value
        if foregroundID == id { foregroundTask = nil }
    }

    private func cancelForegroundRefresh() {
        foregroundID = UUID()
        foregroundTask?.cancel()
        foregroundTask = nil
    }

    func savePreset(_ preset: ClimatePreset, season: PresetSeason) {
        do {
            var updated = presets
            updated[season] = preset
            try updated.save()
            presets = updated
        } catch { self.error = error.localizedDescription }
    }

    var climateDisplay: ClimateDisplayState {
        ClimateDisplayState.resolve(status: status, readFailed: statusReadFailed,
                                    pending: pendingClimate, acknowledged: climateAcknowledged)
    }

    func climateButton(for preset: ClimatePreset, favorite: PresetSeason? = nil, now: Date = Date()) -> ClimateButtonPresentation {
        let display = ClimateDisplayState.resolve(status: status, readFailed: statusReadFailed,
            pending: pendingClimate, acknowledged: climateAcknowledged, now: now)
        return .resolve(display: display, status: status, run: climateRun, preset: preset, favorite: favorite)
    }

    private func accept(_ updated: VehicleStatus) {
        lastStatusReadAt = Date()
        statusReadFailed = false
        // An older cached response must not replace a newer snapshot.
        if let old = status.reportedAt, let new = updated.reportedAt, new < old {
            // Cached status can supply an odometer omitted by a newer live read.
            // It must not replace the newer door, climate or battery snapshot.
            if status.odometerKM == nil { status.odometerKM = updated.odometerKM }
            return
        }
        let coordinate = status.coordinate
        let odometerKM = status.odometerKM
        status = updated
        if status.coordinate == nil { status.coordinate = coordinate }
        if status.odometerKM == nil { status.odometerKM = odometerKM }
        if var activity = widgetActivity, [.waiting, .unverified, .confirmed].contains(activity.phase),
           activity.matches(locked: status.locked, climateOn: status.climateOn,
                            temperature: status.cabinTarget, reportedAt: status.reportedAt) {
            activity.phase = .confirmed
            widgetActivity = activity
        }
        if let pendingClimate, let sent = climateSentAt {
            if status.climateOn == pendingClimate,
               let reported = status.reportedAt, reported >= sent.addingTimeInterval(-5) {
                self.pendingClimate = nil
            } else if Date().timeIntervalSince(sent) > 180 {
                self.pendingClimate = nil
                message = tr("Command confirmed. Check the car for the latest climate status.", "Kommandoen er bekreftet, men ny klimastatus mangler. Kontroller status mot bilen.")
            }
        }
        if let run = climateRun, pendingClimate != true,
           let reported = status.reportedAt, reported >= run.sentAt.addingTimeInterval(-5),
           status.climateOn == false || status.cabinTarget.map({ abs($0 - run.preset.temperature) >= 0.25 }) == true {
            climateRun = nil
        }
    }

    func restore() async {
        guard !busy, !connected else { return }
        busy = true
        defer { busy = false }
        do {
            canRetryStoredLogin = false
            if try await client.restore() { try await loadAccount() }
        } catch {
            noteAuthentication(error)
            canRetryStoredLogin = !requiresLogin
            self.error = error.localizedDescription
        }
    }

    func login(email: String, password: String) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await client.login(email: email.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
            requiresLogin = false
            canRetryStoredLogin = false
            try await loadAccount()
        } catch { noteAuthentication(error); self.error = error.localizedDescription }
    }

    private func loadAccount() async throws {
        vehicles = try await client.vehicles()
        let preferred = preferences.string(forKey: "p45.defaultVehicle")
        guard let first = vehicles.first(where: { $0.id == preferred }) ?? vehicles.first else { throw CarError.message(tr("No vehicles found on this account.", "Ingen biler ble funnet på denne kontoen.")) }
        widgetActivity = nil
        vehicle = first
        status = VehicleStatus()
        lastStatusReadAt = nil
        demo = false
        connected = true
        do { accept(try await client.status(first)) }
        catch { noteAuthentication(error); statusReadFailed = true; self.error = error.localizedDescription }
    }

    func enterDemo() {
        guard !busy else { return }
        cancelManualRefresh()
        cancelForegroundRefresh()
        resetDepartureSchedule()
        widgetActivity = nil
        WidgetStatusPublisher.clearAction()
        demo = true
        requiresLogin = false
        connected = true
        let car = Vehicle(id: "demo", name: tr("My IONIQ 5", "Min IONIQ 5"), model: "IONIQ 5 P45 · 2021", protocolVersion: 0)
        vehicles = [car]
        vehicle = car
        status = .demo
        lastStatusReadAt = Date()
        statusReadFailed = false
        pendingClimate = nil
        climateRun = nil
        message = nil
    }

    func select(_ selected: Vehicle) async {
        guard !busy, !demo else { return }
        cancelManualRefresh()
        cancelForegroundRefresh()
        resetDepartureSchedule()
        widgetActivity = nil
        WidgetStatusPublisher.clearAction()
        busy = true
        defer { busy = false }
        preferences.set(selected.id, forKey: "p45.defaultVehicle")
        vehicle = selected
        status = VehicleStatus()
        lastStatusReadAt = nil
        pendingClimate = nil
        climateRun = nil
        message = nil
        do { accept(try await client.status(selected)) }
        catch { noteAuthentication(error); statusReadFailed = true; self.error = error.localizedDescription }
    }

    func refresh(wake: Bool = false, silent: Bool = false) async {
        guard !busy, let vehicle else { return }
        busy = true
        defer { busy = false }
        if demo {
            status.reportedAt = Date()
            lastStatusReadAt = Date()
            if !silent { message = tr("Demo mode. No request sent.", "Demo: ingen forespørsel ble sendt til en bil.") }
            return
        }
        if wake { foregroundPolicy.recordLiveRead(vehicleID: vehicle.id, now: Date()) }
        do {
            accept(try await client.status(vehicle, wake: wake))
        } catch {
            // Cancellation is lifecycle control, not a Hyundai rejection.
            // Preserve the last snapshot and do not show an "avbrutt" alert.
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            noteAuthentication(error)
            statusReadFailed = true
            if !silent { self.error = error.localizedDescription }
        }
    }

    func refreshFromUser() async {
        await refreshLive(silent: false)
    }

    private func refreshLive(silent: Bool) async {
        if let task = manualRefreshTask {
            await task.value
            if !silent, statusReadFailed, !requiresLogin, error == nil {
                error = tr("Unable to refresh vehicle status. Check your connection and try again.", "Kunne ikke hente ny bilstatus. Prøv igjen når forbindelsen er tilbake.")
            }
            return
        }
        guard let vehicleID = vehicle?.id else { return }
        let id = UUID()
        manualRefreshID = id
        // Keep one live read alive independently of the gesture's task.
        // Wait for an ongoing cached read/command, rather than silently skipping.
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            while busy {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
            guard !Task.isCancelled, vehicle?.id == vehicleID else { return }
            await refresh(wake: true, silent: silent)
        }
        manualRefreshTask = task
        await task.value
        if manualRefreshID == id {
            manualRefreshTask = nil
            manualRefreshID = nil
        }
    }

    private func cancelManualRefresh() {
        manualRefreshTask?.cancel()
        manualRefreshTask = nil
        manualRefreshID = nil
    }

    func locate() async {
        guard !busy, let vehicle else { return }
        if demo { return }
        busy = true
        defer { busy = false }
        do { status.coordinate = try await client.location(vehicle) }
        catch { noteAuthentication(error); self.error = error.localizedDescription }
    }

    func loadDepartureSchedule(wake: Bool = false) async {
        while busy {
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
        }
        guard !Task.isCancelled, let vehicle else { return }
        busy = true
        departureError = nil
        defer { busy = false }
        do {
            let snapshot: DepartureScheduleSnapshot
            if demo { snapshot = departureSchedule ?? .demo() }
            else { snapshot = try await client.departureSchedule(vehicle, wake: wake) }
            departureSchedule = snapshot
            if let pending = pendingDeparture {
                if pending.verified(by: snapshot) {
                    pendingDeparture = nil
                    departureState = .verified
                } else { departureState = .unverified }
            } else { departureState = .idle }
        } catch {
            noteAuthentication(error)
            departureError = error.localizedDescription
            departureState = pendingDeparture == nil ? .idle : .unverified
        }
    }

    func saveDepartureSchedule(index: Int, draft: DepartureDraft, expected: DepartureScheduleSnapshot, pin: String) async {
        guard !busy, let vehicle else { return }
        guard pendingDeparture == nil else {
            departureError = tr("A schedule update is pending. Fetch the schedule before saving again.", "En planendring er allerede sendt. Hent fra bilen for å kontrollere den før du lagrer igjen.")
            return
        }
        busy = true
        commandName = tr("Saving departure schedule", "Lagring av avreiseplan")
        departureError = nil
        departureState = .sending
        defer { busy = false; commandName = nil }
        do {
            if demo {
                departureSchedule = try expected.demoApplying(index: index, draft: draft)
                departureState = .verified
                return
            }
            let submitted = try await client.saveDeparture(vehicle, index: index, draft: draft, expected: expected, pin: pin)
            pendingDeparture = submitted
            departureState = .verifying
            // Empty result handles occur. Only matching settings read back
            // from Hyundai verify a plan, not HTTP acceptance or a record.
            var recordFailure: String?
            var rejected = false
            if let record = submitted.recordID {
                do { _ = try await client.awaitCommand(record, vehicle: vehicle) }
                catch {
                    recordFailure = error.localizedDescription
                    if case CarError.commandRejected = error { rejected = true }
                }
            }
            do {
                let updated = try await client.departureSchedule(vehicle, wake: true)
                departureSchedule = updated
                if submitted.verified(by: updated) {
                    pendingDeparture = nil
                    departureState = .verified
                } else {
                    if rejected { pendingDeparture = nil }
                    departureState = rejected ? .idle : .unverified
                    departureError = recordFailure ?? tr("Update sent. Fetch the schedule to verify the change.", "Endringen er sendt, men er ikke bekreftet i bilens plan ennå. Hent fra bilen for å kontrollere.")
                }
            } catch {
                if rejected {
                    pendingDeparture = nil
                    departureState = .idle
                    departureError = recordFailure
                } else {
                    departureState = .unverified
                    departureError = tr("Update sent. Could not verify the schedule: ", "Endringen er sendt, men planen kunne ikke kontrolleres: ") + error.localizedDescription
                }
            }
        } catch let uncertain as DepartureWriteUncertain {
            pendingDeparture = uncertain.submission
            departureState = .unverified
            departureError = uncertain.localizedDescription
        } catch {
            noteAuthentication(error)
            departureState = .idle
            departureError = error.localizedDescription
        }
    }

    var departureAwaitingVerification: Bool { pendingDeparture != nil }

    var canUseReportedDeparturePlan: Bool {
        guard let pending = pendingDeparture, let snapshot = departureSchedule else { return false }
        return !busy && snapshot.fetchedAt > pending.sentAt
    }

    func useReportedDeparturePlan() {
        guard canUseReportedDeparturePlan else { return }
        pendingDeparture = nil
        departureState = .idle
        departureError = nil
    }

    private func resetDepartureSchedule() {
        departureSchedule = nil
        departureState = .idle
        departureError = nil
        pendingDeparture = nil
    }

    func toggleLock() async {
        guard !busy else { return }
        guard let locked = status.locked else {
            // An unknown-state tap only fetches status; it never chains an unlock.
            await refresh(wake: true)
            return
        }
        await perform(locked ? .unlock : .lock)
    }

    @discardableResult
    func perform(_ command: CarCommand, presetSeason: PresetSeason? = nil,
                 confirmationAttempts: Int = 24, progress: ((CommandProgress) -> Void)? = nil) async -> CommandOutcome {
        guard !busy, let vehicle else { return .notSent }
        var lockActivity: WidgetActivity?
        defer {
            if var activity = lockActivity {
                activity.phase = activity.matches(locked: status.locked, climateOn: status.climateOn,
                    temperature: status.cabinTarget, reportedAt: status.reportedAt) && !statusReadFailed ? .confirmed : .unverified
                publishLockActivity(activity)
            } else if progress == nil {
                widgetPublication(widgetSnapshot)
            }
        }
        busy = true
        commandName = command.label
        defer { busy = false; commandName = nil }
        let previousRun = climateRun
        var postStarted = false
        var accepted = false
        let isClimate: Bool
        switch command {
        case .climateStart: isClimate = true; pendingClimate = true
        case .climateStop: isClimate = true; pendingClimate = false
        default: isClimate = false
        }
        if isClimate { climateAcknowledged = false; climateSentAt = Date() }
        if case let .climateStart(temperature, defrost, heatedWheel, heatedRear) = command {
            climateRun = ClimateRun(preset: ClimatePreset(temperature: temperature, defrost: defrost,
                heatedWheel: heatedWheel, heatedRear: heatedRear), season: presetSeason, sentAt: climateSentAt ?? Date())
        }
        do {
            if case .unlock = command, !demo {
                guard try await unlockAuthentication() else { return .notSent }
            }
            if progress == nil {
                let action: WidgetAction?
                switch command {
                case .lock: action = .lock
                case .unlock: action = .unlock
                default: action = nil
                }
                if let action {
                    let activity = WidgetActivity(action: action, vehicleID: vehicle.id, phase: .sending,
                        startedAt: Date(), previousReport: status.reportedAt)
                    lockActivity = activity
                    publishLockActivity(activity)
                } else if widgetActivity?.pending != true && widgetActivity?.phase != .unverified {
                    widgetActivity = nil
                    WidgetStatusPublisher.clearAction()
                }
            }
            if demo {
                switch command {
                case .lock: status.locked = true
                case .unlock: status.locked = false
                case .climateStart(let temperature, _, let heatedWheel, _):
                    status.climateOn = true; status.cabinTarget = temperature; status.heatedWheel = heatedWheel
                case .climateStop: status.climateOn = false; climateRun = nil
                case .chargeLimits(let ac, let dc): status.acLimit = ac; status.dcLimit = dc
                }
                message = tr("Demo: simulated \(command.label.lowercased()). No request sent.", "Demo: \(command.label.lowercased()) simulert. Ingen bil ble kontaktet.")
                pendingClimate = nil
                status.reportedAt = Date()
                return .confirmed
            }
            progress?(.sending)
            postStarted = true
            let id = try await client.command(command, vehicle: vehicle)
            accepted = true
            if var activity = lockActivity {
                activity.phase = .waiting
                publishLockActivity(activity)
            }
            progress?(.waiting)
            message = tr("\(command.label) sent. Waiting for the car …", "\(command.label) er sendt. Venter på bekreftelse fra bilen …")
            message = try await client.awaitCommand(id, vehicle: vehicle, attempts: confirmationAttempts)
            if isClimate { climateAcknowledged = true }
            // A cached status can lag behind a confirmed command; don't invent a new state.
            do { accept(try await client.status(vehicle)) }
            catch { noteAuthentication(error); statusReadFailed = true; self.error = tr("Command confirmed. Unable to refresh status: ", "Kommandoen er bekreftet, men status kunne ikke oppdateres: ") + error.localizedDescription }
            return .confirmed
        } catch {
            noteAuthentication(error)
            message = nil
            if isClimate { pendingClimate = nil }
            if case .climateStart = command { climateRun = previousRun }
            let failureMessage = error.localizedDescription
            // A command may have failed because another app already changed the
            // state. Re-read status once, but never resend the command.
            if isClimate && !requiresLogin {
                do { accept(try await client.status(vehicle)) }
                catch { noteAuthentication(error); statusReadFailed = true }
            }
            if case .climateStop = command, climateDisplay == .off,
               let sent = climateSentAt, let reported = status.reportedAt,
               reported >= sent.addingTimeInterval(-5), !statusReadFailed {
                message = tr("The car now reports that climate is off. The stop request was not confirmed.", "Stoppforespørselen ble ikke bekreftet, men bilen rapporterer nå at klima er av.")
            } else {
                self.error = "\(command.label): \(failureMessage)"
            }
            if case CarError.commandRejected = error { return .failed }
            if accepted { return .unconfirmed }
            if requiresLogin { return .notSent }
            if let failure = error as? HyundaiHTTPFailure, failure.status < 500 { return .failed }
            return postStarted ? .unconfirmed : .notSent
        }
    }

    private func publishLockActivity(_ activity: WidgetActivity) {
        let receipts = WidgetActionReceiptStorage(directory: WidgetSharing.liveStorage().directory)
        try? receipts.save(activity)
        setWidgetActivity(activity)
    }

    func logout() async {
        guard !busy else { return }
        do {
            if !demo { try await client.logout() }
            cancelManualRefresh()
            cancelForegroundRefresh()
            pendingForegroundWake = false
            resetDepartureSchedule()
            requiresLogin = false
            canRetryStoredLogin = false
            demo = false
            connected = false
            vehicle = nil
            vehicles = []
            status = VehicleStatus()
            lastStatusReadAt = nil
            statusReadFailed = false
            pendingClimate = nil
            widgetActivity = nil
            WidgetStatusPublisher.clearAction()
            climateRun = nil
            message = nil
        } catch { noteAuthentication(error); self.error = error.localizedDescription }
    }
}
