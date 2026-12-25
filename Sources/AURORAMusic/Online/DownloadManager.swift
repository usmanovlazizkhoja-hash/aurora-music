import Foundation
import Observation
import SwiftData

/// Saves online songs into the library. Songs that are on their way are remembered, so that the
/// rest of an album is loaded even if the app was closed meanwhile.
@MainActor
@Observable
final class DownloadManager {
    enum State: Equatable, Sendable {
        case waiting
        /// The loaded share from 0 to 1.
        case downloading(Double)
        case finished
        case failed(String)
    }

    /// Songs that are saved, being saved or could not be saved, by `OnlineTrack.id`.
    private(set) var states: [String: State] = [:]
    /// Called after a song was added to the library.
    @ObservationIgnored var onSaved: (@MainActor () -> Void)?

    /// Songs that are not in the library yet, in the order they were asked for.
    @ObservationIgnored private var pending: [OnlineTrack] = [] {
        didSet { remember() }
    }
    /// Playlists whose songs are still on their way.
    private struct Wish: Codable {
        let playlist: UUID
        /// All songs of the playlist in their order, by `OnlineTrack.id`.
        let order: [String]
        var missing: Set<String>
    }

    @ObservationIgnored private var wishes: [Wish] = [] {
        didSet { rememberWishes() }
    }
    @ObservationIgnored private var jobs: [String: Task<Void, Never>] = [:]
    /// Files are added one after another, so that equal ones are noticed.
    @ObservationIgnored private var lastImport: Task<Void, Never>?
    @ObservationIgnored private let downloader: any FileDownloading
    @ObservationIgnored private let client: any HTTPClient
    @ObservationIgnored private let libraryStore: LibraryStore
    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private let defaults: UserDefaults
    private static let pendingKey = "aurora.downloads.pending"
    private static let wishesKey = "aurora.downloads.playlists"
    private static let favoritesKey = "aurora.downloads.favorites"
    /// Songs that become favourites when they arrive, by `OnlineTrack.id`.
    @ObservationIgnored private var awaitedFavorites: Set<String> = [] {
        didSet { defaults.set(Array(awaitedFavorites), forKey: Self.favoritesKey) }
    }

    init(
        downloader: any FileDownloading,
        client: any HTTPClient,
        libraryStore: LibraryStore,
        context: ModelContext,
        defaults: UserDefaults = .standard
    ) {
        self.downloader = downloader
        self.client = client
        self.libraryStore = libraryStore
        self.context = context
        self.defaults = defaults
        refresh()
        wishes = rememberedWishes()
        awaitedFavorites = Set(defaults.stringArray(forKey: Self.favoritesKey) ?? [])
        fillPlaylists()
        save(remembered())
    }

    /// Ends when nothing is on its way; `nil` when nothing is.
    var worker: Task<Void, Never>? {
        guard !jobs.isEmpty else { return nil }
        let jobs = Array(jobs.values)
        return Task { for job in jobs { await job.value } }
    }

