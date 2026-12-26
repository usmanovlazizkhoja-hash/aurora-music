import Foundation

/// Finds well-known songs in Apple's public catalogue, to name them and link to them.
/// Apple allows its half-minute excerpts only to present a song: streamed and never saved,
/// next to its official badge that opens the song, and with the words "provided courtesy of
/// iTunes". `ExcerptCredit` shows both.
struct AppleCatalog: Sendable {
    let client: any HTTPClient

    func songs(matching text: String) async throws -> [CatalogSong] {
        guard let url = URL(string: "https://itunes.apple.com/search")?.appending(queryItems: [
            URLQueryItem(name: "term", value: text),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "8"),
        ]) else { return [] }
        return try await client.json(Answer.self, from: url).results.elements.compactMap(\.catalogSong)
    }

    /// What is played most of each artist now: first the best song of everyone, then the second, and so on.
    func topSongs(ofArtists artists: [Int], country: String, each limit: Int = 3) async throws -> [CatalogSong] {
        guard !artists.isEmpty, let url = URL(string: "https://itunes.apple.com/lookup")?.appending(queryItems: [
            URLQueryItem(name: "id", value: artists.map(String.init).joined(separator: ",")),
            URLQueryItem(name: "country", value: country),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: String(limit)),
        ]) else { return [] }
        // The answer names an artist and then lists the songs of this artist.
        var groups: [[CatalogSong]] = []
        for entry in try await client.json(Lookup.self, from: url).results.elements {
            if entry.wrapperType == "artist" { groups.append([]) }
            if let song = entry.song?.catalogSong, !groups.isEmpty { groups[groups.count - 1].append(song) }
        }
        var known: Set<String> = []
        return (0..<limit).flatMap { place in groups.compactMap { place < $0.count ? $0[place] : nil } }
            // A duet belongs to two artists, and a song may be on a single and on an album.
            .filter { known.insert("\($0.title)|\($0.artist)".lowercased()).inserted }
    }

    /// The best-selling songs of a country in the iTunes Store. Small countries may have none.
    func chart(in country: String, limit: Int = 100) async throws -> [CatalogSong] {
        guard let url = URL(string: "https://itunes.apple.com")?
            .appending(path: "\(country.lowercased())/rss/topsongs/limit=\(limit)/json") else { return [] }
        return (try await client.json(Chart.self, from: url).feed.entry?.elements ?? []).compactMap(\.song)
    }

    /// Apple has no list for the whole world, so the lists of large countries are joined.
    func worldChart() async throws -> [CatalogSong] {
        let countries = ["us", "gb", "de", "fr", "br", "in", "tr", "ru"]
        let answers = await withTaskGroup(of: (Int, Result<[CatalogSong], any Error>).self) { group in
            for (index, country) in countries.enumerated() {
                group.addTask {
                    do { return (index, .success(try await chart(in: country, limit: 50))) } catch { return (index, .failure(error)) }
                }
            }
            var answers: [(Int, Result<[CatalogSong], any Error>)] = []
            for await answer in group { answers.append(answer) }
            return answers.sorted { $0.0 < $1.0 }.map(\.1)
        }
        try Task.checkCancellation()
        let charts = answers.compactMap { try? $0.get() }
        // One country that does not answer is no loss; none at all is an error.
        guard !charts.isEmpty else { return try answers.first?.get() ?? [] }
        return Array(Self.joined(charts).prefix(100))
    }

    /// A song gains more the higher it stands and the more countries it is popular in.
    static func joined(_ charts: [[CatalogSong]]) -> [CatalogSong] {
        var songs: [String: (song: CatalogSong, score: Double, order: Int)] = [:]
        for chart in charts {
            var counted: Set<String> = []
            for (place, song) in chart.enumerated() {
                let key = "\(song.title)|\(song.artist)".lowercased()
                guard counted.insert(key).inserted else { continue }
                let known = songs[key]
                songs[key] = (known?.song ?? song, (known?.score ?? 0) + 1 / Double(place + 10), known?.order ?? songs.count)
            }
        }
        return songs.values.sorted { ($1.score, $0.order) < ($0.score, $1.order) }.map(\.song)
    }

    private struct Chart: Decodable {
        struct Label: Decodable { let label: String }
        struct Feed: Decodable { let entry: LossyArray<Entry>? }
        struct Link: Decodable {
            struct Attributes: Decodable { let rel: String?; let href: String? }
            let attributes: Attributes
        }
        struct Identifier: Decodable {
            struct Attributes: Decodable {
                let number: String
                enum CodingKeys: String, CodingKey { case number = "im:id" }
            }
            let attributes: Attributes
        }
        struct Entry: Decodable {
            let name: Label
            let artist: Label
            let images: [Label]?
            let link: LossyArray<Link>
            let id: Identifier

            enum CodingKeys: String, CodingKey {
                case name = "im:name", artist = "im:artist", images = "im:image", link, id
            }

            var song: CatalogSong? {
                func address(_ rel: String) -> URL? {
                    URL(secure: link.elements.first { $0.attributes.rel == rel }?.attributes.href)
                }
                guard let number = Int(id.attributes.number), let page = address("alternate") else { return nil }
                return CatalogSong(
                    id: number, title: name.label, artist: artist.label,
                    artworkURL: URL(secure: images?.last?.label), appleMusicURL: page, excerptURL: address("enclosure")
                )
            }
        }
        let feed: Feed
    }

    private struct Answer: Decodable { let results: LossyArray<Song> }
    private struct Song: Decodable {
        let trackId: Int
        let trackName: String
        let artistName: String
        let artworkUrl100: String?
        let trackViewUrl: String
        let previewUrl: String?

        var catalogSong: CatalogSong? {
            guard let link = URL(secure: trackViewUrl) else { return nil }
            return CatalogSong(
                id: trackId,
                title: trackName,
                artist: artistName,
                artworkURL: URL(secure: artworkUrl100),
                appleMusicURL: link,
                excerptURL: URL(secure: previewUrl)
            )
        }
    }

    private struct Lookup: Decodable { let results: LossyArray<Entry> }
    /// An artist, or a song of the artist named before it.
    private struct Entry: Decodable {
        let wrapperType: String
        let song: Song?

        private enum CodingKeys: String, CodingKey { case wrapperType }

        init(from decoder: any Decoder) throws {
            wrapperType = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .wrapperType)
            song = wrapperType == "track" ? try Song(from: decoder) : nil
        }
    }
}
