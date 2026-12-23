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

    private(set) var songs: Content<OnlineTrack> = .loading
    private(set) var albums: Content<OnlineAlbum> = .loading
    private(set) var concerts: Content<OnlineAlbum> = .loading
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
        let savable: Bool
    }

    init(client: any HTTPClient) {
        audius = AudiusCatalog(client: client)
        archive = ArchiveCatalog(client: client)
        radio = RadioCatalog(client: client)
        apple = AppleCatalog(client: client)
    }

    /// Searches for `text`, or loads suggestions of `genre` when it is empty. Repeating a request that
    /// has succeeded does nothing unless `force` is set.
    func loadMusic(matching text: String, genre: MusicGenre? = nil, savable: Bool = false, force: Bool = false) async {
        let text = Self.query(text)
        let genre = text.isEmpty ? genre : nil
        let request = MusicRequest(text: text, genre: genre, savable: savable)
        if !force && musicRequest == request { return }
        musicRequest = request
        songs = .loading
        albums = .loading
        // Concerts are not sorted by genre.
        concerts = genre == nil ? .loading : .loaded([])
        famousSongs = text.isEmpty ? .loaded([]) : .loading

        async let songs = Self.content { [audius] in
            try await text.isEmpty ? audius.trending(genre: genre, savable: savable) : audius.search(text, savable: savable)
        }
        async let albums = Self.content { [archive] in try await archive.albums(matching: text, genre: genre) }
        async let concerts = Self.content { [archive] in
            genre != nil ? [] : try await archive.concerts(matching: text)
        }
        async let famous = Self.content { [apple] in
            text.isEmpty ? [] : try await apple.songs(matching: text)
        }
        show(await songs, in: \.songs, for: request)
        show(await albums, in: \.albums, for: request)
        show(await concerts, in: \.concerts, for: request)
        show(await famous, in: \.famousSongs, for: request)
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

    private func show<Item>(
        _ content: Content<Item>?,
        in target: ReferenceWritableKeyPath<OnlineBrowser, Content<Item>>,
        for request: MusicRequest
    ) {
        // A newer search has started in the meantime.
        guard musicRequest == request else { return }
        // The view cancelled the request: it must be made again next time.
        guard let content else { musicRequest = nil; return }
        self[keyPath: target] = content
    }

    /// Songs whose name or artist contains every word of the search, at most five, and those that
    /// can be saved first.
    static func matches(for text: String, in songs: [OnlineTrack]) -> [OnlineTrack] {
        let found = songs.filter { contains(query: text, in: "\($0.artist) \($0.title)") }
        return Array((found.filter { $0.downloadURL != nil } + found.filter { $0.downloadURL == nil }).prefix(5))
    }

    static func contains(query text: String, in name: String) -> Bool {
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

    /// The dash between artist and title means "without" in some search languages.
    static func query(_ text: String) -> String {
        text.components(separatedBy: CharacterSet(charactersIn: "–—"))
            .joined(separator: " ")
            .replacingOccurrences(of: " - ", with: " ")
            .split(separator: " ").joined(separator: " ")
    }
}
