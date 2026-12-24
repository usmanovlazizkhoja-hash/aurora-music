import SwiftUI

/// A recognized song as the recognition service names it.
struct HeardSongName: Equatable {
    let title: String
    /// Empty when only one name is known.
    let artist: String

    init(_ text: String) {
        let parts = text.components(separatedBy: " – ")
        title = parts.count > 1 ? parts.dropLast().joined(separator: " – ") : text
        artist = parts.count > 1 ? parts[parts.count - 1] : ""
    }

    var searchText: String { artist.isEmpty ? title : "\(artist) \(title)" }

    /// The same recording in Apple's catalogue, for its picture and excerpt.
    func match(in catalog: [CatalogSong]) -> CatalogSong? {
        guard !artist.isEmpty else { return nil }
        return catalog.first {
            OnlineBrowser.contains(query: title, in: $0.title) && OnlineBrowser.contains(query: artist, in: $0.artist)
        }
    }
}

/// The answer of the search by sound: the song and a button to hear it, whether or not a
/// catalogue has it.
struct HeardSongCard: View {
    let name: HeardSongName
    let catalog: [CatalogSong]
    /// AudD's page of the song.
    let songPage: URL?
    @Environment(YouTubeAccount.self) private var youTube
    @State private var wanted: WholeSong?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                RemoteArtworkView(url: name.match(in: catalog)?.artworkURL)
                    .frame(width: 72, height: 72)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Recognized").font(.caption.weight(.semibold)).foregroundStyle(AuroraTheme.violet)
                    Text(verbatim: name.title).font(.title3.bold()).foregroundStyle(.white).lineLimit(3)
                    if !name.artist.isEmpty {
                        Text(verbatim: name.artist)
                            .font(.subheadline)
                            .foregroundStyle(AuroraTheme.secondaryText)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
            Button { wanted = WholeSong(name: name.searchText, page: songPage) } label: {
                HStack(spacing: 8) {
                    if wanted != nil && youTube.isConnected {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "play.fill").accessibilityHidden(true)
                    }
                    Text("Listen to the whole song")
                }
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(AuroraTheme.violet, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens YouTube inside AURORA")
            Text("Or listen here:").font(.footnote).foregroundStyle(AuroraTheme.secondaryText)
            SearchElsewhereRow(text: name.searchText)
        }
        .padding(16)
        .background(AuroraTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .wholeSong($wanted)
    }
}
