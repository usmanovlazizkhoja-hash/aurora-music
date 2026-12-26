import SwiftData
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
            } else {
                DownloadButton(track: track)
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

/// Downloads a song to the library and shows how far that is, or says why it cannot be downloaded.
struct DownloadButton: View {
    @Environment(DownloadManager.self) private var downloads
    let track: OnlineTrack
    @State private var notice: String?

    private var state: DownloadManager.State? { downloads.states[track.id] }

    var body: some View {
        Button(action: act) {
            icon
                .font(.title2)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onChange(of: state) { _, new in
            if case let .failed(reason)? = new { notice = reason }
        }
        .alert(
            track.downloadURL == nil ? "Only for listening" : "The song was not downloaded",
            isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })
        ) {
            Button("OK", role: .cancel) { notice = nil }
        } message: {
            Text(notice ?? "")
        }
    }

    @ViewBuilder
    private var icon: some View {
        if track.downloadURL == nil {
            Image(systemName: "lock")
                .font(.callout)
                .foregroundStyle(AuroraTheme.secondaryText)
                .accessibilityLabel("Only for listening")
        } else {
            switch state {
            case .waiting, .downloading:
                DownloadRing(share: state?.share ?? 0)
                    .frame(width: 24, height: 24)
                    .accessibilityLabel("Downloading")
                    .accessibilityValue(Text(state?.share ?? 0, format: .percent.precision(.fractionLength(0))))
            case .finished:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityLabel("Downloaded")
            case .failed:
                Image(systemName: "exclamationmark.arrow.circlepath")
                    .foregroundStyle(.orange)
                    .accessibilityLabel("Download again")
            case nil:
                Image(systemName: "arrow.down.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, AuroraTheme.violet)
                    .accessibilityLabel("Download")
            }
        }
    }

    private func act() {
        guard track.downloadURL != nil else {
            notice = String(localized: "The author allows this song to be played here but not downloaded. Songs with an arrow can be downloaded.")
            return
        }
        // Tapping a downloaded song again does nothing, unless it was deleted meanwhile.
        downloads.save([track])
    }
}

private struct DownloadRing: View {
    let share: Double

    var body: some View {
        Circle()
            .stroke(AuroraTheme.violet.opacity(0.3), lineWidth: 3)
            .overlay {
                Circle()
                    // A small piece from the start shows that something is happening.
                    .trim(from: 0, to: max(share, 0.04))
                    .stroke(AuroraTheme.violet, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.2), value: share)
            }
    }
}

extension DownloadManager.State {
    /// The loaded share of a song that is on its way.
    var share: Double {
        switch self {
        case let .downloading(share): share
        case .finished: 1
        case .waiting, .failed: 0
        }
    }
}

/// The wide download button of the player and of an album: it says in words what happens.
struct DownloadBar: View {
    @Environment(DownloadManager.self) private var downloads
    let tracks: [OnlineTrack]
    /// The downloaded songs also become a playlist of this name in the library.
    var playlist: String? = nil
    @Query private var playlists: [Playlist]
    @State private var isConfirming = false

    private var lacksPlaylist: Bool { playlist.map { name in !playlists.contains { $0.name == name } } ?? false }

    private var savable: [OnlineTrack] { tracks.filter { $0.downloadURL != nil } }
    private var states: [DownloadManager.State?] { savable.map { downloads.states[$0.id] } }
    private var isRunning: Bool {
        states.contains { state in
            switch state {
            case .waiting, .downloading: true
            case .finished, .failed, nil: false
            }
        }
    }
    private var failure: String? {
        for case let .failed(reason)? in states { return reason }
        return nil
    }

    /// Not yet downloaded songs.
    private var missing: [OnlineTrack] { savable.filter { downloads.states[$0.id] != .finished } }
    /// At 320 kbit/s, the most these services send as MP3.
    private var size: String {
        Int64(missing.reduce(0) { $0 + $1.duration } * 40_000).formatted(.byteCount(style: .file))
    }

