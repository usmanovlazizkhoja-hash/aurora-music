import SwiftUI

/// A song or station that plays when tapped.
struct OnlineTrackRow: View {
    let track: OnlineTrack
    let queue: [OnlineTrack]

    @Environment(OnlinePlayer.self) private var player

    private var isCurrent: Bool { player.current?.id == track.id }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: play) {
                HStack(spacing: 12) {
                    RemoteArtworkView(url: track.artworkURL, placeholderSymbol: track.isLive ? "radio" : "music.note")
                        .frame(width: 48, height: 48)
                        .overlay {
                            if isCurrent {
                                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.black.opacity(0.5))
                                PlayingIndicator(status: player.status)
                            }
                        }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.title)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(isCurrent ? AuroraTheme.violet : .white)
                        Text(track.artist)
                            .font(.subheadline)
                            .foregroundStyle(AuroraTheme.secondaryText)
                        if track.downloadURL != nil {
                            HStack(spacing: 4) {
                                Image(systemName: "checkmark.seal.fill")
                                Text("Free to listen and save").minimumScaleFactor(0.8)
                            }
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.green)
                        }
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    if track.duration > 0 {
                        Text(PlaybackTimeFormatter.string(from: track.duration))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(AuroraTheme.secondaryText)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if track.isLive {
                StationFavoriteButton(station: track)
            } else if track.downloadURL != nil {
                DownloadButton(tracks: [track])
            }
        }
    }

    private func play() {
        if isCurrent {
            player.toggle()
        } else {
            player.play(queue, startingAt: queue.firstIndex(of: track) ?? 0)
        }
    }
}

private struct PlayingIndicator: View {
    let status: OnlinePlayer.Status

    var body: some View {
        switch status {
        case .buffering: ProgressView().tint(.white)
        case .playing: Image(systemName: "speaker.wave.2.fill").foregroundStyle(.white)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.white)
        case .paused, .idle: Image(systemName: "pause.fill").foregroundStyle(.white)
        }
    }
}

struct StationFavoriteButton: View {
    @Environment(FavoriteStations.self) private var favorites
    let station: OnlineTrack

    private var isFavorite: Bool { favorites.contains(station) }

    var body: some View {
        Button { favorites.toggle(station) } label: {
            Image(systemName: isFavorite ? "heart.fill" : "heart")
                .foregroundStyle(isFavorite ? AuroraTheme.violet : AuroraTheme.secondaryText)
                .frame(width: 40, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isFavorite ? "Remove from favorites" : "Add to favorites")
    }
}

/// Saves songs to the library and shows how far that is.
struct DownloadButton: View {
    @Environment(DownloadManager.self) private var downloads
    let tracks: [OnlineTrack]
    @State private var message: String?

    private var states: [DownloadManager.State?] { tracks.map { downloads.states[$0.id] } }

    private var failure: String? {
        for case let .failed(message)? in states { return message }
        return nil
    }

    var body: some View {
        Group {
            if states.contains(.downloading) || states.contains(.waiting) {
                ProgressView().accessibilityLabel("Saving")
            } else if !tracks.isEmpty && states.allSatisfy({ $0 == .finished }) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(AuroraTheme.violet)
                    .accessibilityLabel("Saved to the library")
            } else {
                Button { downloads.save(tracks) } label: {
                    Image(systemName: failure == nil ? "arrow.down.circle" : "exclamationmark.arrow.circlepath")
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(failure == nil ? AuroraTheme.secondaryText : .orange)
                .accessibilityLabel("Save to the library")
            }
        }
        .font(.title3)
        .frame(width: 40, height: 44)
        .onChange(of: failure) { _, new in message = new }
        .alert("The song was not saved", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) { message = nil }
        } message: {
            Text(message ?? "")
        }
    }
}

struct OnlineAlbumRow: View {
    let album: OnlineAlbum

