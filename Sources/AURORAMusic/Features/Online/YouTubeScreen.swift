import SwiftUI

/// YouTube's player with the videos that follow. Nothing covers the player.
struct YouTubeScreen: View {
    let queue: YouTubeQueue
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let video = queue.current {
                    if queue.isRefused {
                        refusal(of: video)
                    } else {
                        YouTubePlayerView(videoID: video.id, isActive: scenePhase != .background) { queue.handle($0) }
                            .aspectRatio(16 / 9, contentMode: .fit)
                            .frame(minHeight: 200)
                    }
                    controls(for: video)
                    if queue.hasFailed {
                        VStack(spacing: 10) {
                            Text("This video did not play here. Try another one from the list, or open it on YouTube.")
                                .font(.subheadline)
                                .foregroundStyle(AuroraTheme.secondaryText)
                                .multilineTextAlignment(.center)
                            openButton(for: video)
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                    }
                }
                List {
                    ForEach(queue.videos) { video in
                        YouTubeVideoRow(video: video, isCurrent: video == queue.current) { queue.show(video) }
                    }
                    .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
            .background(AuroraTheme.background)
            .navigationTitle("YouTube")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close player")
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func refusal(of video: YouTubeVideo) -> some View {
        VStack(spacing: 14) {
            Text("This video cannot be played here.").font(.headline).foregroundStyle(.white)
            openButton(for: video)
        }
        .frame(maxWidth: .infinity, minHeight: 200)
        .background(AuroraTheme.surface)
    }

    @ViewBuilder
    private func openButton(for video: YouTubeVideo) -> some View {
        if let page = video.pageURL {
            Button("Open YouTube") { openURL(page) }.buttonStyle(.borderedProminent).tint(AuroraTheme.violet)
        }
    }

    private func controls(for video: YouTubeVideo) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: video.title).font(.headline).foregroundStyle(.white).lineLimit(2)
                Text(verbatim: video.channel).font(.subheadline).foregroundStyle(AuroraTheme.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button { queue.previous() } label: { Image(systemName: "backward.fill").frame(width: 44, height: 44) }
                .disabled(!queue.canGoBack)
                .accessibilityLabel("Previous track")
            Button { queue.next() } label: { Image(systemName: "forward.fill").frame(width: 44, height: 44) }
                .disabled(!queue.canGoForward)
                .accessibilityLabel("Next track")
        }
        .tint(.white)
        .padding(16)
    }
}

struct YouTubeVideoRow: View {
    let video: YouTubeVideo
    var isCurrent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                RemoteArtworkView(url: video.artworkURL, cornerRadius: 8, placeholderSymbol: "play.rectangle")
                    .frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: video.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(isCurrent ? AuroraTheme.violet : .white)
                    Text(verbatim: video.channel).font(.subheadline).foregroundStyle(AuroraTheme.secondaryText)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if video.duration > 0 {
                    Text(verbatim: PlaybackTimeFormatter.string(from: video.duration))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(AuroraTheme.secondaryText)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

/// A song to be heard whole on YouTube.
struct WholeSong: Equatable {
    let name: String
    /// AudD's page of the song, when it was recognized by its sound.
    var page: URL?
}

extension View {
    /// Plays `queue` over the screen and silences AURORA meanwhile.
    func youTube(_ queue: Binding<YouTubeQueue?>) -> some View { modifier(YouTubeCover(queue: queue)) }

    /// Finds the video of `song` and plays it at once when YouTube is connected; otherwise opens
    /// YouTube's page. `song` is `nil` again when that is done.
    func wholeSong(_ song: Binding<WholeSong?>) -> some View { modifier(WholeSongFinder(song: song)) }
}

private struct YouTubeCover: ViewModifier {
    @Binding var queue: YouTubeQueue?
    @Environment(OnlinePlayer.self) private var onlinePlayer
    @Environment(PlayerController.self) private var player

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: $queue) { YouTubeScreen(queue: $0) }
            .onChange(of: queue?.id) { _, id in
                guard id != nil else { return }
                onlinePlayer.pause()
                player.pause()
            }
    }
}

private struct WholeSongFinder: ViewModifier {
    @Binding var song: WholeSong?
    @Environment(YouTubeAccount.self) private var account
    @State private var queue: YouTubeQueue?
    @State private var page: WebPage?

    func body(content: Content) -> some View {
        content
            .youTube($queue)
            .webPage($page)
            .task(id: song) {
                guard let song else { return }
                // Without an answer, YouTube's own page still finds the song.
                let videos = account.isConnected ? (try? await account.videos(for: song.name)) ?? [] : []
                guard !Task.isCancelled else { return }
                if videos.isEmpty {
                    page = song.page.flatMap(ServiceLinks.youTubeVideo).map(WebPage.init) ?? .youTube(song.name)
                } else {
                    queue = YouTubeQueue(videos: videos)
                }
                self.song = nil
            }
    }
}
