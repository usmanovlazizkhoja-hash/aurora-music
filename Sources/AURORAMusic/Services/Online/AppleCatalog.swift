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
        return try await client.json(Answer.self, from: url).results.elements.compactMap { song in
            guard let link = URL(secure: song.trackViewUrl) else { return nil }
            return CatalogSong(
                id: song.trackId,
                title: song.trackName,
                artist: song.artistName,
                artworkURL: URL(secure: song.artworkUrl100),
                appleMusicURL: link,
                excerptURL: URL(secure: song.previewUrl)
            )
        }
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
    }
}
