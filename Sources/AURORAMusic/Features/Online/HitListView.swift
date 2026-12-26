import SwiftUI

/// Well-known songs of one country, or of the world.
struct HitListView: View {
    let list: HitList
    @Environment(OnlineBrowser.self) private var browser
    @State private var attempt = 0
    @State private var handledAttempt = 0

    var body: some View {
        List {
            VStack(spacing: 14) {
                HitListCover(list: list).frame(width: 160, height: 160)
                Text(verbatim: list.title).font(.title2.bold()).foregroundStyle(.white)
            }
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            let albums = browser.freeAlbums(of: list)
            if !albums.isEmpty {
                Section {
                    FreeAlbumShelf(albums: albums)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                } header: {
                    SectionTitle("Free to download")
                }
            }
            let new = browser.newHits(of: list)
            if !new.isEmpty {
                Section {
                    ForEach(Array(new.enumerated()), id: \.element.id) { ChartRow(place: $0.offset + 1, song: $0.element) }
                        .listRowBackground(Color.clear)
                } header: {
                    SectionTitle("New songs")
                }
            }
            Section {
                ContentRows(content: browser.hits(of: list), onRetry: { attempt += 1 }) { song, songs in
                    ChartRow(place: (songs.firstIndex(of: song) ?? 0) + 1, song: song)
                }
                NoteRow("Tap a song to hear half a minute; Whole song opens YouTube. Only the albums under “Free to download” can be saved: the authors of the other songs have not allowed it.")
            } header: {
                SectionTitle("Most popular")
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .playerBarSpace()
        .background(AuroraTheme.background)
        .navigationTitle(Text(verbatim: list.title))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) {
            let force = attempt != handledAttempt
            handledAttempt = attempt
            await browser.loadHits(of: list, force: force)
        }
    }
}

struct HitListCover: View {
    let list: HitList

    var body: some View { CoverArt(name: list.rawValue) }
}

/// A picture drawn for one of AURORA's playlists. It is dark at the bottom, where the title stands.
struct CoverArt: View {
    let name: String

    var body: some View {
        Image("Cover-\(name)")
            .resizable()
            .scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Albums side by side, each marked as downloadable.
private struct FreeAlbumShelf: View {
    let albums: [OnlineAlbum]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(albums) { album in
                    NavigationLink(value: album) {
                        VStack(alignment: .leading, spacing: 4) {
                            RemoteArtworkView(url: album.artworkURL, cornerRadius: 12, placeholderSymbol: "square.stack")
                                .frame(width: 124, height: 124)
                                .overlay(alignment: .bottomTrailing) {
                                    Image(systemName: "arrow.down.circle.fill")
                                        .font(.title2)
                                        .foregroundStyle(.white, AuroraTheme.violet)
                                        .padding(8)
                                        .accessibilityLabel("Can be downloaded")
                                }
                            Text(album.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                            Text(album.displayArtist).font(.caption).foregroundStyle(AuroraTheme.secondaryText)
                        }
                        .lineLimit(1)
                        .frame(width: 124, alignment: .leading)
                        .contentShape(Rectangle())
                        .accessibilityElement(children: .combine)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .scrollClipDisabled()
    }
}
