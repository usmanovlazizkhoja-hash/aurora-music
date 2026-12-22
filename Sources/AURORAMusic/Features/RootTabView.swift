import SwiftUI

struct RootTabView: View {
    @Environment(PlayerController.self) private var player
    @Environment(\.scenePhase) private var scenePhase
    @Environment(OnlinePlayer.self) private var onlinePlayer
    @Environment(SongRecognition.self) private var recognition
    @State private var isPlayerPresented = false
    @State private var isOnlinePlayerPresented = false
    @State private var tab = Tab.home
    @State private var requestedSearch: SearchWay?

    private enum Tab: Hashable {
        case home, online, library, playlists, settings
    }

    var body: some View {
        TabView(selection: $tab) {
            withMiniPlayer(HomeView { way in
                requestedSearch = way
                tab = .online
            })
                .tabItem { Label("Home", systemImage: "sparkles") }
                .tag(Tab.home)
            withMiniPlayer(OnlineView(requestedSearch: $requestedSearch))
                .tabItem { Label("Online", systemImage: "globe") }
                .tag(Tab.online)
            withMiniPlayer(LibraryView())
                .tabItem { Label("Library", systemImage: "square.stack") }
                .tag(Tab.library)
            withMiniPlayer(PlaylistsView())
                .tabItem { Label("Playlists", systemImage: "music.note.list") }
                .tag(Tab.playlists)
            withMiniPlayer(SettingsView())
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(Tab.settings)
        }
        .tint(AuroraTheme.violet)
        .sheet(isPresented: $isPlayerPresented) {
            NowPlayingView()
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $isOnlinePlayerPresented) {
            OnlineNowPlayingView()
                .presentationDragIndicator(.visible)
        }
        .onOpenURL { url in
            if recognition.handle(url) {
                isPlayerPresented = false
                isOnlinePlayerPresented = false
                tab = .online
            }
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
            if onlinePlayer.current != nil, !onlinePlayer.isClosed {
                OnlineMiniPlayerBar(onOpen: { isOnlinePlayerPresented = true }, onClose: closePlayers)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
            } else if player.currentTrack != nil, !player.isClosed {
                MiniPlayerBar(onOpen: { isPlayerPresented = true }, onClose: closePlayers)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
            }
        }
    }

    /// Both, so that closing one bar does not reveal the other.
    private func closePlayers() {
        withAnimation(.easeOut(duration: 0.2)) {
            onlinePlayer.close()
            player.close()
        }
    }
}

/// At the edge opposite to the playback buttons, and separate from the area that opens the player.
private struct ClosePlayerButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.footnote.weight(.bold))
                .foregroundStyle(AuroraTheme.secondaryText)
                .frame(width: 40, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Close player")
    }
}

private struct MiniPlayerBar: View {
    @Environment(PlayerController.self) private var player
    let onOpen: () -> Void
    let onClose: () -> Void

    private var progress: Double {
        player.duration > 0 ? min(max(player.currentTime / player.duration, 0), 1) : 0
    }

    var body: some View {
        HStack(spacing: 8) {
            ClosePlayerButton(action: onClose)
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
        .padding(.leading, 2)
        .padding(.trailing, 10)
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

private struct OnlineMiniPlayerBar: View {
    @Environment(OnlinePlayer.self) private var player
    let onOpen: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ClosePlayerButton(action: onClose)
            Button(action: onOpen) {
                HStack(spacing: 12) {
                    RemoteArtworkView(url: player.current?.artworkURL, cornerRadius: 8, placeholderSymbol: "globe")
                        .frame(width: 42, height: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(player.current?.title ?? "")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        Group {
                            if player.status == .failed {
                                Text("No connection to the source")
                            } else {
                                Text(player.announcement ?? player.current?.artist ?? "")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(AuroraTheme.secondaryText)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .accessibilityHint("Opens the player")
            Button { player.toggle() } label: {
                Group {
                    if player.status == .buffering {
                        ProgressView()
                    } else {
                        Image(systemName: player.isActive ? "pause.fill" : "play.fill").font(.title3)
                    }
                }
                .frame(width: 44, height: 44)
            }
            .accessibilityLabel(player.isActive ? "Pause" : "Play")
            if player.canGoForward {
                Button { player.next() } label: {
                    Image(systemName: "forward.fill").frame(width: 40, height: 44)
                }
                .accessibilityLabel("Next track")
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .padding(.leading, 2)
        .padding(.trailing, 10)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
    }
}
