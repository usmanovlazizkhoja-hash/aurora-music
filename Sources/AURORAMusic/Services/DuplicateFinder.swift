import Foundation
import SwiftData

/// Finds songs that are in the library more than once, for example as an MP3 and as an M4A.
enum DuplicateFinder {
    struct Group: Identifiable {
        /// The copy that would be kept comes first.
        let tracks: [Track]
        var id: UUID { tracks[0].id }
    }

    private static let tolerance = 3.0

    static func groups(in tracks: [Track]) -> [Group] {
        var result: [Group] = []
        for songs in Dictionary(grouping: tracks, by: key).values where songs.count > 1 && !key(songs[0]).isEmpty {
            // A live recording has the same name but another length.
            var rest = songs.sorted { $0.duration < $1.duration }
            while let first = rest.first {
                let alike = rest.prefix { $0.duration - first.duration <= tolerance }
                if alike.count > 1 {
                    result.append(Group(tracks: alike.sorted { ($0.playCount, $1.dateAdded) > ($1.playCount, $0.dateAdded) }))
                }
                rest.removeFirst(alike.count)
            }
        }
        return result.sorted { $0.tracks[0].title.localizedStandardCompare($1.tracks[0].title) == .orderedAscending }
    }

    /// The name without case, accents and punctuation. "(Remix)" stays part of it.
    private static func key(_ track: Track) -> String {
        func plain(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
                .filter { $0.isLetter || $0.isNumber }
        }
        let title = plain(TitleCleaner.clean(track.title))
        return title.isEmpty ? "" : title + "|" + plain(track.artist)
    }
}

extension LibraryStore {
    /// Deletes the other copies. Their place in playlists, their heart and their plays pass
    /// to the copy that stays.
    @MainActor
    func merge(_ copies: [Track], into kept: Track, context: ModelContext) throws {
        let copies = copies.filter { $0.id != kept.id }
        for copy in copies {
            kept.isFavorite = kept.isFavorite || copy.isFavorite
            kept.playCount += copy.playCount
            kept.lastPlayedAt = [kept.lastPlayedAt, copy.lastPlayedAt].compactMap { $0 }.max()
            for playlist in copy.playlists { playlist.replace(copy, with: kept) }
        }
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        for copy in copies { try deleteTrack(copy, from: context) }
    }
}
