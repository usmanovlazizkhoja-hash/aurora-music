import SwiftUI
import XCTest
@testable import AURORAMusic

/// The last song of a list must not stay under the player bar.
@MainActor
final class PlayerBarSpaceTests: XCTestCase {
    func testListsInsideANavigationStackEndAboveThePlayerBar() async throws {
        let without = try await bottomInset(barHeight: 0)
        let with = try await bottomInset(barHeight: 70)
        XCTAssertEqual(with - without, 70, accuracy: 1)
    }

    private func bottomInset(barHeight: CGFloat) async throws -> CGFloat {
        let view = NavigationStack {
            List(0..<60, id: \.self) { Text(verbatim: "\($0)") }.playerBarSpace()
        }
        .environment(\.playerBarHeight, barHeight)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        var list: UIScrollView?
        let isShown = await waitUntil(timeout: .seconds(10)) {
            list = Self.scrollView(in: window)
            return (list?.contentSize.height ?? 0) > 1_000
        }
        XCTAssertTrue(isShown)
        return try XCTUnwrap(list).adjustedContentInset.bottom
    }

    private static func scrollView(in view: UIView) -> UIScrollView? {
        (view as? UIScrollView) ?? view.subviews.lazy.compactMap(scrollView).first
    }
}
