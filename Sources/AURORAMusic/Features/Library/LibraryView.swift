import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    private enum Category: String, CaseIterable, Identifiable {
        case songs, downloaded, favorites, albums, artists

        var id: Self { self }

        var title: String {
            switch self {
            case .songs: String(localized: "Songs")
            case .downloaded: String(localized: "Downloaded")
            case .albums: String(localized: "Albums")
            case .artists: String(localized: "Artists")
            case .favorites: String(localized: "Favorites")
            }
        }
    }

    @Environment(PlayerController.self) private var player
    @Environment(\.modelContext) private var modelContext
    @Environment(\.libraryStore) private var libraryStore
    @Environment(LoudnessAnalyzer.self) private var loudnessAnalyzer
    @Query(sort: \Track.title) private var tracks: [Track]
    @AppStorage("aurora.library.sort-order") private var sortOrder = TrackSortOrder.title
    @State private var category = Category.songs
    @State private var isImporterPresented = false
    @State private var isImporting = false
    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var isAlertPresented = false
    @State private var searchText = ""
    @State private var trackToDelete: Track?
    @State private var isTitleCleanupPresented = false
    @State private var isDuplicatesPresented = false

    private var filteredTracks: [Track] {
        guard !searchText.isEmpty else { return tracks }
        return tracks.filter { track in
            [track.title, track.displayArtist, track.displayAlbum].contains { $0.localizedStandardContains(searchText) }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if tracks.isEmpty {
                    ContentUnavailableView {
                        Label("No music yet", systemImage: "music.note")
                    } description: {
                        Text("Import audio files stored on your iPhone or in Files.")
                    } actions: {
                        Button("Import music", systemImage: "plus") { isImporterPresented = true }
                            .buttonStyle(.borderedProminent)
                            .disabled(isImporting)
                    }
                } else {
                    VStack(spacing: 0) {
                        ChoiceBar(
                            values: Category.allCases,
                            name: \.title,
                            selection: Binding(get: { category }, set: { category = $0 ?? .songs })
                        )
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                        categoryContent
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AuroraTheme.background)
            .navigationTitle("Library")
            .searchable(text: $searchText, prompt: "Songs, artists, albums")
            .toolbar { toolbarContent }
            .fileImporter(
                isPresented: $isImporterPresented,
                allowedContentTypes: [.audio, .mp3, .wav, .mpeg4Audio, .aiff],
                allowsMultipleSelection: true,
                onCompletion: handleImport
            )
            .alert(alertTitle, isPresented: $isAlertPresented) {
                Button("OK", role: .cancel) { isAlertPresented = false }
            } message: {
                Text(alertMessage)
            }
            .sheet(isPresented: $isTitleCleanupPresented) {
                TitleCleanupView(suggestions: TitleCleanupView.suggestions(for: tracks))
            }
            .sheet(isPresented: $isDuplicatesPresented) { ProSheet { DuplicatesView() } }
            .confirmationDialog(
                "Delete this song?",
                isPresented: Binding(get: { trackToDelete != nil }, set: { if !$0 { trackToDelete = nil } }),
                titleVisibility: .visible,
                presenting: trackToDelete
            ) { track in
                Button("Delete", role: .destructive) { deleteTrack(track) }
            } message: { _ in
                Text("The song and its file will be removed from AURORA.")
            }
        }
    }

    @ViewBuilder
    private var categoryContent: some View {
        switch category {
        case .songs:
            songList(sortOrder.sort(filteredTracks))
        case .downloaded:
            songList(filteredTracks.filter { $0.onlineID != nil }.sorted { $0.dateAdded > $1.dateAdded })
        case .favorites:
            songList(sortOrder.sort(filteredTracks.filter(\.isFavorite)))
        case .albums:
            albumGrid(TrackGroup.albums(from: filteredTracks))
        case .artists:
            artistList(TrackGroup.artists(from: filteredTracks))
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                Picker("Sort songs by", selection: $sortOrder) {
                    ForEach(TrackSortOrder.allCases) { Text($0.title).tag($0) }
                }
                Divider()
                Button("Tidy song names…", systemImage: "wand.and.stars") { isTitleCleanupPresented = true }
                Button("Find duplicates…", systemImage: "square.on.square") { isDuplicatesPresented = true }
            } label: {
                Image(systemName: "arrow.up.arrow.down")
            }
            .accessibilityLabel("Sort and tidy")
        }
        ToolbarItem(placement: .topBarTrailing) {
            if isImporting {
                ProgressView()
                    .accessibilityLabel("Importing music")
            } else {
                Button {
                    isImporterPresented = true
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title2)
                }
                .accessibilityLabel("Import music")
            }
        }
    }

    @ViewBuilder
    private var emptyResult: some View {
        if searchText.isEmpty, category == .downloaded {
            ContentUnavailableView(
                "Nothing downloaded yet",
                systemImage: "arrow.down.circle",
                description: Text("Tap the arrow next to a song in the Online tab. It will play here without internet.")
            )
        } else if searchText.isEmpty {
            ContentUnavailableView(
                "No favorites yet",
                systemImage: "heart",
                description: Text("Tap the heart in the player to keep a song here.")
            )
        } else {
            ContentUnavailableView.search(text: searchText)
        }
    }

    @ViewBuilder
    private func songList(_ songs: [Track]) -> some View {
        if songs.isEmpty {
            emptyResult
        } else {
            List {
                PlayShuffleButtons { songs.map(libraryStore.playable) }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                ForEach(songs) { track in
                    TrackRow(track: track, playbackQueue: songs, onDelete: { trackToDelete = track })
                        .listRowBackground(Color.clear)
                        .swipeActions {
                            Button("Delete", systemImage: "trash") { trackToDelete = track }
                                .tint(.red)
                        }
                        .swipeActions(edge: .leading) {
                            Button("Favorite", systemImage: track.isFavorite ? "heart.slash" : "heart") {
                                track.toggleFavorite(in: modelContext)
                            }
                            .tint(AuroraTheme.violet)
                        }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .playerBarSpace()
        }
    }

    @ViewBuilder
    private func albumGrid(_ albums: [TrackGroup]) -> some View {
        if albums.isEmpty {
            emptyResult
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16)], spacing: 20) {
                    ForEach(albums) { album in
                        NavigationLink {
                            TrackGroupView(group: album)
                        } label: {
                            CoverTile(artworkURL: artworkURL(for: album), title: album.title, subtitle: album.subtitle)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(20)
            }
            .playerBarSpace()
        }
    }

    @ViewBuilder
    private func artistList(_ artists: [TrackGroup]) -> some View {
        if artists.isEmpty {
            emptyResult
        } else {
            List(artists) { artist in
                NavigationLink {
                    TrackGroupView(group: artist)
                } label: {
                    HStack(spacing: 14) {
                        ArtworkView(url: artworkURL(for: artist), cornerRadius: 26, placeholderSymbol: "music.mic")
                            .frame(width: 52, height: 52)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(artist.title).font(.headline)
                            Text(artist.subtitle).font(.caption).foregroundStyle(AuroraTheme.secondaryText)
                        }
                        .lineLimit(1)
                    }
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .playerBarSpace()
        }
    }

    private func artworkURL(for group: TrackGroup) -> URL? {
        group.tracks.lazy.compactMap { libraryStore.artworkURL(for: $0) }.first
    }

    private func deleteTrack(_ track: Track) {
        let trackID = track.id
        // Release the reference first: a deleted model must not be read by the dialog.
        trackToDelete = nil
        do {
            try libraryStore.deleteTrack(track, from: modelContext)
        } catch {
            presentAlert(title: String(localized: "Delete failed"), message: error.localizedDescription)
            return
        }
        Task { await player.removeDeletedTrack(id: trackID) }
    }

    private func presentAlert(title: String, message: String) {
        alertTitle = title
        alertMessage = message
        isAlertPresented = true
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        let urls: [URL]
        do {
            urls = try result.get()
        } catch {
            presentAlert(title: String(localized: "Import failed"), message: error.localizedDescription)
            return
        }

        // File copying happens off the main actor inside `importFiles`.
        isImporting = true
        Task {
            defer { isImporting = false }
            do {
                report(try await libraryStore.importFiles(from: urls, into: modelContext))
                Task { await loudnessAnalyzer.analyzeMissing() }
            } catch {
                presentAlert(title: String(localized: "Import failed"), message: error.localizedDescription)
            }
        }
    }

    /// Stays silent when every selected file was imported.
    private func report(_ summary: LibraryStore.ImportSummary) {
        if !summary.failedFileNames.isEmpty {
            let names = summary.failedFileNames.prefix(5).joined(separator: "\n")
            let remaining = summary.failedFileNames.count - 5
            presentAlert(
                title: summary.importedCount == 0
                    ? String(localized: "Import failed")
                    : String(localized: "Some files were not imported"),
                message: String(localized: "Imported: \(summary.importedCount). These files could not be read:")
                    + "\n\(names)"
                    + (remaining > 0 ? "\n" + String(localized: "and \(remaining) more") : "")
            )
        } else if summary.importedCount == 0 {
            presentAlert(
                title: String(localized: "Nothing new to import"),
                message: String(localized: "All selected tracks are already in your library.")
            )
        }
    }
}
