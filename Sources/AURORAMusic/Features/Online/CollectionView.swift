import SwiftUI

/// AURORA's playlists side by side.
struct CollectionShelf: View {
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(HitList.ordered()) { list in
                    NavigationLink(value: list) { ShelfTile(title: list.title) { HitListCover(list: list) } }
                        .buttonStyle(.plain)
                }
                ForEach(MusicCollection.all) { collection in
                    NavigationLink(value: collection) {
                        ShelfTile(title: collection.title) { CollectionCover(collection: collection) }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .scrollClipDisabled()
    }
}

extension View {
    /// The pages that the tiles of `CollectionShelf` and the albums on them open.
    func collectionDestinations() -> some View {
        navigationDestination(for: OnlineAlbum.self) { OnlineAlbumView(album: $0) }
            .navigationDestination(for: MusicCollection.self) { CollectionView(collection: $0) }
            .navigationDestination(for: HitList.self) { HitListView(list: $0) }
    }
}

private struct ShelfTile<Cover: View>: View {
    let title: String
    @ViewBuilder let cover: () -> Cover

    var body: some View {
        cover()
            .frame(width: 124, height: 124)
            .overlay(alignment: .bottomLeading) {
                Text(verbatim: title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .multilineTextAlignment(.leading)
                    .padding(12)
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
    }
}

/// Every playlist keeps a colour of its own.
private struct CollectionCover: View {
    let collection: MusicCollection

    private var hue: Double {
        let place = MusicCollection.all.firstIndex(of: collection) ?? 0
        return (0.72 + Double(place) * 0.13).truncatingRemainder(dividingBy: 1)
    }

    var body: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(LinearGradient(
                colors: [Color(hue: hue, saturation: 0.65, brightness: 0.72), Color(hue: hue, saturation: 0.8, brightness: 0.32)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            .overlay(alignment: .topTrailing) {
                Image(systemName: collection.symbol)
                    .font(.title)
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(12)
                    .accessibilityHidden(true)
            }
    }
}

struct CollectionView: View {
    let collection: MusicCollection
    @Environment(OnlineBrowser.self) private var browser
    @Environment(OnlinePlayer.self) private var player
    @State private var content: OnlineBrowser.Content<OnlineTrack> = .loading
    @State private var albums: [OnlineAlbum] = []
    @State private var attempt = 0

    var body: some View {
        let songs = content.items
        List {
            VStack(spacing: 14) {
                CollectionCover(collection: collection).frame(width: 160, height: 160)
                Text(verbatim: collection.title).font(.title2.bold()).foregroundStyle(.white)
                if !songs.isEmpty {
                    HStack(spacing: 12) {
                        button("Play", symbol: "play.fill") { player.play(songs) }
                        button("Shuffle", symbol: "shuffle") { player.play(songs.shuffled()) }
                    }
                    DownloadBar(tracks: songs, playlist: collection.title)
                }
            }
            .frame(maxWidth: 420)
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            ContentRows(content: content, onRetry: { attempt += 1 }) { song, songs in
                OnlineTrackRow(track: song, queue: songs)
            }
            if !albums.isEmpty {
                Section {
                    ForEach(albums) { album in
                        NavigationLink(value: album) { OnlineAlbumRow(album: album) }
                    }
                    .listRowBackground(Color.clear)
                } header: {
                    SectionTitle("Albums to download")
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .playerBarSpace()
        .background(AuroraTheme.background)
        .navigationTitle(Text(verbatim: collection.title))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) { await load() }
    }

    private func load() async {
        // Returning from an album must not load the songs again.
        if case .loaded = content { return }
        content = .loading
        if let answer = await browser.songs(of: collection) { content = answer }
        albums = await browser.albums(of: collection)
    }

    private func button(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            // Not a `Label`: a list would move its icon away from the text.
            HStack(spacing: 8) {
                Image(systemName: symbol).accessibilityHidden(true)
                Text(title).lineLimit(1).minimumScaleFactor(0.8)
            }
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(AuroraTheme.elevated, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The most popular songs of the world or of one country.
struct ChartView: View {
    @Environment(OnlineBrowser.self) private var browser
    @State private var country: String?
    @State private var attempt = 0
    @State private var handledAttempt = 0

    private struct Request: Equatable { let country: String?; let attempt: Int }

    var body: some View {
        List {
            ChoiceBar(
                everything: "Whole world",
                values: OnlineBrowser.countries(),
                name: { Locale.current.localizedString(forRegionCode: $0) ?? $0 },
                selection: $country
            )
            ContentRows(content: browser.chart(of: country), onRetry: { attempt += 1 }) { song, songs in
                ChartRow(place: (songs.firstIndex(of: song) ?? 0) + 1, song: song)
            }
            NoteRow("The best-selling songs of the iTunes Store. The world list joins the lists of large countries. Tap a song to hear half a minute; Whole song opens YouTube. These songs cannot be downloaded.")
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .playerBarSpace()
        .background(AuroraTheme.background)
        .navigationTitle("Popular")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: Request(country: country, attempt: attempt)) {
            let force = attempt != handledAttempt
            handledAttempt = attempt
            await browser.loadChart(of: country, force: force)
        }
    }
}

struct ChartRow: View {
    let place: Int
    let song: CatalogSong

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(verbatim: "\(place)")
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(place <= 3 ? AuroraTheme.violet : AuroraTheme.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 26, height: 48)
            CatalogSongRow(song: song)
        }
    }
}
