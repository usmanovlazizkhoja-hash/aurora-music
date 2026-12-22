import Foundation

enum OnlineSource: String, Codable, Sendable {
    case audius, internetArchive, radio
    /// Half a minute of a well-known song, offered by Apple to present it.
    case excerpt

    var name: String {
        switch self {
        case .audius: "Audius"
        case .internetArchive: "Internet Archive"
        case .radio: String(localized: "Radio")
        case .excerpt: "iTunes"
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
    var isExcerpt: Bool { source == .excerpt }
}

/// An album of the Internet Archive. Its songs are requested when it is opened.
struct OnlineAlbum: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let artist: String
    let artworkURL: URL?
    let license: String?
}

/// A song of a commercial catalogue. AURORA plays Apple's excerpt of it and links to services
/// that have the right to play it in full.
struct CatalogSong: Identifiable, Equatable, Codable, Sendable {
    let id: Int
    let title: String
    let artist: String
    let artworkURL: URL?
    let appleMusicURL: URL
    var excerptURL: URL? = nil

    var excerpt: OnlineTrack? {
        excerptURL.map {
            OnlineTrack(
                id: "excerpt:\(id)", source: .excerpt, title: title, artist: artist, duration: 30,
                artworkURL: artworkURL, streamURL: $0, pageURL: appleMusicURL
            )
        }
    }

    var searchText: String { "\(artist) \(title)" }
}

/// Searches of services that have nearly every song, for what AURORA cannot play itself.
enum ServiceLinks {
    static func youTube(_ text: String) -> URL? {
        URL(string: "https://www.youtube.com/results")?.appending(queryItems: [URLQueryItem(name: "search_query", value: text)])
    }

    static func spotify(_ text: String) -> URL? {
        URL(string: "https://open.spotify.com/search")?.appending(path: text)
    }

    static func appleMusic(_ text: String) -> URL? {
        URL(string: "https://music.apple.com/search")?.appending(queryItems: [URLQueryItem(name: "term", value: text)])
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
