import SwiftUI

extension View {
    /// Presents `PlayerController.playbackError`. A view cannot show an alert while it is
    /// presenting a sheet, so each sheet attaches its own and the view below passes
    /// `isActive: false` for as long as the sheet is open.
    func playbackErrorAlert(isActive: Bool = true) -> some View {
        modifier(PlaybackErrorAlert(isActive: isActive))
    }
}

private struct PlaybackErrorAlert: ViewModifier {
    @Environment(PlayerController.self) private var player
    let isActive: Bool

    func body(content: Content) -> some View {
        content.alert(
            "Playback problem",
            isPresented: Binding(
                get: { isActive && player.playbackError != nil },
                set: { isPresented in
                    if !isPresented { player.clearError() }
                }
            ),
            presenting: player.playbackError
        ) { _ in
            Button("OK", role: .cancel) { player.clearError() }
        } message: { error in
            Text(error.localizedDescription)
        }
    }
}
