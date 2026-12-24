import SwiftUI
import WebKit

/// YouTube's official embedded player, with its own controls and ads. AURORA only tells it which
/// video to show, and pauses it in the background as YouTube's rules demand.
struct YouTubePlayerView: UIViewRepresentable {
    let videoID: String
    /// `false` while AURORA is not on the screen.
    let isActive: Bool
    let onReport: @MainActor (YouTubeQueue.Report) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(videoID: videoID, onReport: onReport) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.userContentController.add(Messenger(coordinator: context.coordinator), name: "aurora")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.isOpaque = false
        view.backgroundColor = .black
        view.scrollView.isScrollEnabled = false
        // Otherwise the page moves up under the navigation bar.
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        // YouTube learns which app embeds the player from this address.
        view.loadHTMLString(Self.page(videoID: videoID, origin: Self.origin), baseURL: URL(string: Self.origin))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.onReport = onReport
        context.coordinator.show(videoID, in: view)
        if !isActive { view.evaluateJavaScript("if (window.player && player.pauseVideo) player.pauseVideo()") }
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.configuration.userContentController.removeAllScriptMessageHandlers()
        view.loadHTMLString("", baseURL: nil)
    }

    static var origin: String { "https://\((Bundle.main.bundleIdentifier ?? "aurora.music").lowercased())" }

    static func page(videoID: String, origin: String) -> String {
        // Identifiers with other characters are refused where they arrive.
        guard YouTubeVideo.isValid(id: videoID) else { return "" }
        return """
        <!DOCTYPE html><html><head>
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html, body, #player { margin: 0; width: 100%; height: 100%; background: #000; overflow: hidden }</style>
        </head><body><div id="player"></div><script>
        var player;
        function tell(name, value) { window.webkit.messageHandlers.aurora.postMessage({ name: name, value: value }); }
        function onYouTubeIframeAPIReady() {
            player = new YT.Player('player', {
                width: '100%', height: '100%', videoId: '\(videoID)',
                playerVars: { playsinline: 1, autoplay: 1, rel: 0, origin: '\(origin)', widget_referrer: '\(origin)' },
                events: {
                    onReady: function () { tell('ready', 0); },
                    onStateChange: function (event) { tell('state', event.data); },
                    onError: function (event) { tell('error', event.data); }
                }
            });
        }
        </script><script src="https://www.youtube.com/iframe_api" onerror="tell('error', 0)"></script></body></html>
        """
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var onReport: @MainActor (YouTubeQueue.Report) -> Void
        private var shownID: String
        private var wantedID: String
        private var isReady = false

        init(videoID: String, onReport: @escaping @MainActor (YouTubeQueue.Report) -> Void) {
            shownID = videoID
            wantedID = videoID
            self.onReport = onReport
        }

        func show(_ id: String, in view: WKWebView) {
            wantedID = id
            guard isReady, shownID != id, YouTubeVideo.isValid(id: id) else { return }
            shownID = id
            view.evaluateJavaScript("player.loadVideoById('\(id)')")
        }

        fileprivate func receive(_ report: YouTubeQueue.Report, from view: WKWebView?) {
            if report == .ready {
                isReady = true
                // Another video was chosen while the player was loading.
                if let view { show(wantedID, in: view) }
            }
            onReport(report)
        }

        /// Links in the player, for example YouTube's logo, leave AURORA.
        func webView(
            _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if let url = navigationAction.request.url, url.scheme == "https" { UIApplication.shared.open(url) }
            return nil
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url else { return .allow }
            if url.scheme == "https" { await UIApplication.shared.open(url) }
            return .cancel
        }
    }

    /// The web view keeps its message handlers alive, so it must not hold the coordinator itself.
    private final class Messenger: NSObject, WKScriptMessageHandler {
        weak var coordinator: Coordinator?
        init(coordinator: Coordinator) { self.coordinator = coordinator }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let name = body["name"] as? String,
                  let report = YouTubeQueue.Report(name: name, value: body["value"] as? Int ?? 0) else { return }
            coordinator?.receive(report, from: message.webView)
        }
    }
}
