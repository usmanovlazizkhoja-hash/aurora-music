import Foundation
import Observation
import SwiftData

/// Keeps the playlists, favourites and stations in the user's account, and brings them back on a
/// new iPhone. An account that already has some is not overwritten before the user has chosen.
@MainActor
@Observable
final class LibrarySync {
    /// What the account holds, or `nil` when it is empty or not known yet.
    private(set) var stored: LibraryBackup?
    private(set) var savedAt: Date?
    private(set) var isBusy = false
    var problem: String?
    /// This iPhone and the account belong together, so changes are saved without asking.
    private(set) var isLinked: Bool {
        didSet { defaults.set(isLinked, forKey: Self.linkedKey) }
    }
    /// Songs of the account that have not arrived on this iPhone yet.
    private(set) var awaited: Set<String> {
        didSet { defaults.set(Array(awaited), forKey: Self.awaitedKey) }
    }

    @ObservationIgnored private let account: AuroraAccount
    @ObservationIgnored private let backups: FirestoreBackups?
    @ObservationIgnored private let audius: AudiusCatalog
    @ObservationIgnored private let downloads: DownloadManager
    @ObservationIgnored private let stations: FavoriteStations
    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private let defaults: UserDefaults
    private static let linkedKey = "aurora.sync.linked"
    private static let awaitedKey = "aurora.sync.awaited"

    var isAvailable: Bool { backups != nil }

    init(
        account: AuroraAccount, backups: FirestoreBackups?, http: any HTTPClient, downloads: DownloadManager,
        stations: FavoriteStations, context: ModelContext, defaults: UserDefaults = .standard
    ) {
        self.account = account
        self.backups = backups
        self.downloads = downloads
        self.stations = stations
        self.context = context
        self.defaults = defaults
        audius = AudiusCatalog(client: http)
        isLinked = defaults.bool(forKey: Self.linkedKey)
        awaited = Set(defaults.stringArray(forKey: Self.awaitedKey) ?? [])
        account.onForget = { [weak self] in self?.unlink() }
        account.beforeDelete = { session in try await backups?.delete(for: session) }
    }

    /// Looks into the account. An empty one is filled at once.
    func refresh() async {
        await run { backups, session in
            if let found = try await backups.load(for: session), !found.backup.isEmpty {
                self.stored = found.backup
                self.savedAt = found.date
            } else {
                try await self.store(in: backups, session)
            }
        }
    }

    /// Saves changes when there are any. Called when AURORA leaves the screen.
    func saveIfLinked() async {
        guard isLinked, account.isSignedIn else { return }
        await run { backups, session in
            let library = try self.current()
            if self.stored != library { try await self.store(in: backups, session) }
        }
    }

    /// Replaces what the account holds by what is on this iPhone.
    func save() async {
        await run { backups, session in try await self.store(in: backups, session) }
    }

    /// Downloads the songs of the account and rebuilds favourites and playlists. What is already
    /// on this iPhone stays.
    func restore() async {
        await run { backups, session in
            guard let found = try await backups.load(for: session) else { return }
            let backup = found.backup
            let tracks = try await self.tracks(for: backup.songs)
            self.stored = backup
            self.savedAt = found.date
            self.awaited = Set(backup.songs.map(\.id))
            self.isLinked = true
            for station in backup.stations.reversed() where !self.stations.contains(station) { self.stations.toggle(station) }
            self.downloads.markFavorites(Set(backup.songs.filter(\.isFavorite).map(\.id)))
            for list in backup.playlists {
                self.downloads.save(list.songs.compactMap { tracks[$0] }, asPlaylist: list.name)
            }
            self.downloads.save(backup.songs.compactMap { tracks[$0.id] })
            try self.noteArrivals()
        }
    }

    /// The library as an account keeps it.
    func current() throws -> LibraryBackup {
        let saved = try context.fetch(FetchDescriptor<Track>(
            predicate: #Predicate { $0.onlineID != nil }, sortBy: [SortDescriptor(\.dateAdded)]
        ))
        let playlists = try context.fetch(FetchDescriptor<Playlist>(sortBy: [SortDescriptor(\.createdAt)]))
        return LibraryBackup(
            songs: saved.compactMap { track in
                track.onlineID.map {
                    LibraryBackup.Song(
                        id: $0, title: track.title, artist: track.artist, album: track.album, duration: track.duration,
                        page: track.sourcePage, license: track.license, isFavorite: track.isFavorite
                    )
                }
            },
            playlists: playlists.compactMap { list in
                let songs = list.orderedTracks.compactMap(\.onlineID)
                return songs.isEmpty ? nil : LibraryBackup.List(name: list.name, songs: songs)
            },
            stations: stations.stations
        )
    }

    private func store(in backups: FirestoreBackups, _ session: AccountSession) async throws {
        try noteArrivals()
        var backup = try current()
        if !awaited.isEmpty, let earlier = try await backups.load(for: session)?.backup {
            backup = backup.keeping(awaited, of: earlier)
        }
        try await backups.save(backup, for: session)
        stored = backup
        savedAt = .now
        isLinked = true
    }

    private func noteArrivals() throws {
        guard !awaited.isEmpty else { return }
        let saved = try context.fetch(FetchDescriptor<Track>(predicate: #Predicate { $0.onlineID != nil }))
        awaited.subtract(saved.compactMap(\.onlineID))
    }

    /// Audius is asked again, because an author may have taken a song or its download back.
    private func tracks(for songs: [LibraryBackup.Song]) async throws -> [String: OnlineTrack] {
        var tracks: [String: OnlineTrack] = [:]
        for song in songs { tracks[song.id] = song.archiveTrack }
        let ids = songs.filter { $0.id.hasPrefix("audius:") }.map { String($0.id.dropFirst("audius:".count)) }
        for track in try await audius.tracks(ids: ids) { tracks[track.id] = track }
        return tracks
    }

    private func run(_ work: @MainActor (FirestoreBackups, AccountSession) async throws -> Void) async {
        guard let backups, account.isSignedIn, !isBusy else { return }
        isBusy = true
        problem = nil
        defer { isBusy = false }
        do {
            try await work(backups, try await account.currentSession())
        } catch is CancellationError {
            return
        } catch {
            problem = error.localizedDescription
        }
    }

    private func unlink() {
        stored = nil
        savedAt = nil
        problem = nil
        isLinked = false
        awaited = []
    }
}
