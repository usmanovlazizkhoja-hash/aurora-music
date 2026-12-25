import SwiftData
import SwiftUI

struct TrackRow: View {
    let track: Track
    /// The tracks that Next and Previous move through when playback starts from this row.
    var playbackQueue: [Track]? = nil
    /// Shown in the row's menu when set. The caller confirms and performs the deletion.
    var onDelete: (() -> Void)? = nil

    @Environment(PlayerController.self) private var player
    @Environment(\.libraryStore) private var libraryStore
    @Environment(\.modelContext) private var modelContext
    @State private var isAddingToPlaylist = false
    @State private var isEditing = false

    private var isCurrent: Bool { player.currentTrack?.id == track.id }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: play) {
                HStack(spacing: 12) {
                    ArtworkView(url: libraryStore.artworkURL(for: track))
                        .frame(width: 48, height: 48)
                        .overlay {
                            if isCurrent {
                                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.black.opacity(0.5))
                                Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "pause.fill")
                                    .foregroundStyle(.white)
                            }
                        }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.title)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(isCurrent ? AuroraTheme.violet : .white)
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            if track.isFavorite {
                                Image(systemName: "heart.fill")
                                    .font(.caption2)
                                    .foregroundStyle(AuroraTheme.violet)
                                    .accessibilityLabel("Favorite")
                            }
                            Text(track.displayArtist)
                                .font(.subheadline)
                                .foregroundStyle(AuroraTheme.secondaryText)
                                .lineLimit(1)
                        }
                    }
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

            Menu {
                actions
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(AuroraTheme.secondaryText)
                    .frame(width: 32, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("More actions for \(track.title)")
        }
        .contextMenu { actions }
        .sheet(isPresented: $isEditing) { ProSheet { TrackEditorView(track: track) } }
        .sheet(isPresented: $isAddingToPlaylist) {
            AddToPlaylistSheet(track: track)
                .presentationDetents([.medium, .large])
        }
    }

    @ViewBuilder
    private var actions: some View {
        Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
            let item = libraryStore.playable(track)
            Task { await player.playNext(item) }
        }
        Button("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward") {
            let item = libraryStore.playable(track)
            Task { await player.addToQueue(item) }
        }
        Button("Add to Playlist…", systemImage: "music.note.list") { isAddingToPlaylist = true }
        Button(
            track.isFavorite ? "Remove from Favorites" : "Add to Favorites",
            systemImage: track.isFavorite ? "heart.slash" : "heart"
        ) {
            track.toggleFavorite(in: modelContext)
        }
        Button("Edit song…", systemImage: "pencil") { isEditing = true }
        if let page = URL(secure: track.sourcePage) {
            Link(destination: page) { Label("Open the source page", systemImage: "globe") }
        }
        if let license = track.license, let address = LicenseLabel.address(license) {
            Link(destination: address) {
                Label("License: \(LicenseLabel.name(license))", systemImage: "c.circle")
            }
        }
        if let onDelete {
            Divider()
            Button("Delete from Library", systemImage: "trash", role: .destructive, action: onDelete)
        }
    }

    private func play() {
        // Snapshot the SwiftData records here; the playback layer never sees `Track`.
        let source = playbackQueue ?? [track]
        let items = source.map(libraryStore.playable)
        let selectedIndex = source.firstIndex { $0.id == track.id } ?? 0
        Task { await player.playQueue(items, startingAt: selectedIndex) }
    }
}

extension Track {
    /// Reverts the change if it cannot be saved, so the heart always shows the stored state.
    @MainActor
    func toggleFavorite(in context: ModelContext) {
        isFavorite.toggle()
        do {
            try context.save()
        } catch {
            isFavorite.toggle()
            AppLog.library.error("Could not save favorite: \(error.localizedDescription, privacy: .public)")
        }
    }
}
