#if canImport(UIKit)
import SwiftUI
import UIKit
import XCTest
@testable import OpenBlue

final class PullToRefreshLayoutTests: XCTestCase {
    @MainActor
    func testInsetsAndResizeDoNotChangeTheContentHeight() throws {
        let controller = VehicleRefreshController(content: AnyView(Color.clear), refresh: {})
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: 650)
        controller.view.layoutIfNeeded()
        let scroll = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UIScrollView }.first)
        let content = try XCTUnwrap(controller.children.first?.view)
        XCTAssertEqual(content.bounds.height, 650, accuracy: 0.5)
        XCTAssertEqual(scroll.contentInsetAdjustmentBehavior, .never)
        scroll.contentInset.top = 88
        scroll.contentOffset.y = -88
        controller.view.layoutIfNeeded()
        XCTAssertEqual(content.bounds.height, 650, accuracy: 0.5)
        controller.view.frame.size.height = 520
        controller.view.layoutIfNeeded()
        XCTAssertEqual(content.bounds.height, 520, accuracy: 0.5)
        XCTAssertEqual(scroll.contentSize.height, 520, accuracy: 0.5)
    }

    @MainActor
    func testRepeatedControlEventsOnlyStartOneJobAndEndTheSpinner() async throws {
        let started = expectation(description: "Refresh action started")
        let gate = RefreshLayoutGate()
        var calls = 0
        let controller = VehicleRefreshController(content: AnyView(Color.clear)) {
            calls += 1
            started.fulfill()
            await gate.wait()
        }
        controller.loadViewIfNeeded()
        let scroll = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UIScrollView }.first)
        let refresh = try XCTUnwrap(scroll.refreshControl)
        // UIKit ends an offscreen refresh automatically. Host the control as it is in the app.
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        refresh.beginRefreshing()
        refresh.sendActions(for: .valueChanged)
        refresh.sendActions(for: .valueChanged)
        await fulfillment(of: [started], timeout: 2)
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(refresh.isRefreshing)
        await gate.release()
        for _ in 0..<50 {
            if !refresh.isRefreshing { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(refresh.isRefreshing)
    }
}

private actor RefreshLayoutGate {
    private var opened = false
    private var continuation: CheckedContinuation<Void, Never>?
    func wait() async {
        if opened { return }
        await withCheckedContinuation { continuation = $0 }
    }
    func release() {
        opened = true
        continuation?.resume()
        continuation = nil
    }
}
#endif
