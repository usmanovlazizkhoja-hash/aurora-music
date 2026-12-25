import PhotosUI
import SwiftData
import SwiftUI

/// Changes the name, artist, album and cover of a song. The audio file is not touched.
struct TrackEditorView: View {
    let track: Track

    @Environment(\.modelContext) private var modelContext
    @Environment(\.libraryStore) private var libraryStore
    @Environment(\.dismiss) private var dismiss
    @Environment(PlayerController.self) private var player
    @State private var title: String
    @State private var artist: String
    @State private var album: String
    @State private var photo: PhotosPickerItem?
    @State private var cover: Data?
    @State private var isForWholeAlbum = false
    @State private var problem: String?

    init(track: Track) {
        self.track = track
        _title = State(initialValue: track.title)
        _artist = State(initialValue: track.artist == Track.unknownArtist ? "" : track.artist)
        _album = State(initialValue: track.album == Track.unknownAlbum ? "" : track.album)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 14) {
                        Group {
                            if let cover, let image = UIImage(data: cover) {
                                Color.clear.aspectRatio(1, contentMode: .fit)
                                    .overlay { Image(uiImage: image).resizable().scaledToFill() }
                                    .clipShape(.rect(cornerRadius: 18, style: .continuous))
                            } else {
                                ArtworkView(url: libraryStore.artworkURL(for: track), cornerRadius: 18)
                            }
                        }
                        .frame(maxWidth: 180)
                        PhotosPicker("Choose a cover", selection: $photo, matching: .images)
                    }
                    .frame(maxWidth: .infinity)
                    if cover != nil, track.album != Track.unknownAlbum {
                        Toggle("For all songs of this album", isOn: $isForWholeAlbum)
                    }
                }
                .listRowBackground(AuroraTheme.surface)
                Section {
                    field("Title", $title)
                    field("Artist", $artist)
                    field("Album", $album)
                } footer: {
                    if let problem { Text(verbatim: problem).foregroundStyle(.orange) }
                }
                .listRowBackground(AuroraTheme.surface)
            }
            .scrollContentBackground(.hidden)
            .background(AuroraTheme.background)
            .navigationTitle("Edit song")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .task(id: photo) {
                guard let photo else { return }
                problem = nil
                cover = try? await photo.loadTransferable(type: Data.self)
                if cover == nil { problem = String(localized: "This picture could not be opened.") }
            }
        }
    }

    private func field(_ name: LocalizedStringKey, _ text: Binding<String>) -> some View {
        LabeledContent(name) { TextField(name, text: text).multilineTextAlignment(.trailing) }
    }

    private func save() {
        do {
            let changed = try libraryStore.edit(
                track, title: title, artist: artist, album: album, cover: cover, forWholeAlbum: isForWholeAlbum, context: modelContext
            )
            for song in changed { player.updateDetails(of: libraryStore.playable(song)) }
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}
