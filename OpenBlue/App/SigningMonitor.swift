import SwiftUI
import CryptoKit
import Network
import UserNotifications

@MainActor
final class SigningMonitor: ObservableObject {
    @Published private(set) var message = tr("Looking for Mac…", "Ser etter Mac …")
    @Published private(set) var symbol = "desktopcomputer"
    @Published private(set) var tint = Color.secondary
    @Published private(set) var checking = false
    @Published private(set) var installed: Date?
    @Published private(set) var renewing = false
    @Published private(set) var connected = false
    @Published private(set) var lastAutomatic: Date?
    @Published private(set) var syncedDays: Int?
    @Published var days = UserDefaults.standard.object(forKey: "renewalDays") as? Int ?? 3 {
        didSet {
            UserDefaults.standard.set(days, forKey: "renewalDays")
            check()
        }
    }
    @Published var reminder = UserDefaults.standard.bool(forKey: "expiryReminder")
    @Published var reminderError = false
    private static let reminderID = "p45.signing.expiry"

    func scheduleReminder(requestPermission: Bool = false) async {
        let center = UNUserNotificationCenter.current()
        if reminder { reminderError = false }
        UserDefaults.standard.set(reminder, forKey: "expiryReminder")
        guard reminder, let expires else {
            center.removePendingNotificationRequests(withIdentifiers: [Self.reminderID])
            return
        }
        do {
            if requestPermission {
                let granted = try await center.requestAuthorization(options: [.alert, .sound])
                if !granted {
                    reminder = false
                    UserDefaults.standard.set(false, forKey: "expiryReminder")
                    reminderError = true
                    return
                }
            }
            guard reminder, !Task.isCancelled else { return }
            let settings = await center.notificationSettings()
            guard reminder, !Task.isCancelled else { return }
            guard settings.authorizationStatus != .denied else {
                reminderError = true
                return
            }
            let remaining = expires.timeIntervalSinceNow
            guard remaining > 0 else { return }
            let marker = "p45.expiryAlertDate"
            if remaining <= 86400 && UserDefaults.standard.object(forKey: marker) as? Date == expires && !requestPermission { return }
            let content = UNMutableNotificationContent()
            content.title = tr("P45 signing expires soon", "P45-signeringen utløper snart")
            content.body = tr("Connect to your Mac before ", "Koble til Macen før ") + displayOptions.timestamp(expires)
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, remaining - 86400), repeats: false)
            try await center.add(UNNotificationRequest(identifier: Self.reminderID, content: content, trigger: trigger))
            UserDefaults.standard.set(expires, forKey: marker)
        } catch { reminderError = true }
    }

    private var connection: NWConnection?
    private var followUp: Task<Void, Never>?
    private let secret = Bundle.main.object(forInfoDictionaryKey: "P45PairingKey") as? String ?? ""
    var paired: Bool { secret.count == 64 }

    // Development builds contain a CMS envelope with an XML provisioning profile.
    nonisolated static func expiration(in data: Data) -> Date? {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any]
        else { return nil }
        return plist["ExpirationDate"] as? Date
    }

    let expires: Date? = {
        let root = Bundle.main.bundleURL
        let widget = root.appendingPathComponent("PlugIns/P45Widgets.appex")
        return [root, widget].compactMap { url -> Date? in
            guard let data = try? Data(contentsOf: url.appendingPathComponent("embedded.mobileprovision")) else { return nil }
            return SigningMonitor.expiration(in: data)
        }.min()
    }()

    private struct Reply: Decodable {
        let retryAt: Double?
        let attemptAt: Double?
        let days: Int?
        let lastAutomatic: Double?
        let installed: Double
        let expires: Double
        let running: Bool
        let result: String
    }

    func check(manual: Bool = false, poll: Bool = false) {
        guard paired, !checking else { return }
        followUp?.cancel()
        checking = true
        connected = false
        if !renewing {
            tint = .secondary
            message = manual ? tr("Requesting renewal…", "Ber Macen om fornyelse …") : tr("Looking for Mac…", "Ser etter Mac …")
        }
        let key = SymmetricKey(data: Data(secret.utf8))
        let suffix = SHA256.hash(data: Data(secret.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        let endpoint = NWEndpoint.service(name: "P45-" + suffix, type: "_p45renew._tcp",
                                          domain: "local.", interface: nil)
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .wifi
        let link = NWConnection(to: endpoint, using: parameters)
        connection = link
        let operation = poll ? "S" : (manual ? "M" : String(days))
        link.start(queue: .main)
        link.receive(minimumIncompleteLength: 32, maximumLength: 32) { [weak self] challenge, _, _, error in
            guard error == nil, let challenge, challenge.count == 32 else {
                Task { @MainActor in self?.finish(link, reply: nil) }
                return
            }
            var request = Data(operation.utf8)
            request.append(contentsOf: (0..<32).map { _ in UInt8.random(in: 0...255) })
            let tag = HMAC<SHA256>.authenticationCode(for: Data("request".utf8) + challenge + request, using: key)
            let prefix = Data("response".utf8) + challenge + request
            link.send(content: request + Data(tag), completion: .contentProcessed { _ in })
            // The helper closes the connection after one short signed response.
            link.receive(minimumIncompleteLength: 4096, maximumLength: 4096) { data, _, complete, _ in
                guard complete, let data, data.count > 32,
                      HMAC<SHA256>.isValidAuthenticationCode(data.prefix(32),
                        authenticating: prefix + data.dropFirst(32), using: key) else {
                    Task { @MainActor in self?.finish(link, reply: nil) }
                    return
                }
                let reply = try? JSONDecoder().decode(Reply.self, from: data.dropFirst(32))
                Task { @MainActor in self?.finish(link, reply: reply) }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            Task { @MainActor in self?.finish(link, reply: nil) }
        }
    }

    private func finish(_ link: NWConnection, reply: Reply?) {
        guard link === connection else { return }
        link.cancel()
        connection = nil
        checking = false
        renewing = false
        guard let reply else {
            symbol = "wifi.exclamationmark"
            tint = .orange
            message = tr("No reply from Mac. Status unknown. Check Wi-Fi and Local Network access.", "Macen svarer ikke. Status ukjent. Sjekk Wi-Fi og tilgang til lokalt nettverk.")
            return
        }
        connected = true
        syncedDays = reply.days
        lastAutomatic = reply.lastAutomatic.map { Date(timeIntervalSince1970: $0) }
        renewing = reply.running
        installed = Date(timeIntervalSince1970: reply.installed)
        let at = reply.attemptAt.map { displayOptions.timestamp(Date(timeIntervalSince1970: $0), seconds: true) }
        let last = at.map { tr("Last attempt · ", "Siste forsøk · ") + $0 + "\n" } ?? ""
        if reply.running {
            tint = .mint
            message = reply.result == "installing"
                ? tr("Installing on iPhone… P45 may close.", "Installerer på iPhone … P45 kan lukkes.")
                : tr("Building and signing on Mac…", "Bygger og signerer på Macen …")
            followUp = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
                self?.check(poll: true)
            }
        } else if let retry = reply.retryAt {
            let time = displayOptions.time(Date(timeIntervalSince1970: retry), seconds: true)
            symbol = "clock"
            tint = .orange
            message = tr("No new attempt. Try again after ", "Nytt forsøk ble ikke startet. Prøv igjen etter ") + time
        } else if reply.result == "failed" || reply.result == "interrupted" {
            symbol = "exclamationmark.triangle.fill"
            tint = .red
            message = last + tr("Renewal failed or stopped. Connect by USB and check the Mac signing log.", "Fornyelsen feilet eller ble avbrutt. Koble til med kabel og sjekk signeringsloggen på Macen.")
        } else if reply.result == "unchanged" {
            symbol = "calendar.badge.clock"
            tint = .orange
            let deadline = displayOptions.timestamp(Date(timeIntervalSince1970: reply.expires))
            message = last + tr("Xcode did not extend the profile. Valid until ", "Xcode forlenget ikke profilen. Gyldig til ") + deadline
        } else if reply.result == "installed" {
            symbol = "checkmark.circle.fill"
            tint = .green
            message = last + tr("Renewed and installed. Valid until ", "Fornyet og installert. Gyldig til ") + displayOptions.timestamp(Date(timeIntervalSince1970: reply.expires))
        } else {
            symbol = "desktopcomputer"
            tint = .secondary
            message = tr("Mac connected", "Mac tilkoblet")
        }
    }
}

struct SigningView: View {
    @EnvironmentObject private var signing: SigningMonitor
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(tr("App signing", "Signering"), systemImage: "checkmark.seal").font(.headline)
            if let date = signing.expires {
                LabeledContent(tr("Expires", "Utløper"), value: displayOptions.timestamp(date))
                    .foregroundStyle(date.timeIntervalSinceNow < 259200 ? Color.orange : Color.mint)
            } else {
                Text(tr("Profile expiry unavailable", "Ukjent utløpsdato"))
            }
            if signing.expires != nil {
                Toggle(tr("Notify 24 hours before expiry", "Varsle 24 timer før utløp"), isOn: $signing.reminder)
                    .onChange(of: signing.reminder) { _, enabled in
                        Task { await signing.scheduleReminder(requestPermission: enabled) }
                    }
                if signing.reminderError {
                    Text(tr("Check notification permissions in iOS Settings.", "Sjekk varslingstillatelser i iOS-innstillingene.")).font(.caption)
                }
            }
            if signing.paired {
                if let installed = signing.installed {
                    LabeledContent(tr("Last install", "Sist installert"), value: displayOptions.timestamp(installed))
                }
                LabeledContent(tr("Last auto-renewal", "Sist automatisk fornyet"),
                    value: signing.lastAutomatic.map { displayOptions.timestamp($0) } ?? "—")
                LabeledContent(tr("Auto-renew", "Automatisk fornyelse")) {
                    Picker("Auto-renew", selection: $signing.days) {
                        Text(tr("Off", "Av")).tag(0)
                        ForEach(1...5, id: \.self) { day in
                            Text("\(day) " + (day == 1 ? tr("day before", "dag før") : tr("days before", "dager før"))).tag(day)
                        }
                    }.labelsHidden().disabled(signing.checking || signing.renewing)
                }
                if signing.syncedDays != signing.days {
                    Text(tr("Changes take effect when the Mac confirms them.", "Endringer trer i kraft når Macen bekrefter dem.")).font(.caption)
                }
                HStack(alignment: .top, spacing: 10) {
                    if signing.checking || signing.renewing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: signing.symbol).foregroundStyle(signing.tint)
                    }
                    Text(signing.message).font(.footnote).fixedSize(horizontal: false, vertical: true)
                }
                Button(tr("Renew now", "Forny nå")) { signing.check(manual: true) }
                    .buttonStyle(.borderedProminent).disabled(signing.checking || signing.renewing)
            } else {
                Text(tr("Run the P45 signing setup on your Mac to pair this installation.", "Kjør signeringsoppsettet på Macen for å koble til denne installasjonen."))
                    .font(.footnote)
            }
        }
        .onAppear { signing.check() }
    }
}
