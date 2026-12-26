import SwiftUI
import SwiftData

struct PlaylistsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.libraryStore) private var libraryStore
    @Query(sort: \Playlist.createdAt, order: .reverse) private var playlists: [Playlist]
    @State private var isCreating = false
    @State private var playlistName = ""
    @State private var creationError: String?
    @State private var playlistToRename: Playlist?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    CollectionShelf()
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                } header: {
                    SectionTitle("AURORA playlists")
                }
                Section {
                    if playlists.isEmpty {
                        ContentUnavailableView {
                            Label("Your playlists", systemImage: "music.note.list")
                        } description: {
                            Text("Create playlists to organise your offline music.")
                        } actions: {
                            Button("Create playlist", systemImage: "plus") { isCreating = true }
                                .buttonStyle(.borderedProminent)
                                .tint(AuroraTheme.violet)
                        }
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(playlists) { playlist in
                            NavigationLink {
                                PlaylistDetailView(playlist: playlist)
                            } label: {
                                HStack(spacing: 13) {
                                    ArtworkView(
                                        url: playlist.orderedTracks.lazy.compactMap { libraryStore.artworkURL(for: $0) }.first,
                                        cornerRadius: 11,
                                        placeholderSymbol: "music.note.list"
                                    )
                                    .frame(width: 56, height: 56)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(playlist.name).font(.headline).foregroundStyle(.primary)
                                        Text("\(playlist.tracks.count) songs").font(.caption).foregroundStyle(AuroraTheme.secondaryText)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                            .listRowBackground(AuroraTheme.surface)
                            .swipeActions {
                                Button("Delete", systemImage: "trash", role: .destructive) { deletePlaylist(playlist) }
                            }
                            .contextMenu {
                                Button("Rename", systemImage: "pencil") { playlistToRename = playlist }
                                Button("Delete", systemImage: "trash", role: .destructive) { deletePlaylist(playlist) }
                            }
                        }
                    }
                } header: {
                    if !playlists.isEmpty { SectionTitle("Your playlists") }
                }
            }
            .scrollContentBackground(.hidden)
            .playerBarSpace()
            .collectionDestinations()
            .background(AuroraTheme.background)
            .navigationTitle("Playlists")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { isCreating = true } label: { Image(systemName: "plus.circle.fill").font(.title2) }
                        .accessibilityLabel("Create playlist")
                }
            }
            .alert("New playlist", isPresented: $isCreating) {
                TextField("Playlist name", text: $playlistName)
                Button("Create") { createPlaylist() }
                Button("Cancel", role: .cancel) { playlistName = "" }
            } message: { Text("Choose a name for your playlist.") }
            .alert("Could not save changes", isPresented: Binding(get: { creationError != nil }, set: { if !$0 { creationError = nil } })) {
                Button("OK", role: .cancel) { creationError = nil }
            } message: { Text(creationError ?? "") }
            .sheet(item: $playlistToRename) { playlist in
                PlaylistRenameSheet(playlist: playlist)
                    .presentationDetents([.medium])
            }
        }
    }

    private func deletePlaylist(_ playlist: Playlist) {
        modelContext.delete(playlist)
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            creationError = error.localizedDescription
        }
    }

    private func createPlaylist() {
        let name = playlistName.trimmingCharacters(in: .whitespacesAndNewlines)
        playlistName = ""
        guard !name.isEmpty else { return }
        do {
            modelContext.insert(Playlist(name: name))
            try modelContext.save()
        } catch {
            modelContext.rollback()
            creationError = error.localizedDescription
        }
    }
}

private struct PlaylistDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.libraryStore) private var libraryStore
    let playlist: Playlist
    @State private var isAddingTracks = false
    @State private var editError: String?

    var body: some View {
        let tracks = playlist.orderedTracks
        List {
            if tracks.isEmpty {
                ContentUnavailableView {
                    Label("No songs yet", systemImage: "music.note")
                } description: {
                    Text("Add songs from your library to this playlist.")
                } actions: {
                    Button("Add songs", systemImage: "plus") { isAddingTracks = true }
                        .buttonStyle(.borderedProminent)
                }
                .listRowBackground(Color.clear)
            } else {
                PlayShuffleButtons { tracks.map(libraryStore.playable) }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                ForEach(tracks) { track in
                    TrackRow(track: track, playbackQueue: tracks)
                        .listRowBackground(Color.clear)
                }
                .onDelete { offsets in
                    save { playlist.removeTracks(at: offsets) }
                }
                .onMove { source, destination in
                    save { playlist.moveTracks(from: source, to: destination) }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .playerBarSpace()
        .background(AuroraTheme.background)
        .navigationTitle(playlist.name)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !tracks.isEmpty { EditButton() }
                Button { isAddingTracks = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add songs")
            }
        }
        .alert("Could not update playlist", isPresented: Binding(get: { editError != nil }, set: { if !$0 { editError = nil } })) {
            Button("OK", role: .cancel) { editError = nil }
        } message: { Text(editError ?? "") }
        .sheet(isPresented: $isAddingTracks) {
            AddSongsSheet(playlist: playlist)
                .presentationDetents([.medium, .large])
        }
    }

    private func save(_ change: () -> Void) {
        change()
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            editError = error.localizedDescription
        }
    }
}

private struct AddSongsSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.libraryStore) private var libraryStore
    @Query(sort: \Track.title) private var libraryTracks: [Track]
    let playlist: Playlist
    @State private var searchText = ""
    @State private var saveError: String?

    private var visibleTracks: [Track] {
        guard !searchText.isEmpty else { return libraryTracks }
        return libraryTracks.filter { track in
            [track.title, track.artist, track.album].contains { $0.localizedStandardContains(searchText) }
        }
    }

    var body: some View {
        let includedIDs = Set(playlist.tracks.map(\.id))
        NavigationStack {
            List(visibleTracks) { track in
                let isIncluded = includedIDs.contains(track.id)
                Button { add(track) } label: {
                    HStack(spacing: 12) {
                        ArtworkView(url: libraryStore.artworkURL(for: track), cornerRadius: 8)
                            .frame(width: 42, height: 42)
                        VStack(alignment: .leading) {
                            Text(track.title).foregroundStyle(.primary)
                            Text(track.artist).font(.caption).foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                        Spacer()
                        Image(systemName: isIncluded ? "checkmark.circle.fill" : "plus.circle")
                            .foregroundStyle(AuroraTheme.violet)
                    }
                }
                .disabled(isIncluded)
                .accessibilityValue(isIncluded ? "Added" : "")
            }
            .searchable(text: $searchText, prompt: "Songs, artists, albums")
            .navigationTitle("Add songs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .alert("Could not update playlist", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("OK", role: .cancel) { saveError = nil }
            } message: { Text(saveError ?? "") }
        }
    }

    private func add(_ track: Track) {
        playlist.add(track)
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            saveError = error.localizedDescription
        }
    }
}

private struct PlaylistRenameSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let playlist: Playlist
    @State private var name = ""
    @State private var saveError: String?

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Playlist name") {
                    TextField("Name", text: $name)
                        .textInputAutocapitalization(.words)
                }
            }
            .navigationTitle("Rename playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(trimmedName.isEmpty)
                }
            }
            .onAppear { name = playlist.name }
            .alert("Could not rename playlist", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("OK", role: .cancel) { saveError = nil }
            } message: { Text(saveError ?? "") }
        }
    }

    private func save() {
        let previousName = playlist.name
        playlist.name = trimmedName
        do {
            try modelContext.save()
            dismiss()
        } catch {
            playlist.name = previousName
            saveError = error.localizedDescription
        }
    }
}
