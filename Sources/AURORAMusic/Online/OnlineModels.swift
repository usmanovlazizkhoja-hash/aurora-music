import Foundation

enum OnlineSource: String, Codable, Sendable {
    case audius, internetArchive, radio

    var name: String {
        switch self {
        case .audius: "Audius"
        case .internetArchive: "Internet Archive"
        case .radio: String(localized: "Radio")
        }
    }
}

/// Something that is played from the internet: a song or a radio station.
struct OnlineTrack: Identifiable, Equatable, Codable, Sendable {
    /// Unique across sources, for example `audius:D7KyD`.
    let id: String
    let source: OnlineSource
    let title: String
    let artist: String
    var album: String? = nil
    /// 0 when unknown, and always for radio.
    var duration: TimeInterval = 0
    var trackNumber: Int? = nil
    var artworkURL: URL? = nil
    let streamURL: URL
    /// Set only when the author or the licence permits keeping a copy.
    var downloadURL: URL? = nil
    /// The page of the song or station at its source.
    var pageURL: URL? = nil
    /// The licence as the source states it: a name or the address of its text.
    var license: String? = nil

    var isLive: Bool { source == .radio }
}

/// An album of the Internet Archive. Its songs are requested when it is opened.
struct OnlineAlbum: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let artist: String
    let artworkURL: URL?
    let license: String?
}

/// A song of a commercial catalogue. AURORA does not play it, but links to services that do.
struct CatalogSong: Identifiable, Equatable, Codable, Sendable {
    let id: Int
    let title: String
    let artist: String
    let artworkURL: URL?
    let appleMusicURL: URL

    private var searchText: String { "\(artist) \(title)" }

    var youTubeURL: URL? { Self.search("https://www.youtube.com/results", "search_query", searchText) }

    var spotifyURL: URL? {
        URL(string: "https://open.spotify.com/search")?.appending(path: searchText)
    }

    private static func search(_ base: String, _ name: String, _ text: String) -> URL? {
        URL(string: base)?.appending(queryItems: [URLQueryItem(name: name, value: text)])
    }
}

enum OnlineError: LocalizedError, Equatable {
    case noConnection
    case unavailable(service: String)
    case nothingPlayable
    case notAudio

    var errorDescription: String? {
        switch self {
        case .noConnection: String(localized: "There is no internet connection.")
        case let .unavailable(service): String(localized: "\(service) is not responding. Try again later.")
        case .nothingPlayable: String(localized: "This album has no songs that can be played.")
        case .notAudio: String(localized: "The service sent something that is not music.")
        }
    }
}