    var body: some View {
        if savable.isEmpty {
            Label(
                tracks.first?.isExcerpt == true
                    ? "An excerpt. The whole song is in Apple Music."
                    : "The author allows only listening",
                systemImage: "lock"
            )
            .font(.subheadline)
            .foregroundStyle(.white.opacity(0.7))
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if isRunning {
            let share = states.reduce(0) { $0 + ($1?.share ?? 0) } / Double(states.count)
            bar(Text("Downloading \(Text(share, format: .percent.precision(.fractionLength(0))))"), symbol: "arrow.down")
                .overlay(alignment: .trailing) {
                    if states.contains(.waiting) {
                        Button { downloads.cancelWaiting(savable) } label: {
                            Image(systemName: "xmark").frame(width: 48, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Stop downloading")
                    }
                }
                .background(alignment: .leading) {
                    GeometryReader { space in
                        AuroraTheme.violet.opacity(0.7).frame(width: space.size.width * share)
                    }
                }
                .background(.white.opacity(0.15))
                .clipShape(Capsule())
        } else if states.allSatisfy({ $0 == .finished }) && !lacksPlaylist {
            bar(Text("Downloaded, plays without internet"), symbol: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .background(.green.opacity(0.15), in: Capsule())
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Button { if missing.count > 5 { isConfirming = true } else { save() } } label: {
                    bar(
                        failure != nil ? Text("Download again")
                            : playlist != nil ? Text("Download as a playlist")
                            : tracks.count > 1 ? Text("Download all songs") : Text("Download to iPhone"),
                        symbol: "arrow.down.circle.fill"
                    )
                    .foregroundStyle(.white)
                    .background(AuroraTheme.violet, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .confirmationDialog("Download \(missing.count) songs?", isPresented: $isConfirming, titleVisibility: .visible) {
                    Button("Download") { save() }
                } message: {
                    Text("Up to \(size). You can lock the iPhone meanwhile.")
                }
                if let failure { Text(failure).font(.footnote).foregroundStyle(.orange) }
            }
        }
    }

    private func save() { downloads.save(savable, asPlaylist: playlist) }

    /// Not a `Label`: a list would colour its icon and move it away from the text.
    private func bar(_ title: Text, symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).accessibilityHidden(true)
            title
        }
            .font(.subheadline.weight(.semibold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 44)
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
            Spacer(minLength: 0)
            Image(systemName: album.allowsSaving ? "arrow.down.circle" : "lock")
                .foregroundStyle(album.allowsSaving ? AuroraTheme.violet : AuroraTheme.secondaryText)
                .accessibilityLabel(album.allowsSaving ? "Can be downloaded" : "Only for listening")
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

    @State private var page: WebPage?

    private var isCurrent: Bool { player.current.map { $0.id == song.excerpt?.id } ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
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
                                .lineLimit(2)
                            Text(song.artist)
                                .font(.subheadline)
                                .foregroundStyle(AuroraTheme.secondaryText)
                                .lineLimit(1)
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Plays an excerpt of half a minute")
                WholeSongButton(song: song.searchText)
                Menu {
                    Button("Open in Apple Music", systemImage: "music.note") { openURL(song.appleMusicURL) }
                    Button("Find on YouTube", systemImage: "play.rectangle") { page = .youTube(song.searchText) }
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
        .webPage($page)
    }

    private func play() {
        guard let excerpt = song.excerpt else { openURL(song.appleMusicURL); return }
        if isCurrent { player.toggle() } else { player.play([excerpt]) }
    }
}

/// Opens YouTube with the song. Used for songs that AURORA may neither play whole nor download.
struct WholeSongButton: View {
    let song: String
    @State private var page: WebPage?

    var body: some View {
        Button { page = .youTube(song) } label: {
            HStack(spacing: 5) {
                Image(systemName: "play.rectangle.fill").accessibilityHidden(true)
                Text("Whole song")
            }
            .font(.footnote.weight(.semibold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .frame(minHeight: 32)
            .background(AuroraTheme.elevated, in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens YouTube inside AURORA")
        .webPage($page)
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
    @State private var page: WebPage?

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                inside("YouTube", ServiceLinks.youTube(text))
                inside("SoundCloud", ServiceLinks.soundCloud(text))
                link("Spotify", to: ServiceLinks.spotify(text))
                link("Apple Music", to: ServiceLinks.appleMusic(text))
                link("Yandex Music", to: ServiceLinks.yandexMusic(text))
                link("Deezer", to: ServiceLinks.deezer(text))
            }
        }
        .scrollIndicators(.hidden)
        .accessibilityElement(children: .contain)
        .webPage($page)
    }

    /// Plays without an account, so it opens inside AURORA. The others work best in their own apps.
    private func inside(_ name: String, _ url: URL?) -> some View {
        Button { page = url.map(WebPage.init) } label: { caption(name) }
            .buttonStyle(.borderless)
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
            .fixedSize()
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(minHeight: 40)
            .background(AuroraTheme.elevated, in: Capsule())
    }
}
