import SwiftData
import SwiftUI

/// Adds one track to an existing or a new playlist.
struct AddToPlaylistSheet: View {
    let track: Track

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Playlist.createdAt, order: .reverse) private var playlists: [Playlist]
    @State private var newName = ""
    @State private var saveError: String?

    private var trimmedName: String { newName.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section("New playlist") {
                    HStack {
                        TextField("Name", text: $newName)
                        Button("Create") {
                            save {
                                let playlist = Playlist(name: trimmedName)
                                modelContext.insert(playlist)
                                playlist.add(track)
                            }
                        }
                        .disabled(trimmedName.isEmpty)
                    }
                }
                if !playlists.isEmpty {
                    Section("Your playlists") {
                        ForEach(playlists) { playlist in
                            let isIncluded = playlist.contains(track)
                            Button {
                                save { playlist.add(track) }
                            } label: {
                                HStack {
                                    Text(playlist.name).foregroundStyle(.primary)
                                    Spacer()
                                    if isIncluded { Image(systemName: "checkmark") }
                                }
                            }
                            .disabled(isIncluded)
                        }
                    }
                }
            }
            .navigationTitle("Add to Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .alert("Could not update playlist", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("OK", role: .cancel) { saveError = nil }
            } message: { Text(saveError ?? "Please try again.") }
        }
        .tint(AuroraTheme.violet)
    }

    private func save(_ change: () -> Void) {
        change()
        do {
            try modelContext.save()
            dismiss()
        } catch {
            modelContext.rollback()
            saveError = error.localizedDescription
        }
    }
}
