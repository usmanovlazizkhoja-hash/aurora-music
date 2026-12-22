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
