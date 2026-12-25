import SwiftUI

private struct PlayerBarHeightKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// The height covered by the player bar at the bottom of a tab; zero while there is none.
    var playerBarHeight: CGFloat {
        get { self[PlayerBarHeightKey.self] }
        set { self[PlayerBarHeightKey.self] = newValue }
    }
}

private struct PlayerBarSpace: ViewModifier {
    @Environment(\.playerBarHeight) private var height

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: height).allowsHitTesting(false)
        }
    }
}

extension View {
    /// Lets the end of a list or page scroll out from under the player bar. An inset around a
    /// whole `NavigationStack` does not reach the lists inside it, so each of them has its own.
    func playerBarSpace() -> some View { modifier(PlayerBarSpace()) }
}
