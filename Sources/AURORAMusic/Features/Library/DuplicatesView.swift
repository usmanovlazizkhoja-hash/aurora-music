import SwiftData
import SwiftUI

/// Songs that are in the library more than once. The user chooses which copy stays.
struct DuplicatesView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.libraryStore) private var libraryStore
    @Environment(\.dismiss) private var dismiss
    @Environment(PlayerController.self) private var player
    @Query private var tracks: [Track]
    /// The copy to keep, by group. The first one if nothing is chosen.
    @State private var choices: [UUID: UUID] = [:]
    @State private var groupToMerge: DuplicateFinder.Group?
    @State private var problem: String?

    var body: some View {
        let groups = DuplicateFinder.groups(in: tracks)
        NavigationStack {
            List {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.tracks) { track in
                            Button { choices[group.id] = track.id } label: { row(track, isKept: kept(in: group).id == track.id) }
                        }
                        Button("Keep the marked copy, delete the rest", role: .destructive) { groupToMerge = group }
                    }
                    .listRowBackground(AuroraTheme.surface)
                }
            }
            .overlay {
                if groups.isEmpty { ContentUnavailableView("No duplicates", systemImage: "checkmark.circle", description: Text("Every song is here only once.")) }
            }
            .scrollContentBackground(.hidden)
            .background(AuroraTheme.background)
            .navigationTitle("Duplicates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog(
                "Delete the other copies?",
                isPresented: Binding(get: { groupToMerge != nil }, set: { if !$0 { groupToMerge = nil } }),
                titleVisibility: .visible, presenting: groupToMerge
            ) { group in
                Button("Delete", role: .destructive) { merge(group) }
            } message: { _ in
                Text("Playlists and favorites will use the copy that stays.")
            }
            .alert("Delete failed", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) { problem = nil }
            } message: {
                Text(problem ?? "")
            }
        }
    }

    private func kept(in group: DuplicateFinder.Group) -> Track {
        group.tracks.first { $0.id == choices[group.id] } ?? group.tracks[0]
    }

    private func row(_ track: Track, isKept: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: isKept ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(isKept ? AuroraTheme.violet : AuroraTheme.secondaryText)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: track.title).foregroundStyle(.white).lineLimit(1)
                Text(verbatim: details(of: track)).font(.caption).foregroundStyle(AuroraTheme.secondaryText).lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isKept ? .isSelected : [])
    }

    private func details(of track: Track) -> String {
        let url = libraryStore.url(for: track)
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0).formatted(.byteCount(style: .file)) }
        return [track.displayArtist, url.pathExtension.uppercased(), size, PlaybackTimeFormatter.string(from: track.duration)]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func merge(_ group: DuplicateFinder.Group) {
        let kept = kept(in: group)
        let removed = group.tracks.map(\.id).filter { $0 != kept.id }
        let copies = group.tracks
        // Release the references first: deleted models must not be read by the dialog.
        groupToMerge = nil
        choices[group.id] = nil
        do {
            try libraryStore.merge(copies, into: kept, context: modelContext)
        } catch {
            problem = error.localizedDescription
        }
        Task { for id in removed where !tracks.contains(where: { $0.id == id }) { await player.removeDeletedTrack(id: id) } }
    }
}
