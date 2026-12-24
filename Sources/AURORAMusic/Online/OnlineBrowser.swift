import Foundation
import Observation

/// What the Online tab shows: search results and suggestions of every source. Each source
/// loads and fails on its own, so one that is down does not hide the others.
@MainActor
@Observable
final class OnlineBrowser {
    enum Content<Item: Equatable & Sendable>: Equatable, Sendable {
        case loading
        case loaded([Item])
        case failed(String)

        var items: [Item] {
            if case let .loaded(items) = self { items } else { [] }
        }
    }

    /// Songs that can be downloaded.
    private(set) var songs: Content<OnlineTrack> = .loading
    /// Songs whose authors allow only listening.
    private(set) var listening: Content<OnlineTrack> = .loading
    private(set) var albums: Content<OnlineAlbum> = .loading
    private(set) var concerts: Content<OnlineAlbum> = .loading
    private(set) var records: Content<OnlineAlbum> = .loading
    private(set) var famousSongs: Content<CatalogSong> = .loaded([])
    private(set) var stations: Content<OnlineTrack> = .loading

    @ObservationIgnored private let audius: AudiusCatalog
    @ObservationIgnored private let archive: ArchiveCatalog
    @ObservationIgnored private let radio: RadioCatalog
    @ObservationIgnored private let apple: AppleCatalog
    /// The request whose results are shown or awaited; `nil` before the first one.
    @ObservationIgnored private var musicRequest: MusicRequest?
    @ObservationIgnored private var radioRequest: [String?]?

    private struct MusicRequest: Equatable {
        let text: String
        let genre: MusicGenre?
        let mood: MusicMood?
    }

    init(client: any HTTPClient) {
        audius = AudiusCatalog(client: client)
        archive = ArchiveCatalog(client: client)
        radio = RadioCatalog(client: client)
        apple = AppleCatalog(client: client)
    }

    /// Searches for `text`, or loads suggestions when it is empty. `mood` or `genre` narrows
    /// the suggestions only. Repeating a request that
    /// has succeeded does nothing unless `force` is set.
    func loadMusic(matching text: String, genre: MusicGenre? = nil, mood: MusicMood? = nil, force: Bool = false) async {
        let (text, searches) = (Self.query(text), Self.searches(for: text))
        let genre = text.isEmpty ? genre : nil
        let mood = text.isEmpty ? mood : nil
        let filter = mood?.filter ?? genre?.filter
        let request = MusicRequest(text: text, genre: genre, mood: mood)
        if !force && musicRequest == request { return }
        musicRequest = request
        songs = .loading
        listening = .loading
        albums = .loading
        // Concerts and old records are not sorted by mood or genre.
        concerts = filter == nil ? .loading : .loaded([])
        records = filter == nil ? .loading : .loaded([])
        famousSongs = text.isEmpty ? .loaded([]) : .loading

        // Each part is shown as soon as its source has answered.
        async let songsShown: Void = load(for: request, into: { $0.songs = $1 }) { [audius] in
            if text.isEmpty {
                let popular = try await audius.popularSavable(filter)
                return mood == nil ? popular : popular.filter(MusicMood.fits)
            }
            return try await Self.firstFound(searches) { search in
                let found = try await audius.search(search, savable: true)
                // A shorter search brings many other songs: only those with these words are meant.
                return search == text ? found : found.filter { Self.contains(query: search, in: "\($0.artist) \($0.title)") }
            }
        }
        async let listeningShown: Void = load(for: request, into: { $0.listening = $1 }) { [audius] in
            let found = if let mood {
                try await audius.popular(mood.filter).filter(MusicMood.fits)
            } else if text.isEmpty {
                try await audius.trending(genre: genre)
            } else {
                try await audius.search(text)
            }
            return found.filter { $0.downloadURL == nil }
        }
        async let albumsShown: Void = load(for: request, into: { $0.albums = $1 }) { [archive] in
            try await archive.albums(matching: text, filter: filter)
        }
        async let concertsShown: Void = load(for: request, into: { $0.concerts = $1 }) { [archive] in
            filter != nil ? [] : try await archive.concerts(matching: text)
        }
        async let recordsShown: Void = load(for: request, into: { $0.records = $1 }) { [archive] in
            filter != nil ? [] : try await archive.records(matching: text)
        }
        async let famousShown: Void = load(for: request, into: { $0.famousSongs = $1 }) { [apple] in
            try await Self.firstFound(searches) { try await apple.songs(matching: $0) }
        }
        _ = await (songsShown, listeningShown, albumsShown, concertsShown, recordsShown, famousShown)
    }

    func loadStations(named name: String, country: String?, force: Bool = false) async {
        let request = [name, country]
        if !force && radioRequest == request { return }
        radioRequest = request
        stations = .loading
        let result = await Self.content { [radio] in try await radio.stations(named: name, country: country) }
        guard radioRequest == request else { return }
        guard let result else { radioRequest = nil; return }
        stations = result
    }

    func tracks(of album: OnlineAlbum) async throws -> [OnlineTrack] {
        try await archive.tracks(of: album)
    }

    private func load<Item: Sendable & Equatable>(
        for request: MusicRequest,
        into show: @MainActor @Sendable (OnlineBrowser, Content<Item>) -> Void,
        _ items: @Sendable () async throws -> [Item]
    ) async {
        let content = await Self.content(items)
        // A newer search has started in the meantime.
        guard musicRequest == request else { return }
        // The view cancelled the request: it must be made again next time.
        guard let content else { musicRequest = nil; return }
        show(self, content)
    }

    /// Songs whose name or artist contains every word of the search come first.
    static func matchesFirst(for text: String, in songs: [OnlineTrack]) -> [OnlineTrack] {
        let fits = songs.map { contains(query: text, in: "\($0.artist) \($0.title)") }
        return zip(songs, fits).filter(\.1).map(\.0) + zip(songs, fits).filter { !$0.1 }.map(\.0)
    }

    nonisolated static func contains(query text: String, in name: String) -> Bool {
        query(text).split(separator: " ").allSatisfy { name.localizedStandardContains($0) }
    }

    /// `nil` when the request was cancelled.
    nonisolated private static func content<Item: Sendable & Equatable>(
        _ load: @Sendable () async throws -> [Item]
    ) async -> Content<Item>? {
        do {
            return .loaded(try await load())
        } catch is CancellationError {
            return nil
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// The search itself, then shorter ones for when it finds nothing. A song recognized by its
    /// sound often has a name or a singer that a catalogue writes differently, for example a cover.
    nonisolated static func searches(for text: String) -> [String] {
        let plain = text.replacing(#/\s*[(\[][^)\]]*[)\]]/#, with: "")
        let name = plain.replacingOccurrences(of: " — ", with: " – ").replacingOccurrences(of: " - ", with: " – ")
            .components(separatedBy: " – ")[0]
        var seen: Set<String> = []
        return [text, plain, name].map(query).filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    nonisolated private static func firstFound<Item: Sendable>(
        _ searches: [String], _ find: @Sendable (String) async throws -> [Item]
    ) async throws -> [Item] {
        for search in searches {
            let found = try await find(search)
            if !found.isEmpty { return found }
        }
        return []
    }

    /// The dash between artist and title means "without" in some search languages.
    nonisolated static func query(_ text: String) -> String {
        text.components(separatedBy: CharacterSet(charactersIn: "–—"))
            .joined(separator: " ")
            .replacingOccurrences(of: " - ", with: " ")
            .split(separator: " ").joined(separator: " ")
    }
}
