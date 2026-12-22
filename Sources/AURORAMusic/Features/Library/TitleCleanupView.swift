import SwiftData
import SwiftUI

/// Shows how song names would look without what download sites added, and applies the
/// changes the user keeps selected. Only names in the library change, not the files.
struct TitleCleanupView: View {
    struct Suggestion: Identifiable {
        let track: Track
        let name: TitleCleaner.Name
        var id: UUID { track.id }
    }

    let suggestions: [Suggestion]

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(PlayerController.self) private var player
    @State private var rejected: Set<UUID> = []
    @State private var errorMessage: String?

    static func suggestions(for tracks: [Track]) -> [Suggestion] {
        tracks.compactMap { track in
            TitleCleaner.suggestion(title: track.title, artist: track.artist).map { Suggestion(track: track, name: $0) }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(suggestions) { suggestion in
                    Toggle(isOn: Binding(
                        get: { !rejected.contains(suggestion.id) },
                        set: { if $0 { rejected.remove(suggestion.id) } else { rejected.insert(suggestion.id) } }
                    )) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(suggestion.track.title)
                                .font(.caption)
                                .foregroundStyle(AuroraTheme.secondaryText)
                            Text(suggestion.name.title).font(.body.weight(.semibold))
                            if suggestion.name.artist != suggestion.track.artist {
                                Text(suggestion.name.displayArtist).font(.subheadline).foregroundStyle(AuroraTheme.violet)
                            }
                        }
                    }
                }
            }
            .overlay {
                if suggestions.isEmpty {
                    ContentUnavailableView("All song names look good", systemImage: "checkmark.circle")
                }
            }
            .scrollContentBackground(.hidden)
            .background(AuroraTheme.background)
            .navigationTitle("Tidy song names")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: apply).disabled(suggestions.allSatisfy { rejected.contains($0.id) })
                }
            }
            .alert("Could not save changes", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func apply() {
        let accepted = suggestions.filter { !rejected.contains($0.id) }
        for suggestion in accepted {
            suggestion.track.title = suggestion.name.title
            suggestion.track.artist = suggestion.name.artist
        }
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            errorMessage = error.localizedDescription
            return
        }
        for suggestion in accepted {
            player.updateDetails(
                title: suggestion.track.title,
                artist: suggestion.track.displayArtist,
                for: suggestion.id
            )
        }
        dismiss()
    }
}
