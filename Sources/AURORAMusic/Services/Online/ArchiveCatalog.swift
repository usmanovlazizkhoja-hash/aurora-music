import Foundation

/// The Internet Archive. Two parts of it are used:
/// - albums that musicians and labels released under open licences, from the archive's net labels,
///   its copies of Jamendo and the Free Music Archive, and Musopen's classical recordings. Only
///   albums that name such a licence are shown;
/// - the Live Music Archive: concerts recorded and shared with the artists' permission for
///   non-commercial use. Those that the artist permits only to be heard are left out.
///
/// The archive's open uploads are left out: anybody can put any licence on them.
struct ArchiveCatalog: Sendable {
    /// Shown as the licence of concerts, which have no licence text of their own.
    static let concertTerms = "Live Music Archive, non-commercial use only"
    private static let openAlbums = "mediatype:audio AND licenseurl:*creativecommons*"
        + " AND collection:(netlabels OR jamendo-albums OR freemusicarchive OR musopen)"
    private static let concerts = "mediatype:etree AND collection:etree AND NOT collection:stream_only"

    let client: any HTTPClient

    func albums(matching text: String, genre: MusicGenre? = nil) async throws -> [OnlineAlbum] {
        var query = Self.openAlbums + Self.condition(for: text)
        if let genre { query += " AND subject:\(genre.archiveSubjects)" }
        return try await items(query)
    }

    func concerts(matching text: String) async throws -> [OnlineAlbum] {
        try await items(Self.concerts + Self.condition(for: text)).map {
            OnlineAlbum(
                id: $0.id, title: $0.title, artist: $0.artist, artworkURL: $0.artworkURL,
                license: $0.license ?? Self.concertTerms, allowsSaving: $0.allowsSaving
            )
        }
    }

    /// Every word must occur, but each may be in another field: artist and title are often
    /// typed together.
    private static func condition(for text: String) -> String {
        searchable(text).split(separator: " ").map {
            " AND (title:(\($0)) OR creator:(\($0)) OR subject:(\($0)))"
        }.joined()
    }

    private func items(_ query: String) async throws -> [OnlineAlbum] {
        let fields = ["identifier", "title", "creator", "licenseurl", "collection"]
        guard let url = URL(string: "https://archive.org/advancedsearch.php")?.appending(queryItems:
            [URLQueryItem(name: "q", value: query)]
                + fields.map { URLQueryItem(name: "fl[]", value: $0) }
                + [
                    URLQueryItem(name: "sort[]", value: "downloads desc"),
                    URLQueryItem(name: "rows", value: "30"),
                    URLQueryItem(name: "page", value: "1"),
                    URLQueryItem(name: "output", value: "json"),
                ]
        ) else { return [] }
        let answer = try await client.json(SearchAnswer.self, from: url)
        return answer.response.docs.elements.map { item in
            let artist = item.creator?.text
            let title = item.title?.text ?? item.identifier
            return OnlineAlbum(
                id: item.identifier,
                title: Self.title(title, without: artist),
                artist: artist ?? Track.unknownArtist,
                artworkURL: URL(string: "https://archive.org/services/img")?.appending(path: item.identifier),
                license: item.licenseurl?.text,
                allowsSaving: item.collection?.text.contains("stream_only") != true
            )
        }
    }

    /// "Artist - Album" and "Artist Live at …" repeat the artist, who is shown separately.
    static func title(_ title: String, without artist: String?) -> String {
        guard let artist, !artist.isEmpty else { return title }
        for prefix in ["\(artist) - ", "\(artist) Live "] where title.hasPrefix(prefix) {
            let rest = title.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { return prefix.hasSuffix("Live ") ? "Live \(rest)" : rest }
        }
        return title
    }

    func tracks(of album: OnlineAlbum) async throws -> [OnlineTrack] {
        guard let url = URL(string: "https://archive.org/metadata")?.appending(path: album.id),
              let folder = URL(string: "https://archive.org/download")?.appending(path: album.id) else { return [] }
        let files = try await client.json(ItemAnswer.self, from: url).files?.elements ?? []
        let page = URL(string: "https://archive.org/details")?.appending(path: album.id)

        // A song is often offered in several sizes; keep the best MP3 of each.
        var best: [String: File] = [:]
        var order: [String] = []
        for file in files where file.quality > 0 && file.isPublic {
            let song = file.original?.text ?? file.name
            let key = (song as NSString).deletingPathExtension
            if best[key] == nil { order.append(key) }
            if file.quality > best[key]?.quality ?? 0 { best[key] = file }
        }
        let tracks = order.compactMap { best[$0] }.map { file -> OnlineTrack in
            let address = folder.appending(path: file.name)
            return OnlineTrack(
                id: "archive:\(album.id)/\(file.name)",
                source: .internetArchive,
                title: file.title?.text ?? ((file.name as NSString).lastPathComponent as NSString).deletingPathExtension,
                artist: file.creator?.text ?? file.artist?.text ?? album.artist,
                album: album.title,
                duration: file.length.map { Self.seconds($0.text) } ?? 0,
                trackNumber: file.track.flatMap { LibraryStore.parseTrackNumber($0.text) },
                artworkURL: album.artworkURL,
                streamURL: address,
                downloadURL: album.allowsSaving ? address : nil,
                pageURL: page,
                license: album.license
            )
        }
        guard !tracks.isEmpty else { throw OnlineError.nothingPlayable }
        // Files without a number keep the order of the archive, after the numbered ones.
        return tracks.enumerated().sorted {
            ($0.element.trackNumber ?? .max, $0.offset) < ($1.element.trackNumber ?? .max, $1.offset)
        }.map(\.element)
    }

    /// Leaves letters and digits only: other characters have a meaning in the search language.
    static func searchable(_ text: String) -> String {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Lengths come as "215.36" or as "3:35".
    static func seconds(_ text: String) -> TimeInterval {
        let parts = text.split(separator: ":").map { Double($0) ?? 0 }
        return parts.reduce(0) { $0 * 60 + $1 }
    }

    private struct SearchAnswer: Decodable {
        struct Response: Decodable { let docs: LossyArray<Item> }
        struct Item: Decodable {
            let identifier: String
            let title: FlexibleText?
            let creator: FlexibleText?
            let licenseurl: FlexibleText?
            let collection: FlexibleText?
        }
        let response: Response
    }

    private struct ItemAnswer: Decodable { let files: LossyArray<File>? }

    private struct File: Decodable {
        let name: String
        let format: FlexibleText?
        let original: FlexibleText?
        let title: FlexibleText?
        let creator: FlexibleText?
        let artist: FlexibleText?
        let track: FlexibleText?
        let length: FlexibleText?
        let `private`: FlexibleText?

        var isPublic: Bool { self.private?.text != "true" }

        /// 0 for anything that is not an MP3.
        var quality: Int {
            guard name.lowercased().hasSuffix(".mp3") else { return 0 }
            let format = format?.text.lowercased() ?? ""
            if format.contains("320") { return 4 }
            if format.contains("vbr") { return 3 }
            return format.contains("64kb") ? 1 : 2
        }
    }
}

/// A value the Internet Archive sends as text, a number or a list of texts.
struct FlexibleText: Decodable, Sendable {
    let text: String

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(String.self) {
            text = value
        } else if let values = try? container.decode([String].self), !values.isEmpty {
            text = values.joined(separator: ", ")
        } else {
            text = try container.decode(Double.self).formatted(.number.grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
        }
    }
}
