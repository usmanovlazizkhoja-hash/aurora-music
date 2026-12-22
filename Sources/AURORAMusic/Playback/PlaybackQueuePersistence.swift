import Foundation

/// Versioned, value-only representation of the playback state that survives relaunches.
struct PlaybackQueueSnapshot: Codable, Equatable, Sendable {
    static let currentVersion = 1

    let version: Int
    let tracks: [PlayableTrack]
    let currentTrackID: UUID?
    let queueIndex: Int?
    let shuffleEnabled: Bool
    let repeatMode: RepeatMode
    let currentTime: TimeInterval

    init(
        tracks: [PlayableTrack],
        currentTrackID: UUID?,
        queueIndex: Int?,
        shuffleEnabled: Bool,
        repeatMode: RepeatMode,
        currentTime: TimeInterval
    ) {
        version = Self.currentVersion
        self.tracks = tracks
        self.currentTrackID = currentTrackID
        self.queueIndex = queueIndex
        self.shuffleEnabled = shuffleEnabled
        self.repeatMode = repeatMode
        self.currentTime = max(0, currentTime)
    }

    /// iOS may move the app's container on update, so absolute URLs saved by an earlier
    /// launch cannot be trusted; only the file names are stable.
    func relocated(to musicDirectory: URL) -> PlaybackQueueSnapshot {
        PlaybackQueueSnapshot(
            tracks: tracks.map { $0.relocated(to: musicDirectory) },
            currentTrackID: currentTrackID,
            queueIndex: queueIndex,
            shuffleEnabled: shuffleEnabled,
            repeatMode: repeatMode,
            currentTime: currentTime
        )
    }
}

@MainActor
protocol PlaybackQueuePersisting {
    func load() -> PlaybackQueueSnapshot?
    func save(_ snapshot: PlaybackQueueSnapshot)
    func clear()
}

/// UserDefaults is suitable here because the snapshot contains queue metadata only,
/// never audio bytes. The format is versioned so future migrations are explicit.
@MainActor
final class UserDefaultsPlaybackQueuePersistence: PlaybackQueuePersisting {
    private let defaults: UserDefaults
    private let key: String
    private let musicDirectory: URL?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    /// - Parameter musicDirectory: The library folder of this launch. Loaded tracks are
    ///   resolved inside it; pass `nil` to keep the saved URLs unchanged.
    init(
        defaults: UserDefaults = .standard,
        key: String = "aurora.playback.queue.v1",
        musicDirectory: URL? = nil
    ) {
        self.defaults = defaults
        self.key = key
        self.musicDirectory = musicDirectory
    }

    func load() -> PlaybackQueueSnapshot? {
        guard let data = defaults.data(forKey: key),
              let snapshot = try? decoder.decode(PlaybackQueueSnapshot.self, from: data),
              snapshot.version == PlaybackQueueSnapshot.currentVersion else {
            return nil
        }
        return musicDirectory.map { snapshot.relocated(to: $0) } ?? snapshot
    }

    func save(_ snapshot: PlaybackQueueSnapshot) {
        guard let data = try? encoder.encode(snapshot) else { return }
        defaults.set(data, forKey: key)
    }

    func clear() {
        defaults.removeObject(forKey: key)
    }
}
