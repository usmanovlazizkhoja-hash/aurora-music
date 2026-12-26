import Foundation

/// The Internet Archive. Three parts of it are used:
/// - albums that musicians and labels released under open licences, from the archive's net labels,
///   its copies of Jamendo and the Free Music Archive, and Musopen's classical recordings. Only
///   albums that name such a licence are shown;
/// - the Live Music Archive: concerts recorded and shared with the artists' permission for
///   non-commercial use. Those that the artist permits only to be heard are left out;
/// - old records: those the archive digitised itself and dates before 1926, when the copyright in
///   recordings has ended in the United States, and those of the Museum of Russian Culture in
///   San Francisco, which names an open licence.
///
/// The archive's open uploads are left out: anybody can put any licence on them.
struct ArchiveCatalog: Sendable {
    /// Shown as the licence of concerts, which have no licence text of their own.
    static let concertTerms = "Live Music Archive, non-commercial use only"
    /// Shown as the licence of old records, which have no licence text of their own.
    static let recordTerms = "Published before 1926, free of copyright in the United States"
    private static let openAlbums = "mediatype:audio AND licenseurl:*creativecommons*"
        + " AND collection:(netlabels OR jamendo-albums OR freemusicarchive OR musopen)"
    private static let concerts = "mediatype:etree AND collection:etree AND NOT collection:stream_only"
    /// Some titles of that time are slurs or belong to shows that mocked Black people.
    private static let records = "mediatype:audio AND ((collection:georgeblood"
        + " AND date:[1890-01-01 TO 1925-12-31]) OR collection:mrcsf-music) AND NOT title:("
        + ["nigger", "niggers", "coon", "coons", "darkey", "darkies", "darky", "pickaninny", "minstrel", "minstrels"]
        .joined(separator: " OR ") + ")"

    let client: any HTTPClient

    func albums(matching text: String, filter: MusicFilter? = nil) async throws -> [OnlineAlbum] {
        var query = Self.openAlbums + Self.condition(for: text)
        if let filter { query += " AND subject:\(filter.subjects)" }
        return try await items(query)
    }

    /// The albums with these identifiers, in this order. One that is gone or has lost its licence is left out.
    func albums(withIDs ids: [String]) async throws -> [OnlineAlbum] {
        guard !ids.isEmpty else { return [] }
        let names = ids.map { "\"\($0)\"" }.joined(separator: " OR ")
        let found = try await items(Self.openAlbums + " AND identifier:(\(names))")
        return ids.compactMap { id in found.first { $0.id == id } }
    }

    func concerts(matching text: String) async throws -> [OnlineAlbum] {
        try await items(Self.concerts + Self.condition(for: text), terms: Self.concertTerms)
    }

    func records(matching text: String) async throws -> [OnlineAlbum] {
        try await items(Self.records + Self.condition(for: text), terms: Self.recordTerms)
    }

    /// Every word must occur, but each may be in another field: artist and title are often
    /// typed together.
    private static func condition(for text: String) -> String {
        searchable(text).split(separator: " ").map {
            " AND (title:(\($0)) OR creator:(\($0)) OR subject:(\($0)))"
        }.joined()
    }

    /// - Parameter terms: Shown for items that name no licence.
    private func items(_ query: String, terms: String? = nil) async throws -> [OnlineAlbum] {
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
            let artist = item.creator?.text.replacingOccurrences(of: "_", with: " ")
            let title = item.title?.text.replacingOccurrences(of: "_", with: " ") ?? item.identifier
            return OnlineAlbum(
                id: item.identifier,
                title: Self.title(title, without: artist),
                artist: artist ?? Track.unknownArtist,
                artworkURL: URL(string: "https://archive.org/services/img")?.appending(path: item.identifier),
                license: item.licenseurl?.text ?? terms,
                allowsSaving: item.collection?.text.contains("stream_only") != true
            )
        }
    }

    /// "Artist - Album" and "Artist Live at …" repeat the artist, who is shown separately.
    static func title(_ title: String, without artist: String?) -> String {
        // Net labels add the number of the release, such as "[SCL177]", at one of the ends.
        let title = title.replacing("\u{200E}", with: "")
            .replacing(#/^\s*\[[A-Za-z\-]+\d+\]\s*|\s*\[[A-Za-z\-]+\d+\]\s*$/#, with: "")
            .replacing(" — ", with: " - ").replacing(" – ", with: " - ").replacing(" /// ", with: " - ")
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
        let item = try await client.json(ItemAnswer.self, from: url)
        let files = item.files?.elements ?? []
        // The search goes by the first year of "1907 - 1936".
        let allowsSaving = album.allowsSaving
            && (album.license != Self.recordTerms || Self.isBefore1926(item.metadata?.date?.text))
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
                downloadURL: allowsSaving ? address : nil,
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

    /// Every year named in a date such as "1921-04-02" or "1907 - 1936" must be early enough.
    static func isBefore1926(_ date: String?) -> Bool {
        let years = (date ?? "").split { !$0.isNumber }.filter { $0.count == 4 }.compactMap { Int($0) }
        return !years.isEmpty && years.allSatisfy { $0 < 1926 }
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

    private struct ItemAnswer: Decodable {
        struct Metadata: Decodable { let date: FlexibleText? }
        let files: LossyArray<File>?
        let metadata: Metadata?
    }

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