    var body: some View {
        HStack(spacing: 12) {
            RemoteArtworkView(url: album.artworkURL, placeholderSymbol: "square.stack")
                .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text(album.title).font(.body.weight(.semibold)).foregroundStyle(.white)
                Text(album.displayArtist).font(.subheadline).foregroundStyle(AuroraTheme.secondaryText)
            }
            .lineLimit(1)
        }
    }
}

extension OnlineAlbum {
    var displayArtist: String {
        artist == Track.unknownArtist ? String(localized: "Unknown Artist") : artist
    }
}

/// A well-known song. A tap plays Apple's excerpt; the badge and the menu lead to the whole song.
struct CatalogSongRow: View {
    let song: CatalogSong
    @Environment(OnlinePlayer.self) private var player
    @Environment(\.openURL) private var openURL

    private var isCurrent: Bool { player.current.map { $0.id == song.excerpt?.id } ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Button(action: play) {
                    HStack(spacing: 12) {
                        RemoteArtworkView(url: song.artworkURL)
                            .frame(width: 48, height: 48)
                            .overlay {
                                if isCurrent {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.black.opacity(0.5))
                                    PlayingIndicator(status: player.status)
                                }
                            }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(song.title)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(isCurrent ? AuroraTheme.violet : .white)
                            Text(song.artist).font(.subheadline).foregroundStyle(AuroraTheme.secondaryText)
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                        if song.excerpt != nil {
                            Text("0:30").font(.caption.monospacedDigit()).foregroundStyle(AuroraTheme.secondaryText)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Plays an excerpt of half a minute")
                Menu {
                    Button("Open in Apple Music", systemImage: "music.note") { openURL(song.appleMusicURL) }
                    if let url = ServiceLinks.youTube(song.searchText) {
                        Button("Find on YouTube", systemImage: "play.rectangle") { openURL(url) }
                    }
                    if let url = ServiceLinks.spotify(song.searchText) {
                        Button("Find on Spotify", systemImage: "magnifyingglass") { openURL(url) }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(AuroraTheme.secondaryText)
                        .frame(width: 32, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("More actions for \(song.title)")
            }
            if isCurrent { ExcerptCredit(link: song.appleMusicURL) }
        }
    }

    private func play() {
        guard let excerpt = song.excerpt else { openURL(song.appleMusicURL); return }
        if isCurrent { player.toggle() } else { player.play([excerpt]) }
    }
}

/// What Apple asks to show wherever its excerpt can be heard.
struct ExcerptCredit: View {
    let link: URL
    @Environment(\.openURL) private var openURL
    @Environment(\.locale) private var locale

    var body: some View {
        HStack(spacing: 14) {
            Button { openURL(link) } label: {
                Image(locale.language.languageCode == .russian ? "AppleMusicBadgeRu" : "AppleMusicBadge")
                    .resizable()
                    .scaledToFit()
                    .frame(height: 36)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Listen on Apple Music")
            Text("Excerpt provided courtesy of iTunes")
                .font(.caption)
                .foregroundStyle(AuroraTheme.secondaryText)
        }
        .padding(.vertical, 4)
    }
}

/// Looks for the same words in other services, also when Apple's catalogue has no match.
struct SearchElsewhereRow: View {
    let text: String

    var body: some View {
        HStack(spacing: 10) {
            link("Apple Music", to: ServiceLinks.appleMusic(text))
            link("YouTube", to: ServiceLinks.youTube(text))
            link("Spotify", to: ServiceLinks.spotify(text))
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func link(_ name: String, to url: URL?) -> some View {
        if let url {
            Link(destination: url) {
                caption(name)
            }
            // Without a style of its own, a tap anywhere in the row would open every link.
            .buttonStyle(.borderless)
        }
    }

    private func caption(_ name: String) -> some View {
        Text(verbatim: name)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 40)
            .padding(.horizontal, 6)
            .background(AuroraTheme.elevated, in: Capsule())
    }
}
