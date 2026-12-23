import SafariServices
import SwiftUI

/// A page of another service that opens inside AURORA.
struct WebPage: Identifiable, Equatable {
    let url: URL
    var id: URL { url }

    /// YouTube's own page with the videos found for a song. The user picks one, and YouTube plays
    /// it with its picture, its controls and its ads.
    static func youTube(_ song: String) -> WebPage? {
        ServiceLinks.youTube(song).map(WebPage.init)
    }
}

extension View {
    /// Shows `page` over the screen and silences AURORA meanwhile.
    func webPage(_ page: Binding<WebPage?>) -> some View { modifier(WebPageSheet(page: page)) }
}

private struct WebPageSheet: ViewModifier {
    @Binding var page: WebPage?
    @Environment(OnlinePlayer.self) private var onlinePlayer
    @Environment(PlayerController.self) private var player

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: $page) { SafariView(url: $0.url).ignoresSafeArea() }
            .onChange(of: page) { _, page in
                guard page != nil else { return }
                onlinePlayer.pause()
                player.pause()
            }
    }
}

/// The system's own browser view: AURORA neither sees nor changes what happens in it.
private struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.dismissButtonStyle = .close
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
