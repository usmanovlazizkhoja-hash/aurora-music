import Foundation

/// Reads playlists and finds videos with the YouTube Data API. Every request needs the token of a
/// signed-in user. Nothing it returns is stored.
struct YouTubeCatalog: Sendable {
    private static let address = URL(string: "https://www.googleapis.com/youtube/v3")
    private static let pageSize = 50
    /// Up to 200 videos or playlists.
    private static let maximumPages = 4

    let http: any HTTPClient

    func playlists(token: String) async throws -> [YouTubePlaylist] {
        let found: [Playlist] = try await pages("playlists", ["part": "snippet,contentDetails", "mine": "true"], token: token)
        return found.map {
            YouTubePlaylist(
                id: $0.id, title: $0.snippet.title, count: $0.contentDetails?.itemCount,
                artworkURL: $0.snippet.thumbnails?.best
            )
        }
    }

    /// Of the liked videos only music is returned: that list also holds everything else the user likes.
    func videos(in playlist: YouTubePlaylist, token: String) async throws -> [YouTubeVideo] {
        let entries: [Entry] = try await pages(
            "playlistItems", ["part": "contentDetails", "playlistId": playlist.id], token: token
        )
        let videos = try await videos(ids: entries.map(\.contentDetails.videoId), token: token)
        return playlist.id == YouTubePlaylist.likedID ? videos.filter(\.isMusic) : videos
    }

    /// Music videos for the name of a song, the best match first. YouTube allows 100 of these
    /// searches a day for all users of the app together.
    func videos(for song: String, token: String) async throws -> [YouTubeVideo] {
        let found: Page<Found> = try await page("search", [
            "part": "id", "type": "video", "videoEmbeddable": "true", "videoCategoryId": "10",
            "maxResults": "10", "q": song,
        ], token: token)
        return try await videos(ids: found.items.compactMap(\.id.videoId), token: token).filter(\.isEmbeddable)
    }

    /// Keeps the order of `ids`. Deleted and private videos are missing from the answer.
    private func videos(ids: [String], token: String) async throws -> [YouTubeVideo] {
        var known: [String: YouTubeVideo] = [:]
        let ids = ids.filter(YouTubeVideo.isValid)
        for start in stride(from: 0, to: ids.count, by: Self.pageSize) {
            let part = ids[start..<min(start + Self.pageSize, ids.count)]
            let answer: Page<Video> = try await page(
                "videos", ["part": "snippet,contentDetails,status", "id": part.joined(separator: ",")], token: token
            )
            for video in answer.items { known[video.id] = video.video }
        }
        var seen: Set<String> = []
        return ids.compactMap { seen.insert($0).inserted ? known[$0] : nil }
    }

    private func pages<Item: Decodable>(_ name: String, _ query: [String: String], token: String) async throws -> [Item] {
        var items: [Item] = []
        var query = query
        query["maxResults"] = String(Self.pageSize)
        for _ in 0..<Self.maximumPages {
            let answer: Page<Item> = try await page(name, query, token: token)
            items += answer.items
            guard let next = answer.nextPageToken else { break }
            query["pageToken"] = next
        }
        return items
    }

    private func page<Item: Decodable>(_ name: String, _ query: [String: String], token: String) async throws -> Page<Item> {
        guard let address = Self.address else { return Page() }
        let url = address.appending(path: name).appending(
            queryItems: query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        )
        let data = try await http.data(from: url, token: token)
        if let refusal = try? JSONDecoder().decode(Refusal.self, from: data) {
            let reason = refusal.error.errors?.first?.reason ?? ""
            AppLog.online.error("YouTube refused \(name, privacy: .public): \(refusal.error.code) \(reason, privacy: .public)")
            switch (refusal.error.code, reason) {
            case (401, _): throw YouTubeError.signInNeeded
            case (_, "quotaExceeded"), (_, "dailyLimitExceeded"), (_, "rateLimitExceeded"): throw YouTubeError.limitReached
            case (_, "insufficientPermissions"): throw YouTubeError.accessNotGranted
            // A Google account that has never used YouTube has no lists.
            case (404, _): return Page()
            default: throw YouTubeError.refused(refusal.error.message ?? "\(refusal.error.code)")
            }
        }
        guard let answer = try? JSONDecoder().decode(Page<Item>.self, from: data) else {
            throw OnlineError.unavailable(service: "YouTube")
        }
        return answer
    }

    /// Reads "PT1H2M3S".
    static func seconds(_ text: String) -> TimeInterval {
        guard let match = text.wholeMatch(of: #/P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?/#) else { return 0 }
        func number(_ part: Substring?) -> Double { part.flatMap { Double($0) } ?? 0 }
        return ((number(match.1) * 24 + number(match.2)) * 60 + number(match.3)) * 60 + number(match.4)
    }

    private struct Page<Item: Decodable>: Decodable {
        var items: [Item] = []
        var nextPageToken: String?

        private enum CodingKeys: String, CodingKey { case items, nextPageToken }

        init() {}
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            items = try container.decodeIfPresent(LossyArray<Item>.self, forKey: .items)?.elements ?? []
            nextPageToken = try container.decodeIfPresent(String.self, forKey: .nextPageToken)
        }
    }

    private struct Refusal: Decodable {
        struct Details: Decodable {
            struct Reason: Decodable { let reason: String? }
            let code: Int
            let message: String?
            let errors: [Reason]?
        }
        let error: Details
    }

    private struct Thumbnails: Decodable {
        struct Picture: Decodable { let url: String? }
        let medium: Picture?
        let `default`: Picture?
        var best: URL? { URL(secure: medium?.url ?? `default`?.url) }
    }

    private struct Playlist: Decodable {
        struct Snippet: Decodable { let title: String; let thumbnails: Thumbnails? }
        struct Contents: Decodable { let itemCount: Int? }
        let id: String
        let snippet: Snippet
        let contentDetails: Contents?
    }

    private struct Entry: Decodable {
        struct Contents: Decodable { let videoId: String }
        let contentDetails: Contents
    }

    private struct Found: Decodable {
        struct Identifier: Decodable { let videoId: String? }
        let id: Identifier
    }

    private struct Video: Decodable {
        struct Snippet: Decodable {
            let title: String
            let channelTitle: String?
            let categoryId: String?
            let thumbnails: Thumbnails?
        }
        struct Contents: Decodable { let duration: String? }
        struct Status: Decodable { let embeddable: Bool? }
        let id: String
        let snippet: Snippet
        let contentDetails: Contents?
        let status: Status?

        var video: YouTubeVideo {
            YouTubeVideo(
                id: id, title: snippet.title, channel: snippet.channelTitle ?? "",
                artworkURL: snippet.thumbnails?.best,
                duration: contentDetails?.duration.map(YouTubeCatalog.seconds) ?? 0,
                isEmbeddable: status?.embeddable ?? true, isMusic: snippet.categoryId == "10"
            )
        }
    }
}
