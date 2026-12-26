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
    /// By country; the world's list has an empty name.
    private var charts: [String: Content<CatalogSong>] = [:]
    private var hitLists: [HitList: Content<CatalogSong>] = [:]
    private var newHitLists: [HitList: [CatalogSong]] = [:]
    private var freeAlbumLists: [HitList: [OnlineAlbum]] = [:]

    @ObservationIgnored private let audius: AudiusCatalog
    @ObservationIgnored private let archive: ArchiveCatalog
    @ObservationIgnored private let radio: RadioCatalog
    @ObservationIgnored private let apple: AppleCatalog
    /// The request whose results are shown or awaited; `nil` before the first one.
    @ObservationIgnored private var musicRequest: MusicRequest?
    @ObservationIgnored private var radioRequest: [String]?
    @ObservationIgnored private var loadedAt: [String: Date] = [:]

    private struct MusicRequest: Equatable {
        let text: String
        let genre: MusicGenre?
    }

    init(client: any HTTPClient) {
        audius = AudiusCatalog(client: client)
        archive = ArchiveCatalog(client: client)
        radio = RadioCatalog(client: client)
        apple = AppleCatalog(client: client)
    }

    /// Searches for `text`, or loads suggestions when it is empty. `genre` narrows the
    /// suggestions only. Repeating a request that has succeeded does nothing unless `force` is set.
    func loadMusic(matching text: String, genre: MusicGenre? = nil, force: Bool = false) async {
        let (text, searches) = (Self.query(text), Self.searches(for: text))
        let genre = text.isEmpty ? genre : nil
        let filter = genre?.filter
        let request = MusicRequest(text: text, genre: genre)
        if !force && musicRequest == request { return }
        musicRequest = request
        songs = .loading
        listening = .loading
        albums = .loading
        // Concerts and old records are not sorted by genre.
        concerts = filter == nil ? .loading : .loaded([])
        records = filter == nil ? .loading : .loaded([])
        famousSongs = text.isEmpty ? .loaded([]) : .loading

        // Each part is shown as soon as its source has answered.
        async let songsShown: Void = load(for: request, into: { $0.songs = $1 }) { [audius] in
            if text.isEmpty { return try await audius.popularSavable(filter) }
            return try await Self.firstFound(searches) { search in
                let found = try await audius.search(search, savable: true)
                // A shorter search brings many other songs: only those with these words are meant.
                return search == text ? found : found.filter { Self.contains(query: search, in: "\($0.artist) \($0.title)") }
            }
        }
        async let listeningShown: Void = load(for: request, into: { $0.listening = $1 }) { [audius] in
            let found = if text.isEmpty {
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

    /// - Parameter countries: Two-letter codes; empty for the whole world.
    func loadStations(named name: String, countries: [String], force: Bool = false) async {
        let request = [name] + countries
        if !force && radioRequest == request { return }
        radioRequest = request
        stations = .loading
        let result = await Self.content { [radio] in try await radio.stations(named: name, countries: countries) }
        guard radioRequest == request else { return }
        guard let result else { radioRequest = nil; return }
        stations = result
    }

    /// Countries to choose from, those whose radio is free first.
    static func countries(own: String? = Locale.current.region?.identifier) -> [String] {
        let free = freeCountries(own: own)
        return free + ["KZ", "TR", "US", "GB", "DE", "FR"].filter { !free.contains($0) }
    }

    /// The radio of these countries needs no AURORA Pro: the user's own, Russia and Uzbekistan.
    static func freeCountries(own: String? = Locale.current.region?.identifier) -> [String] {
        let common = ["RU", "UZ"]
        guard let own = homeCountry(own) else { return common }
        return [own] + common.filter { $0 != own }
    }

    /// The countries whose stations are shown; empty means the whole world.
    static func radioCountries(
        chosen: String?, isPro: Bool, own: String? = Locale.current.region?.identifier
    ) -> [String] {
        if isPro { return chosen.map { [$0] } ?? [] }
        let free = freeCountries(own: own)
        guard let chosen, free.contains(chosen) else { return free }
        return [chosen]
    }

    /// The user's own country when iOS knows it, otherwise the whole world.
    static func homeCountry(_ own: String? = Locale.current.region?.identifier) -> String? {
        own?.count == 2 ? own : nil
    }

    func chart(of country: String?) -> Content<CatalogSong> { charts[country ?? ""] ?? .loading }

    /// Loads the most popular songs of a country, or of the world, and again when they are older than six hours.
    func loadChart(of country: String?, force: Bool = false) async {
        let name = country ?? ""
        if !force, case .loaded = charts[name], isFresh("chart:\(name)") { return }
        let before = charts[name]
        if before?.items.isEmpty ?? true { charts[name] = .loading }
        let answer = await Self.content { [apple] in
            if let country { try await apple.chart(in: country) } else { try await apple.worldChart() }
        }
        guard let answer else {
            // Cancelled: the next visit starts again.
            if case .loading = charts[name] { charts[name] = before }
            return
        }
        // An older list, or the one that another screen received meanwhile, is better than an error.
        if case .failed = answer, case .loaded = charts[name] { return }
        if case .loaded = answer { loadedAt["chart:\(name)"] = .now }
        charts[name] = answer
    }

    func hits(of list: HitList) -> Content<CatalogSong> {
        switch list.source {
        case let .chart(country): chart(of: country)
        case .artists: hitLists[list] ?? .loading
        }
    }

    /// Songs of the last twelve months. Empty for a chart, which is new by itself.
    func newHits(of list: HitList) -> [CatalogSong] { newHitLists[list] ?? [] }

    /// Albums that go with a list and can be downloaded.
    func freeAlbums(of list: HitList) -> [OnlineAlbum] { freeAlbumLists[list] ?? [] }

    /// Loads the songs of a list, and again when they are older than six hours.
    func loadHits(of list: HitList, force: Bool = false) async {
        async let albumsShown: Void = loadFreeAlbums(of: list)
        switch list.source {
        case let .chart(country): await loadChart(of: country, force: force)
        case let .artists(artists, country): await loadHits(of: list, artists: artists, country: country, force: force)
        }
        await albumsShown
    }

    private func loadHits(of list: HitList, artists: [Int], country: String, force: Bool) async {
        if !force, case .loaded = hitLists[list], isFresh("hits:\(list.rawValue)") { return }
        let before = hitLists[list]
        if hitLists[list]?.items.isEmpty ?? true { hitLists[list] = .loading }
        let year = Calendar.current.date(byAdding: .year, value: -1, to: .now) ?? .now
        // The new songs only add to the list, so an error leaves them out.
        async let recent = try? await apple.newSongs(ofArtists: artists, country: country, since: year)
        let answer = await Self.content { [apple] in
            let songs = try await apple.topSongs(ofArtists: artists, country: country)
            guard !songs.isEmpty else { throw OnlineError.unavailable(service: "Apple") }
            return songs
        }
        let new = await recent
        guard let answer else {
            // Cancelled: the next visit starts again.
            hitLists[list] = before
            return
        }
        if case .failed = answer, case .loaded = hitLists[list] { return }
        if case .loaded = answer { loadedAt["hits:\(list.rawValue)"] = .now }
        if let new { newHitLists[list] = new }
        let shown = Set((newHitLists[list] ?? []).map(\.id))
        hitLists[list] = if case let .loaded(songs) = answer { .loaded(songs.filter { !shown.contains($0.id) }) } else { answer }
    }

    private func loadFreeAlbums(of list: HitList) async {
        guard freeAlbumLists[list] == nil, !list.freeAlbums.isEmpty else { return }
        if let albums = try? await archive.albums(withIDs: list.freeAlbums) { freeAlbumLists[list] = albums }
    }

    /// The app can stay open for days, but popular songs change.
    private func isFresh(_ name: String) -> Bool {
        loadedAt[name].map { Date.now.timeIntervalSince($0) < 6 * 3600 } ?? false
    }

    /// `nil` when the request was cancelled.
    func songs(of collection: MusicCollection) async -> Content<OnlineTrack>? {
        await Self.content { [audius] in
            switch collection {
            case .week: return MusicCollection.arranged(try await audius.hits(ofAllTime: false), savableFirst: false)
            case .allTime: return MusicCollection.arranged(try await audius.hits(ofAllTime: true), savableFirst: false)
            case .newTalents: return MusicCollection.arranged(try await audius.newTalents(), savableFirst: false)
            case let .mood(mood): return try await Self.songs(for: mood.filter, in: audius)
            case let .genre(genre): return try await Self.songs(for: genre.filter, in: audius)
            }
        }
    }

    nonisolated private static func songs(for filter: MusicFilter, in audius: AudiusCatalog) async throws -> [OnlineTrack] {
        async let savable = audius.popularSavable(filter)
        async let popular = audius.popular(filter)
        return MusicCollection.arranged(try await savable + popular, savableFirst: true)
    }

    /// Albums that fit a mood or genre. They only add to the songs, so an error leaves them out.
    func albums(of collection: MusicCollection) async -> [OnlineAlbum] {
        let filter: MusicFilter
        switch collection {
        case let .mood(mood): filter = mood.filter
        case let .genre(genre): filter = genre.filter
        case .allTime, .week, .newTalents: return []
        }
        return (try? await archive.albums(matching: "", filter: filter)) ?? []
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
