import SwiftUI

/// The full-screen player for songs and stations from the internet.
struct OnlineNowPlayingView: View {
    @Environment(OnlinePlayer.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var scrubPosition: TimeInterval?

    var body: some View {
        NavigationStack {
            ViewThatFits(in: .vertical) {
                content
                ScrollView { content }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AuroraTheme.background)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "chevron.down") }
                        .accessibilityLabel("Close player")
                }
                ToolbarItem(placement: .topBarTrailing) { SleepTimerMenu() }
            }
        }
        .tint(.white)
        .onChange(of: player.current == nil) { _, isEmpty in
            if isEmpty { dismiss() }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let track = player.current {
            VStack(spacing: 24) {
                RemoteArtworkView(url: track.artworkURL, cornerRadius: 20, placeholderSymbol: track.isLive ? "radio" : "waveform")
                    .frame(minHeight: 120, idealHeight: 120, maxHeight: 420)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.title).font(.title2.bold()).lineLimit(2)
                        Text(player.announcement ?? track.artist)
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                    if track.isLive {
                        StationFavoriteButton(station: track)
                    } else if track.downloadURL != nil {
                        DownloadButton(tracks: [track])
                    }
                }
                if player.status == .failed {
                    Text("Could not play this. Check the internet connection and press play again.")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                }
                if track.isLive {
                    Label("Live", systemImage: "dot.radiowaves.left.and.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AuroraTheme.violet)
                } else {
                    scrubber
                }
                transport
                SourceCredit(track: track).frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 28)
            .padding(.vertical, 16)
            .frame(maxWidth: 560)
        }
    }

    private var scrubber: some View {
        let position = scrubPosition ?? player.currentTime
        return VStack(spacing: 4) {
            Slider(
                value: Binding(get: { position }, set: { scrubPosition = $0 }),
                in: 0...max(player.duration, 0.01),
                onEditingChanged: { editing in
                    if !editing, let target = scrubPosition {
                        player.seek(to: target)
                        scrubPosition = nil
                    }
                }
            )
            .disabled(player.duration <= 0)
            .accessibilityLabel("Playback position")
            .accessibilityValue(PlaybackTimeFormatter.string(from: position))
            HStack {
                Text(PlaybackTimeFormatter.string(from: position))
                Spacer()
                Text("-" + PlaybackTimeFormatter.string(from: max(player.duration - position, 0)))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white.opacity(0.7))
        }
    }

    private var transport: some View {
        HStack(spacing: 40) {
            Button { player.previous() } label: {
                Image(systemName: "backward.fill").font(.title).frame(width: 52, height: 52)
            }
            .accessibilityLabel("Previous track")
            Button { player.toggle() } label: {
                Group {
                    if player.status == .buffering {
                        ProgressView().tint(.black)
                    } else {
                        Image(systemName: player.isActive ? "pause.fill" : "play.fill").font(.system(size: 30))
                    }
                }
                .foregroundStyle(.black)
                .frame(width: 74, height: 74)
                .background(.white, in: Circle())
            }
            .accessibilityLabel(player.isActive ? "Pause" : "Play")
            Button { player.next() } label: {
                Image(systemName: "forward.fill").font(.title).frame(width: 52, height: 52)
            }
            .disabled(!player.canGoForward)
            .opacity(player.canGoForward ? 1 : 0.4)
            .accessibilityLabel("Next track")
        }
        .buttonStyle(.plain)
    }
}
