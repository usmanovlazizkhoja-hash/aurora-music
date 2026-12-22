import Foundation

enum TrackSortOrder: String, CaseIterable, Identifiable {
    case title, artist, recentlyAdded, mostPlayed

    var id: Self { self }

    var title: String {
        switch self {
        case .title: String(localized: "Title")
        case .artist: String(localized: "Artist")
        case .recentlyAdded: String(localized: "Recently added")
        case .mostPlayed: String(localized: "Most played")
        }
    }

    func sort(_ tracks: [Track]) -> [Track] {
        switch self {
        case .title:
            tracks.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .artist:
            tracks.sorted { lhs, rhs in
                let artists = lhs.artist.localizedStandardCompare(rhs.artist)
                if artists != .orderedSame { return artists == .orderedAscending }
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
        case .recentlyAdded:
            tracks.sorted { $0.dateAdded > $1.dateAdded }
        case .mostPlayed:
            tracks.sorted { $0.playCount > $1.playCount }
        }
    }
}

/// An album or an artist: tracks that share a name.
struct TrackGroup: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let tracks: [Track]

    /// Groups by album title. Compilations keep their tracks together and are credited
    /// to "Various Artists".
    static func albums(from tracks: [Track]) -> [TrackGroup] {
        grouped(tracks, by: \.displayAlbum) { album, members in
            let artists = Set(members.map(\.displayArtist))
            return TrackGroup(
                id: album,
                title: album,
                subtitle: artists.count == 1 ? members[0].displayArtist : String(localized: "Various Artists"),
                tracks: albumOrder(members)
            )
        }
    }

    static func artists(from tracks: [Track]) -> [TrackGroup] {
        grouped(tracks, by: \.displayArtist) { artist, members in
            TrackGroup(
                id: artist,
                title: artist,
                subtitle: String(localized: "\(members.count) songs"),
                tracks: TrackSortOrder.title.sort(members)
            )
        }
    }

    private static func grouped(
        _ tracks: [Track],
        by name: (Track) -> String,
        make: (String, [Track]) -> TrackGroup
    ) -> [TrackGroup] {
        Dictionary(grouping: tracks, by: name)
            .map { make($0.key, $0.value) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// Track number first; tracks without one follow alphabetically.
    private static func albumOrder(_ tracks: [Track]) -> [Track] {
        tracks.sorted { lhs, rhs in
            let left = lhs.trackNumber ?? Int.max
            let right = rhs.trackNumber ?? Int.max
            if left != right { return left < right }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
    }
}
