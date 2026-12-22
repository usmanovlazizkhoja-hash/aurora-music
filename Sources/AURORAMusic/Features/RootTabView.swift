import SwiftUI

struct RootTabView: View {
    @Environment(PlayerController.self) private var player
    @Environment(\.scenePhase) private var scenePhase
    @State private var isPlayerPresented = false

    var body: some View {
        TabView {
            withMiniPlayer(HomeView())
                .tabItem { Label("Home", systemImage: "sparkles") }
            withMiniPlayer(LibraryView())
                .tabItem { Label("Library", systemImage: "square.stack") }
            withMiniPlayer(PlaylistsView())
                .tabItem { Label("Playlists", systemImage: "music.note.list") }
            withMiniPlayer(SettingsView())
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .tint(AuroraTheme.violet)
        .sheet(isPresented: $isPlayerPresented) {
            NowPlayingView()
                .presentationDragIndicator(.visible)
        }
        .onChange(of: scenePhase) { _, phase in
            player.setSceneActive(phase == .active)
        }
        // Playback can be started from any tab, so playback errors are presented here.
        .playbackErrorAlert(isActive: !isPlayerPresented)
    }

    /// The bar is attached to each tab's content, not to the `TabView`: an inset on the
    /// `TabView` itself is laid out over the tab bar and hides it.
    private func withMiniPlayer(_ content: some View) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            if player.currentTrack != nil {
                MiniPlayerBar { isPlayerPresented = true }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
            }
        }
    }
}

private struct MiniPlayerBar: View {
    @Environment(PlayerController.self) private var player
    let onOpen: () -> Void

    private var progress: Double {
        player.duration > 0 ? min(max(player.currentTime / player.duration, 0), 1) : 0
    }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onOpen) {
                HStack(spacing: 12) {
                    ArtworkView(url: player.currentTrack?.artworkURL, cornerRadius: 8)
                        .frame(width: 42, height: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(player.currentTrack?.title ?? "")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        Text(player.currentTrack?.artist ?? "")
                            .font(.caption)
                            .foregroundStyle(AuroraTheme.secondaryText)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .accessibilityHint("Opens the player")
            Button { Task { await player.togglePlayPause() } } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
                    .frame(width: 44, height: 44)
            }
            .disabled(player.status == .loading)
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            Button { Task { await player.next() } } label: {
                Image(systemName: "forward.fill")
                    .frame(width: 40, height: 44)
            }
            .accessibilityLabel("Next track")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottomLeading) {
            Rectangle()
                .fill(AuroraTheme.violet)
                .frame(height: 2)
                .scaleEffect(x: progress, anchor: .leading)
                .padding(.horizontal, 14)
                .accessibilityHidden(true)
        }
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
    }
}
