import Foundation

/// Radio Browser, an open directory of internet radio stations kept by volunteers.
struct RadioCatalog: Sendable {
    /// The directory runs on several equal servers. The next one is asked if one fails.
    static let servers = ["de1.api.radio-browser.info", "fi1.api.radio-browser.info", "all.api.radio-browser.info"]

    let client: any HTTPClient

    /// The stations of each country in turn, or of the whole world when `countries` is empty.
    func stations(named name: String, countries: [String]) async throws -> [OnlineTrack] {
        guard countries.count > 1 else { return try await stations(named: name, country: countries.first) }
        return try await withThrowingTaskGroup(of: (Int, [OnlineTrack]).self) { group in
            for (index, country) in countries.enumerated() {
                group.addTask { (index, try await stations(named: name, country: country)) }
            }
            var found = [[OnlineTrack]](repeating: [], count: countries.count)
            for try await (index, stations) in group { found[index] = stations }
            return Self.unique(found.flatMap { $0 })
        }
    }

    /// - Parameter country: A two-letter country code, or `nil` for the whole world.
    func stations(named name: String = "", country: String? = nil) async throws -> [OnlineTrack] {
        var query = [
            URLQueryItem(name: "limit", value: "150"),
            URLQueryItem(name: "hidebroken", value: "true"),
            URLQueryItem(name: "order", value: "clickcount"),
            URLQueryItem(name: "reverse", value: "true"),
        ]
        if !name.isEmpty { query.append(URLQueryItem(name: "name", value: name)) }
        if let country { query.append(URLQueryItem(name: "countrycode", value: country)) }

        var lastError: Error = OnlineError.unavailable(service: "Radio Browser")
        for server in Self.servers {
            guard let url = URL(string: "https://\(server)/json/stations/search")?.appending(queryItems: query) else { continue }
            do {
                return Self.unique(try await client.json(LossyArray<Station>.self, from: url).elements.compactMap(\.track))
            } catch let error as OnlineError where error != .noConnection {
                lastError = OnlineError.unavailable(service: "Radio Browser")
            }
        }
        throw lastError
    }

    /// The directory lists some stations several times with the same stream.
    private static func unique(_ stations: [OnlineTrack]) -> [OnlineTrack] {
        var seen = Set<URL>()
        return stations.filter { seen.insert($0.streamURL).inserted }
    }

    private struct Station: Decodable {
        let stationuuid: String
        let name: String
        let url_resolved: String
        let favicon: String?
        let homepage: String?
        let country: String?
        let codec: String?
        let bitrate: Int?

        /// Many stations have no https address. The app's settings allow plain http for media only.
        private static func address(_ text: String) -> URL? {
            guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), url.host() != nil,
                  ["http", "https"].contains(url.scheme?.lowercased()) else { return nil }
            return url
        }

        /// `nil` for stations iOS cannot play.
        var track: OnlineTrack? {
            let codec = codec?.uppercased() ?? ""
            guard !["OGG", "OPUS", "FLV", "WMA", "FLAC"].contains(where: codec.contains),
                  let stream = Self.address(url_resolved) else { return nil }
            let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            let quality = (bitrate ?? 0) > 0 ? "\(codec) \(bitrate ?? 0)" : ""
            return OnlineTrack(
                id: "radio:\(stationuuid)",
                source: .radio,
                title: title,
                artist: [country ?? "", quality].filter { !$0.isEmpty }.joined(separator: " · "),
                artworkURL: URL(secure: favicon),
                streamURL: stream,
                pageURL: URL(secure: homepage)
            )
        }
    }
}
