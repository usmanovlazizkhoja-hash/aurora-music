import Foundation

/// Net labels at the Internet Archive: albums that labels and musicians published there under
/// open licences. Only albums that name such a licence are shown.
struct ArchiveCatalog: Sendable {
    let client: any HTTPClient

    func albums(matching text: String) async throws -> [OnlineAlbum] {
        let words = Self.searchable(text)
        var query = "mediatype:audio AND collection:netlabels AND licenseurl:*creativecommons*"
        if !words.isEmpty { query += " AND (title:(\(words)) OR creator:(\(words)) OR subject:(\(words)))" }
        let fields = ["identifier", "title", "creator", "licenseurl"]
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
        return answer.response.docs.elements.map {
            OnlineAlbum(
                id: $0.identifier,
                title: $0.title?.text ?? $0.identifier,
                artist: $0.creator?.text ?? Track.unknownArtist,
                artworkURL: URL(string: "https://archive.org/services/img")?.appending(path: $0.identifier),
                license: $0.licenseurl?.text
            )
        }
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
                downloadURL: address,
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
