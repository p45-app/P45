import SwiftUI
import CryptoKit
import Network

@MainActor
final class SigningMonitor: ObservableObject {
    @Published private(set) var message = "Looking for Mac…"
    @Published private(set) var checking = false
    @Published private(set) var installed: Date?
    @Published private(set) var renewing = false
    @Published private(set) var connected = false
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
        let installed: Double
        let expires: Double
        let running: Bool
        let result: String
    }

    func check(manual: Bool = false) {
        guard paired, !checking else { return }
        followUp?.cancel()
        checking = true
        connected = false
        message = "Looking for Mac…"
        let key = SymmetricKey(data: Data(secret.utf8))
        let suffix = SHA256.hash(data: Data(secret.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        let endpoint = NWEndpoint.service(name: "P45-" + suffix, type: "_p45renew._tcp",
                                          domain: "local.", interface: nil)
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .wifi
        let link = NWConnection(to: endpoint, using: parameters)
        connection = link
        link.start(queue: .main)
        link.receive(minimumIncompleteLength: 32, maximumLength: 32) { [weak self] challenge, _, _, error in
            guard error == nil, let challenge, challenge.count == 32 else {
                Task { @MainActor in self?.finish(link, reply: nil) }
                return
            }
            var request = Data((manual ? "M" : "A").utf8)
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
            message = "Mac unavailable. Check Wi-Fi and Local Network access."
            return
        }
        connected = true
        renewing = reply.running
        installed = Date(timeIntervalSince1970: reply.installed)
        if reply.running {
            message = "Renewing on Mac… P45 may close during installation."
            followUp = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                self?.check()
            }
        } else if reply.result == "failed" {
            message = "Renewal failed. Connect by USB and check the Mac signing log."
        } else if reply.result == "unchanged" {
            message = "Xcode reused the profile. The Mac will retry when due."
        } else {
            message = "Mac connected. Automatic renewal starts three days before expiry."
        }
    }
}

struct SigningView: View {
    @EnvironmentObject private var signing: SigningMonitor
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("App signing", systemImage: "checkmark.seal").font(.headline)
            if let date = signing.expires {
                LabeledContent("Expires", value: date.formatted(date: .abbreviated, time: .shortened))
                    .foregroundStyle(date.timeIntervalSinceNow < 259200 ? Color.orange : Color.mint)
            } else {
                Text("Profile expiry unavailable")
            }
            if signing.paired {
                if let installed = signing.installed {
                    LabeledContent("Last install", value: installed.formatted(date: .abbreviated, time: .shortened))
                }
                Label(signing.message, systemImage: signing.connected ? "desktopcomputer" : "wifi")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Renew now") { signing.check(manual: true) }
                    .buttonStyle(.borderedProminent).disabled(signing.checking || signing.renewing)
            } else {
                Text("Run the P45 signing setup on your Mac to pair this installation.")
                    .font(.footnote)
            }
        }
        .onAppear { signing.check() }
    }
}
