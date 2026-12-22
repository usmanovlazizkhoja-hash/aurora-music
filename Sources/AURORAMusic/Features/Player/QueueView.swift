import SwiftUI

/// The playback queue: tap to jump, swipe to remove, drag to reorder.
struct QueueView: View {
    @Environment(PlayerController.self) private var player
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    ForEach(Array(player.queue.enumerated()), id: \.element.id) { index, item in
                        row(item, at: index)
                            .deleteDisabled(item.id == player.currentTrack?.id)
                    }
                    .onDelete { player.removeFromQueue(at: $0) }
                    .onMove { player.moveQueueItem(from: $0, to: $1) }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .onAppear {
                    if let id = player.currentTrack?.id { proxy.scrollTo(id, anchor: .top) }
                }
            }
            .background(AuroraTheme.background)
            .navigationTitle("Queue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .tint(AuroraTheme.violet)
        .playbackErrorAlert()
    }

    private func row(_ item: PlayableTrack, at index: Int) -> some View {
        let isCurrent = item.id == player.currentTrack?.id
        return Button {
            Task { await player.playQueueItem(at: index) }
        } label: {
            HStack(spacing: 12) {
                ArtworkView(url: item.artworkURL, cornerRadius: 8)
                    .frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isCurrent ? AuroraTheme.violet : .white)
                    Text(item.artist).font(.caption).foregroundStyle(AuroraTheme.secondaryText)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if isCurrent {
                    Image(systemName: "waveform")
                        .foregroundStyle(AuroraTheme.violet)
                        .accessibilityLabel("Now playing")
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
    }
}
