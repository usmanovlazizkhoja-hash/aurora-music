import Foundation

/// A video of YouTube. It is played only by YouTube's own player.
struct YouTubeVideo: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let channel: String
    let artworkURL: URL?
    /// 0 when unknown, for example for a live broadcast.
    let duration: TimeInterval
    /// `false` when its owner allows it to be played on YouTube's own pages only.
    let isEmbeddable: Bool
    let isMusic: Bool

    var pageURL: URL? {
        URL(string: "https://www.youtube.com/watch")?.appending(queryItems: [URLQueryItem(name: "v", value: id)])
    }

    /// Identifiers are put into a page, so nothing but the characters YouTube uses is accepted.
    static func isValid(id: String) -> Bool {
        id.wholeMatch(of: #/[A-Za-z0-9_\-]{1,32}/#) != nil
    }
}

struct YouTubePlaylist: Identifiable, Hashable, Sendable {
    /// YouTube's name for the list of everything the user has liked.
    static let likedID = "LL"

    let id: String
    let title: String
    let count: Int?
    let artworkURL: URL?

    static var liked: YouTubePlaylist {
        YouTubePlaylist(id: likedID, title: String(localized: "Liked songs"), count: nil, artworkURL: nil)
    }
}

enum YouTubeError: LocalizedError, Equatable {
    /// Google no longer accepts the sign-in, or there has been none.
    case signInNeeded
    /// The user signed in but did not allow AURORA to see the playlists.
    case accessNotGranted
    /// Google answers a fixed number of requests a day.
    case limitReached
    case refused(String)

    var errorDescription: String? {
        switch self {
        case .signInNeeded: String(localized: "Connect YouTube again: Google has ended the sign-in.")
        case .accessNotGranted: String(localized: "Google did not give access to your playlists. Connect again and tick the box about YouTube.")
        case .limitReached: String(localized: "YouTube has no more answers for AURORA today. Try again tomorrow.")
        case let .refused(reason): String(localized: "YouTube says: \(reason)")
        }
    }
}
