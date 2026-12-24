import SwiftUI
import LocalAuthentication

@main
@MainActor
struct OpenBlueApp: App {
    @StateObject private var store = CarStore.shared
    var body: some Scene {
        WindowGroup {
            ProtectedRoot()
                .environmentObject(store)
                .environment(\.locale, displayOptions.locale)
                .preferredColorScheme(displayOptions.theme == .system ? nil : (displayOptions.theme == .light ? .light : .dark))
                .sensoryFeedback(.selection, trigger: store.selectedTab) { _, _ in displayOptions.haptics }
                .tint(.mint)
                .onChange(of: store.widgetSnapshot, initial: true) { _, snapshot in
                    WidgetStatusPublisher.publish(snapshot)
                }
                .onOpenURL { url in
                    if url.scheme == "p45", url.host == "car" { store.selectedTab = .car }
                    if url.scheme == "p45", url.host == "climate" { store.selectedTab = .climate }
                }
        }
    }
}

private struct ProtectedRoot: View {
    @EnvironmentObject private var store: CarStore
    @Environment(\.scenePhase) private var phase
    @AppStorage("p45.lockApp") private var lockApp = false
    @AppStorage("p45.hidePreview") private var hidePreview = true
    @State private var authenticated = false
    @State private var authenticating = false
    @State private var curtain: UIView?

    var body: some View {
        Group {
            if lockApp && !authenticated {
                Button {
                    Task { await authenticate() }
                } label: {
                    Label(tr("Open P45", "Åpne P45"), systemImage: "faceid")
                }.disabled(authenticating)
            } else {
                RootView()
            }
        }
        .onChange(of: lockApp) { _, _ in authenticated = true }
        .onChange(of: phase, initial: true) { _, value in
            if value == .active {
                curtain?.removeFromSuperview()
                curtain = nil
                if lockApp && !authenticated && !authenticating {
                    Task { await authenticate() }
                }
            } else {
                if (hidePreview || lockApp), curtain == nil,
                   let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first?.keyWindow {
                    let cover = UIView(frame: window.bounds)
                    cover.backgroundColor = UIColor(Color.appBackground)
                    cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                    window.addSubview(cover)
                    curtain = cover
                }
                if value == .background {
                    authenticated = false
                    if lockApp { store.enteredBackground() }
                }
            }
        }
    }

    @MainActor private func authenticate() async {
        guard !authenticating else { return }
        authenticating = true
        defer { authenticating = false }
        let reason = tr("Open P45", "Åpne P45")
        let allowed = try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        authenticated = allowed == true && phase != .background
    }
}
