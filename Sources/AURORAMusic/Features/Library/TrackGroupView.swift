import SwiftUI

/// The tracks of one album or artist.
struct TrackGroupView: View {
    let group: TrackGroup

    @Environment(\.libraryStore) private var libraryStore

    private var artworkURL: URL? {
        group.tracks.lazy.compactMap { libraryStore.artworkURL(for: $0) }.first
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: 14) {
                    ArtworkView(url: artworkURL, cornerRadius: 18)
                        .frame(maxWidth: 230)
                        .shadow(color: .black.opacity(0.4), radius: 18, y: 10)
                    VStack(spacing: 4) {
                        Text(group.title).font(.title2.bold()).multilineTextAlignment(.center)
                        Text(group.subtitle).foregroundStyle(AuroraTheme.secondaryText)
                    }
                    PlayShuffleButtons { group.tracks.map(libraryStore.playable) }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            Section {
                ForEach(group.tracks) { track in
                    TrackRow(track: track, playbackQueue: group.tracks)
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .playerBarSpace()
        .background(AuroraTheme.background)
        .navigationTitle(group.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Plays a collection in order or shuffled.
struct PlayShuffleButtons: View {
    @Environment(PlayerController.self) private var player
    let items: () -> [PlayableTrack]

    var body: some View {
        HStack(spacing: 12) {
            Button {
                let queue = items()
                Task { await player.playQueue(queue) }
            } label: {
                title("Play", symbol: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            Button {
                let queue = items().shuffled()
                Task { await player.playQueue(queue) }
            } label: {
                title("Shuffle", symbol: "shuffle")
            }
            .buttonStyle(.bordered)
        }
        .font(.subheadline.weight(.semibold))
        .tint(AuroraTheme.violet)
    }

    /// Not a `Label`: inside a list its icon takes the list's tint and becomes invisible
    /// on the button of the same colour.
    private func title(_ text: LocalizedStringKey, symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).accessibilityHidden(true)
            Text(text)
        }
        .frame(maxWidth: .infinity, minHeight: 32)
    }
}
