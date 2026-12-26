import Foundation

/// AURORA's own playlists. The songs in them are free to hear in full; most can be downloaded.
enum MusicCollection: Hashable, Identifiable, Sendable {
    case allTime, week, newTalents
    case mood(MusicMood)
    case genre(MusicGenre)

    static let all: [MusicCollection] = [.week, .allTime, .newTalents]
        + MusicMood.allCases.map(Self.mood)
        + MusicGenre.allCases.map(Self.genre)

    var id: Self { self }

    var title: String {
        switch self {
        case .allTime: String(localized: "Best of all time")
        case .week: String(localized: "Hits of the week")
        case .newTalents: String(localized: "New talents")
        case let .mood(mood): mood.title
        case let .genre(genre): genre.title
        }
    }

    /// The end of the name of its picture in the asset catalogue.
    var coverName: String {
        switch self {
        case .allTime: "allTime"
        case .week: "week"
        case .newTalents: "newTalents"
        case let .mood(mood): mood.rawValue
        case let .genre(genre): genre.rawValue
        }
    }

    /// Songs that can be downloaded come first in moods and genres; charts keep their order.
    /// No artist takes more than three places, and pieces that are not songs are left out.
    static func arranged(_ songs: [OnlineTrack], savableFirst: Bool) -> [OnlineTrack] {
        var known: Set<String> = []
        var places: [String: Int] = [:]
        let chosen = songs.filter { song in
            guard MusicMood.fits(song), known.insert(song.id).inserted else { return false }
            places[song.artist, default: 0] += 1
            return places[song.artist, default: 0] <= 3
        }
        let ordered = savableFirst
            ? chosen.filter { $0.downloadURL != nil } + chosen.filter { $0.downloadURL == nil }
            : chosen
        return Array(ordered.prefix(50))
    }
}
