import SwiftUI

@main
@MainActor
struct OpenBlueApp: App {
    @StateObject private var store = CarStore.shared
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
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
