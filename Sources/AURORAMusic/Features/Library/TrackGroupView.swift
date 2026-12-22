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
                Label("Play", systemImage: "play.fill").frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            Button {
                let queue = items().shuffled()
                Task { await player.playQueue(queue) }
            } label: {
                Label("Shuffle", systemImage: "shuffle").frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.bordered)
        }
        .font(.subheadline.weight(.semibold))
        .tint(AuroraTheme.violet)
    }
}
