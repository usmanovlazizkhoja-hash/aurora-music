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
    private(set) var famousSongs: Content<CatalogSong> = .loaded([])
    private(set) var stations: Content<OnlineTrack> = .loading

    @ObservationIgnored private let audius: AudiusCatalog
    @ObservationIgnored private let archive: ArchiveCatalog
    @ObservationIgnored private let radio: RadioCatalog
    @ObservationIgnored private let apple: AppleCatalog
    /// The request whose results are shown or awaited; `nil` before the first one.
    @ObservationIgnored private var musicRequest: String?
    @ObservationIgnored private var radioRequest: [String?]?

    init(client: any HTTPClient) {
        audius = AudiusCatalog(client: client)
        archive = ArchiveCatalog(client: client)
        radio = RadioCatalog(client: client)
        apple = AppleCatalog(client: client)
    }

    /// Searches for `text`, or loads suggestions when it is empty. Repeating a request that
    /// has succeeded does nothing unless `force` is set.
    func loadMusic(matching text: String, force: Bool = false) async {
        let text = Self.query(text)
        if !force && musicRequest == text { return }
        musicRequest = text
        songs = .loading
        albums = .loading
        famousSongs = text.isEmpty ? .loaded([]) : .loading

        async let songs = Self.content { [audius] in
            try await text.isEmpty ? audius.trending() : audius.search(text)
        }
        async let albums = Self.content { [archive] in try await archive.albums(matching: text) }
        async let famous = Self.content { [apple] in
            text.isEmpty ? [] : try await apple.songs(matching: text)
        }
        show(await songs, in: \.songs, for: text)
        show(await albums, in: \.albums, for: text)
        show(await famous, in: \.famousSongs, for: text)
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
        for request: String
    ) {
        // A newer search has started in the meantime.
        guard musicRequest == request else { return }
        // The view cancelled the request: it must be made again next time.
        guard let content else { musicRequest = nil; return }
        self[keyPath: target] = content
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