    /// Gives songs that arrived in the background the time to get into the library.
    func finish(within limit: Duration) async {
        let end = ContinuousClock.now + limit
        while !jobs.isEmpty, ContinuousClock.now < end, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// Compares with the library: songs may have been saved earlier or deleted since.
    func refresh() {
        let saved: [Track]
        do {
            saved = try context.fetch(FetchDescriptor<Track>(predicate: #Predicate { $0.onlineID != nil }))
        } catch {
            AppLog.library.error("Saved songs could not be read: \(error.localizedDescription, privacy: .public)")
            return
        }
        let ids = Set(saved.compactMap(\.onlineID))
        var updated = states.filter { $0.value != .finished || ids.contains($0.key) }
        for id in ids { updated[id] = .finished }
        if updated != states { states = updated }
    }

    /// Ignores songs that may not be kept, are already saved or are on their way.
    func save(_ tracks: [OnlineTrack]) {
        for track in tracks where track.downloadURL != nil {
            switch states[track.id] {
            case .waiting, .downloading: continue
            // A finished song may have been deleted from the library since.
            case .finished, .failed, nil: break
            }
            guard !isInLibrary(track) else { states[track.id] = .finished; continue }
            states[track.id] = .waiting
            pending.append(track)
            jobs[track.id] = Task { await load(track) }
        }
    }

    /// Saves the songs and collects them in a playlist, which is created when there is none of
    /// this name. Songs that are already in the library join it at once.
    func save(_ tracks: [OnlineTrack], asPlaylist name: String?) {
        if let name { wish(for: tracks.filter { $0.downloadURL != nil }.map(\.id), in: name) }
        save(tracks)
    }

    /// Marks songs as favourites, now or when they arrive.
    func markFavorites(_ ids: Set<String>) {
        awaitedFavorites.formUnion(ids)
        fillPlaylists()
    }

    private func wish(for ids: [String], in name: String) {
        guard !ids.isEmpty else { return }
        do {
            let playlist: Playlist
            if let known = try context.fetch(FetchDescriptor<Playlist>(predicate: #Predicate { $0.name == name })).first {
                playlist = known
            } else {
                playlist = Playlist(name: name)
                context.insert(playlist)
                try context.save()
            }
            let id = playlist.id
            wishes.removeAll { $0.playlist == id }
            wishes.append(Wish(playlist: id, order: ids, missing: Set(ids)))
            fillPlaylists()
        } catch {
            context.rollback()
            AppLog.library.error("A playlist was not created: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Puts songs that have reached the library into the playlists and favourites that wait for them.
    private func fillPlaylists() {
        guard !wishes.isEmpty || !awaitedFavorites.isEmpty else { return }
        do {
            let playlists = try context.fetch(FetchDescriptor<Playlist>())
            let saved = try context.fetch(FetchDescriptor<Track>(predicate: #Predicate { $0.onlineID != nil }))
            var rest: [Wish] = []
            // A playlist the user has deleted waits for nothing.
            for var wish in wishes {
                guard let playlist = playlists.first(where: { $0.id == wish.playlist }) else { continue }
                for track in saved {
                    guard let id = track.onlineID, wish.missing.remove(id) != nil else { continue }
                    playlist.add(track, following: wish.order)
                }
                if !wish.missing.isEmpty { rest.append(wish) }
            }
            var favorites = awaitedFavorites
            for track in saved {
                if let id = track.onlineID, favorites.remove(id) != nil { track.isFavorite = true }
            }
            try context.save()
            wishes = rest
            awaitedFavorites = favorites
        } catch {
            context.rollback()
            AppLog.library.error("A playlist was not filled: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func rememberWishes() {
        do {
            defaults.set(try JSONEncoder().encode(wishes), forKey: Self.wishesKey)
        } catch {
            AppLog.online.error("Playlists could not be remembered: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func rememberedWishes() -> [Wish] {
        guard let data = defaults.data(forKey: Self.wishesKey) else { return [] }
        return (try? JSONDecoder().decode([Wish].self, from: data)) ?? []
    }

    /// Takes back songs whose download has not begun. Those being downloaded are finished.
    func cancelWaiting(_ tracks: [OnlineTrack]) {
        for track in tracks where states[track.id] == .waiting {
            states[track.id] = nil
            jobs.removeValue(forKey: track.id)?.cancel()
            pending.removeAll { $0.id == track.id }
        }
    }

    private func remember() {
        do {
            defaults.set(try JSONEncoder().encode(pending), forKey: Self.pendingKey)
        } catch {
            AppLog.online.error("Downloads could not be remembered: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func remembered() -> [OnlineTrack] {
        guard let data = defaults.data(forKey: Self.pendingKey) else { return [] }
        do {
            return try JSONDecoder().decode([OnlineTrack].self, from: data)
        } catch {
            AppLog.online.error("Remembered downloads could not be read: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    private func isInLibrary(_ track: OnlineTrack) -> Bool {
        let id: String? = track.id
        let count = try? context.fetchCount(FetchDescriptor<Track>(predicate: #Predicate { $0.onlineID == id }))
        return (count ?? 0) > 0
    }

    private func load(_ track: OnlineTrack) async {
        guard !Task.isCancelled, let address = track.downloadURL else { return }
        let result: Result<DownloadedFile, any Error>
        do {
            result = .success(try await downloader.download(from: address) { [weak self] share in
                Task { @MainActor in self?.advance(track.id, to: share) }
            })
        } catch {
            result = .failure(error)
        }
        // Taken back: another download of the same song may have begun since.
        guard !Task.isCancelled else {
            if case let .success(file) = result { try? FileManager.default.removeItem(at: file.url) }
            return
        }
        states[track.id] = .downloading(1)
        let earlier = lastImport
        let step = Task {
            await earlier?.value
            await add(result, as: track)
        }
        lastImport = step
        await step.value
    }

    private func add(_ result: Result<DownloadedFile, any Error>, as track: OnlineTrack) async {
        do {
            try await importFile(result.get(), as: track)
            states[track.id] = .finished
            fillPlaylists()
            onSaved?()
        } catch {
            AppLog.online.error("A song was not saved: \(error.localizedDescription, privacy: .public)")
            states[track.id] = .failed(error.localizedDescription)
        }
        jobs[track.id] = nil
        pending.removeAll { $0.id == track.id }
    }

    /// Reports arrive late and out of order; the interface needs whole percents only.
    private func advance(_ id: String, to share: Double) {
        switch states[id] {
        case .waiting: states[id] = .downloading(share)
        case let .downloading(shown) where share - shown >= 0.01: states[id] = .downloading(share)
        default: break
        }
    }

    private func importFile(_ download: DownloadedFile, as track: OnlineTrack) async throws {
        defer { try? FileManager.default.removeItem(at: download.url) }
        let named = try Self.addExtension(to: download)
        defer { try? FileManager.default.removeItem(at: named) }
        var artwork: Data?
        if let cover = track.artworkURL { artwork = try? await client.data(from: cover) }

        let details = LibraryStore.OnlineDetails(
            onlineID: track.id,
            title: track.title,
            artist: track.artist,
            album: track.album,
            trackNumber: track.trackNumber,
            sourcePage: track.pageURL?.absoluteString,
            license: track.license,
            artwork: artwork
        )
        try await libraryStore.importDownload(named, details: details, into: context)
    }

    /// iOS recognises audio by the file extension, which a downloaded file does not have.
    private static func addExtension(to download: DownloadedFile) throws -> URL {
        let name = "\(UUID().uuidString).\(fileExtension(mimeType: download.mimeType, name: download.suggestedName))"
        let target = URL.temporaryDirectory.appending(path: name, directoryHint: .notDirectory)
        try FileManager.default.moveItem(at: download.url, to: target)
        return target
    }

    static func fileExtension(mimeType: String?, name: String?) -> String {
        switch mimeType?.lowercased() {
        case "audio/mpeg", "audio/mp3": return "mp3"
        case "audio/mp4", "audio/x-m4a", "audio/aac", "audio/m4a": return "m4a"
        case "audio/wav", "audio/x-wav", "audio/vnd.wave", "audio/wave": return "wav"
        case "audio/flac", "audio/x-flac": return "flac"
        case "audio/aiff", "audio/x-aiff": return "aiff"
        default:
            let suffix = (name.map { $0 as NSString }?.pathExtension ?? "").lowercased()
            return ["mp3", "m4a", "wav", "flac", "aiff", "aif"].contains(suffix) ? suffix : "mp3"
        }
    }
}
