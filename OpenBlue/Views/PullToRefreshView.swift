import SwiftUI
import UIKit

struct PullToRefreshView<Content: View>: UIViewControllerRepresentable {
    @EnvironmentObject private var store: CarStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let content: Content

    func makeUIViewController(context: Context) -> VehicleRefreshController {
        VehicleRefreshController(content: hostedContent, refresh: { await store.refreshFromUser() })
    }

    func updateUIViewController(_ controller: VehicleRefreshController, context: Context) {
        controller.update(content: hostedContent, refresh: { await store.refreshFromUser() })
    }

    private var hostedContent: AnyView {
        // Carry lifecycle/appearance across without inheriting layout insets.
        // Reduce Motion is read from the system by the hosted SwiftUI views;
        // accessibilityReduceMotion is a read-only environment value.
        AnyView(content.environmentObject(store)
            .environment(\.scenePhase, scenePhase)
            .environment(\.colorScheme, colorScheme)
            .environment(\.dynamicTypeSize, dynamicTypeSize)
            .tint(.mint))
    }
}

@MainActor
final class VehicleRefreshController: UIViewController {
    private let scrollView = UIScrollView()
    private let refreshControl = UIRefreshControl()
    private let hostingController: UIHostingController<AnyView>
    private var refreshAction: @MainActor () async -> Void
    private var refreshTask: Task<Void, Never>?

    init(content: AnyView, refresh: @escaping @MainActor () async -> Void) {
        hostingController = UIHostingController(rootView: content)
        refreshAction = refresh
        super.init(nibName: nil, bundle: nil)
        // The enclosing SwiftUI screen already reserves header/tab/banner space.
        // Pulling must not change the hosted view's safe area or measured height.
        hostingController.safeAreaRegions = []
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(content:refresh:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(Color.appBackground)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.automaticallyAdjustsScrollIndicatorInsets = false
        scrollView.refreshControl = refreshControl
        refreshControl.tintColor = .systemMint
        refreshControl.addTarget(self, action: #selector(pulled), for: .valueChanged)
        view.addSubview(scrollView)

        addChild(hostingController)
        let content = hostingController.view!
        content.backgroundColor = .clear
        content.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(content)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            content.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            content.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            // Pin to the viewport itself, not an inset-dependent layout guide.
            content.widthAnchor.constraint(equalTo: scrollView.widthAnchor),
            content.heightAnchor.constraint(equalTo: scrollView.heightAnchor)
        ])
        hostingController.didMove(toParent: self)
    }

    func update(content: AnyView, refresh: @escaping @MainActor () async -> Void) {
        hostingController.rootView = content
        refreshAction = refresh
    }

    @objc private func pulled() {
        guard refreshTask == nil else { return }
        // This task belongs to the controller, rather than SwiftUI's transient
        // refresh action. A view update/tab change must not cancel the GET.
        refreshTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await refreshAction()
            refreshControl.endRefreshing()
            refreshTask = nil
        }
    }
}
