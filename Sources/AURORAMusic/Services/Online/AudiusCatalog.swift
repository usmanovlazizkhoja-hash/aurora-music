import Foundation

/// Audius, where musicians publish their own songs for free listening. A song can be saved
/// only if its author allows downloads.
struct AudiusCatalog: Sendable {
    private static let base = URL(string: "https://api.audius.co/v1/tracks")
    /// Audius asks every program to name itself.
    private static let application = URLQueryItem(name: "app_name", value: "OfflineMusicPlayer")

    let client: any HTTPClient

    /// - Parameter savable: Returns only songs whose author allows downloads. The service also
    ///   counts paid downloads, so its answer is narrowed here.
    func search(_ text: String, savable: Bool = false) async throws -> [OnlineTrack] {
        var query = [URLQueryItem(name: "query", value: text), URLQueryItem(name: "limit", value: savable ? "100" : "30")]
        if savable { query.append(URLQueryItem(name: "has_downloads", value: "true")) }
        let found = try await tracks("search", query)
        return savable ? found.filter { $0.downloadURL != nil } : found
    }

    func trending(genre: MusicGenre? = nil) async throws -> [OnlineTrack] {
        var query = [URLQueryItem(name: "time", value: genre == nil ? "week" : "month"), URLQueryItem(name: "limit", value: "50")]
        if let genre { query.append(URLQueryItem(name: "genre", value: genre.audiusName)) }
        return try await tracks("trending", query)
    }

    /// Songs by their identifiers at Audius. Those that no longer exist are missing.
    func tracks(ids: [String]) async throws -> [OnlineTrack] {
        var found: [OnlineTrack] = []
        for start in stride(from: 0, to: ids.count, by: 50) {
            let part = ids[start..<min(start + 50, ids.count)]
            guard let url = Self.base?.appending(queryItems: part.map { URLQueryItem(name: "id", value: $0) } + [Self.application])
            else { continue }
            found += (try await client.json(Answer.self, from: url).data?.elements ?? []).compactMap(\.track)
        }
        return found
    }

    /// The songs that are heard most, over a week or since Audius began.
    func hits(ofAllTime: Bool) async throws -> [OnlineTrack] {
        try await tracks("trending", [
            URLQueryItem(name: "time", value: ofAllTime ? "allTime" : "week"), URLQueryItem(name: "limit", value: "100"),
        ])
    }

    /// Songs on the rise by musicians who have few listeners yet.
    func newTalents() async throws -> [OnlineTrack] {
        try await tracks("trending/underground", [URLQueryItem(name: "limit", value: "100")])
    }

    /// Popular songs whose authors allow downloads. Among the trending ones only every tenth is.
    func popularSavable(_ filter: MusicFilter? = nil) async throws -> [OnlineTrack] {
        async let first = popularPage(from: 0, filter, savable: true)
        async let second = popularPage(from: 100, filter, savable: true)
        var known: Set<String> = []
        return try await (first + second).filter { $0.downloadURL != nil && known.insert($0.id).inserted }
    }

    func popular(_ filter: MusicFilter) async throws -> [OnlineTrack] {
        try await popularPage(from: 0, filter, savable: false)
    }

    private func popularPage(from offset: Int, _ filter: MusicFilter?, savable: Bool) async throws -> [OnlineTrack] {
        var query = [
            URLQueryItem(name: "sort_method", value: "popular"),
            URLQueryItem(name: "limit", value: "100"),
            URLQueryItem(name: "offset", value: String(offset)),
        ]
        if savable { query.append(URLQueryItem(name: "has_downloads", value: "true")) }
        query += (filter?.genres ?? []).map { URLQueryItem(name: "genre", value: $0) }
        query += (filter?.moods ?? []).map { URLQueryItem(name: "mood", value: $0) }
        return try await tracks("search", query)
    }

    private func tracks(_ path: String, _ query: [URLQueryItem]) async throws -> [OnlineTrack] {
        guard let url = Self.address(path, query) else { return [] }
        let answer = try await client.json(Answer.self, from: url)
        return (answer.data?.elements ?? []).compactMap(\.track)
    }

    private static func address(_ path: String, _ query: [URLQueryItem] = []) -> URL? {
        base?.appending(path: path).appending(queryItems: query + [application])
    }

    private struct Answer: Decodable {
        let data: LossyArray<Song>?
    }

    private struct Song: Decodable {
        struct User: Decodable { let name: String }
        struct Access: Decodable { let stream: Bool?; let download: Bool? }

        let id: String
        let title: String
        let user: User
        let duration: Double?
        let artwork: [String: String]?
        let permalink: String?
        let license: String?
        let isStreamable: Bool?
        let isDownloadable: Bool?
        let isStreamGated: Bool?
        let isDownloadGated: Bool?
        let isDelete: Bool?
        let access: Access?

        enum CodingKeys: String, CodingKey {
            case id, title, user, duration, permalink, license, access
            case artwork
            case isStreamable = "is_streamable"
            case isDownloadable = "is_downloadable"
            case isStreamGated = "is_stream_gated"
            case isDownloadGated = "is_download_gated"
            case isDelete = "is_delete"
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decode(String.self, forKey: .id)
            title = try values.decode(String.self, forKey: .title)
            user = try values.decode(User.self, forKey: .user)
            // The rest is optional: a surprise in it must not hide the song.
            duration = try? values.decode(Double.self, forKey: .duration)
            let covers = try? values.decode([String: CoverValue].self, forKey: .artwork)
            artwork = covers?.compactMapValues(\.address)
            permalink = try? values.decode(String.self, forKey: .permalink)
            license = try? values.decode(String.self, forKey: .license)
            isStreamable = try? values.decode(Bool.self, forKey: .isStreamable)
            isDownloadable = try? values.decode(Bool.self, forKey: .isDownloadable)
            isStreamGated = try? values.decode(Bool.self, forKey: .isStreamGated)
            isDownloadGated = try? values.decode(Bool.self, forKey: .isDownloadGated)
            isDelete = try? values.decode(Bool.self, forKey: .isDelete)
            access = try? values.decode(Access.self, forKey: .access)
        }

        /// `artwork` mixes addresses with a list of mirrors.
        private struct CoverValue: Decodable {
            let address: String?
            init(from decoder: Decoder) { address = try? decoder.singleValueContainer().decode(String.self) }
        }

        /// `nil` for songs that are deleted, paid or limited to followers.
        var track: OnlineTrack? {
            guard isStreamable != false, isStreamGated != true, isDelete != true, access?.stream != false,
                  let stream = AudiusCatalog.address("\(id)/stream") else { return nil }
            let mayDownload = isDownloadable == true && isDownloadGated != true && access?.download != false
            return OnlineTrack(
                id: "audius:\(id)",
                source: .audius,
                title: title,
                artist: user.name,
                duration: duration ?? 0,
                artworkURL: URL(secure: artwork?["480x480"] ?? artwork?["1000x1000"] ?? artwork?["150x150"]),
                streamURL: stream,
                // The MP3 that is also played. The "download" address often gives a WAV file
                // ten times as large.
                downloadURL: mayDownload ? stream : nil,
                pageURL: permalink.flatMap { URL(string: "https://audius.co")?.appending(path: $0) },
                license: license
            )
        }
    }
}
