import Foundation
@testable import AURORAMusic

struct FakeError: Error, LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Deterministic `PlaybackEngine` for controller tests. Mirrors the real engine's
/// contract: a superseded `load(_:)` throws `CancellationError` and installs nothing.
@MainActor
final class FakePlaybackEngine: PlaybackEngine {
    var onEvent: (@MainActor (PlaybackEngineEvent) -> Void)?

    private(set) var isPlaying = false
    var currentTime: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    var rate: Float = 1
    var audioSettings = AudioSettings()

    // Configuration
    var loadError: Error?
    /// Tracks that fail to load while others succeed.
    var brokenTrackIDs: Set<UUID> = []
    var durationOnLoad: TimeInterval = 200
    var playSucceeds = true
    /// When `true`, `load(_:)` suspends until `completePendingLoad(for:)` is called.
    var holdsLoads = false

    // Recorded interactions
    private(set) var loadedTrack: PlayableTrack?
    private(set) var loadRequests: [PlayableTrack] = []
    private(set) var playCallCount = 0
    private(set) var pauseCallCount = 0
    private(set) var stopCallCount = 0
    private(set) var seekRequests: [TimeInterval] = []
    private(set) var upcoming: PlayableTrack?
    private(set) var resetCallCount = 0

    private var token = 0
    private var pendingLoads: [(trackID: UUID, continuation: CheckedContinuation<Void, Never>)] = []
    var pendingLoadCount: Int { pendingLoads.count }

    func load(_ track: PlayableTrack) async throws {
        token += 1
        let myToken = token
        loadRequests.append(track)
        loadedTrack = nil
        upcoming = nil
        isPlaying = false
        currentTime = 0
        duration = 0

        if holdsLoads {
            await withCheckedContinuation { continuation in
                pendingLoads.append((trackID: track.id, continuation: continuation))
            }
        }

        guard myToken == token else { throw CancellationError() }
        if let loadError { throw loadError }
        if brokenTrackIDs.contains(track.id) {
            throw PlaybackError.fileNotFound(fileName: track.fileURL.lastPathComponent)
        }
        loadedTrack = track
        duration = durationOnLoad
    }

    func completePendingLoad(for track: PlayableTrack) {
        guard let index = pendingLoads.firstIndex(where: { $0.trackID == track.id }) else { return }
        pendingLoads.remove(at: index).continuation.resume()
    }

    func play() -> Bool {
        playCallCount += 1
        guard loadedTrack != nil, playSucceeds else { return false }
        isPlaying = true
        return true
    }

    func pause() {
        pauseCallCount += 1
        isPlaying = false
    }

    func stop() {
        stopCallCount += 1
        token += 1
        upcoming = nil
        loadedTrack = nil
        isPlaying = false
        currentTime = 0
        duration = 0
    }

    func seek(to time: TimeInterval) {
        seekRequests.append(time)
        currentTime = min(max(time, 0), duration)
    }

    func setUpcoming(_ track: PlayableTrack?) {
        guard loadedTrack != nil else { return }
        upcoming = track
    }

    func reset() {
        resetCallCount += 1
        stop()
    }

    // Simulations

    /// Moves on to the announced track, as a gapless engine does.
    func simulateAdvance() {
        guard let next = upcoming else { return }
        loadedTrack = next
        upcoming = nil
        currentTime = 0
        duration = durationOnLoad
        onEvent?(.advanced(to: next.id))
    }

    func simulateFinish(successfully: Bool) {
        isPlaying = false
        onEvent?(.finished(successfully: successfully))
    }

    func simulateDecodeError(_ reason: String) {
        onEvent?(.decodeError(reason: reason))
    }
}

@MainActor
final class FakeAudioSession: AudioSessionControlling {
    var activationError: Error?
    private(set) var activateCount = 0
    private(set) var deactivateCount = 0
    private(set) var invalidateCount = 0

    func activate() throws {
        activateCount += 1
        if let activationError { throw activationError }
    }

    func deactivate() {
        deactivateCount += 1
    }

    func invalidateConfiguration() {
        invalidateCount += 1
    }
}

@MainActor
final class FakeAudioSessionEvents: AudioSessionEventSource {
    private var handler: (@MainActor @Sendable (AudioSessionEvent) -> Void)?

    func start(handler: @escaping @MainActor @Sendable (AudioSessionEvent) -> Void) {
        self.handler = handler
    }

    func send(_ event: AudioSessionEvent) {
        handler?(event)
    }
}

@MainActor
final class FakeNowPlaying: NowPlayingInfoPublishing {
    private(set) var history: [NowPlayingInfo?] = []

    /// The most recently published value (`nil` if cleared or never published).
    var latest: NowPlayingInfo? { history.last ?? nil }

    func publish(_ info: NowPlayingInfo?) {
        history.append(info)
    }
}

@MainActor
final class FakeRemoteCommands: RemoteCommandRegistering {
    private var handler: (@MainActor @Sendable (RemoteCommand) -> Bool)?
    var isRegistered: Bool { handler != nil }

    func register(handler: @escaping @MainActor @Sendable (RemoteCommand) -> Bool) {
        self.handler = handler
    }

    /// Simulates the system delivering a remote command. Returns the handler's result.
    func send(_ command: RemoteCommand) -> Bool {
        handler?(command) ?? false
    }
}


@MainActor
final class FakePlaybackQueuePersistence: PlaybackQueuePersisting {
    private(set) var snapshot: PlaybackQueueSnapshot?

    func load() -> PlaybackQueueSnapshot? { snapshot }
    func save(_ snapshot: PlaybackQueueSnapshot) { self.snapshot = snapshot }
    func clear() { snapshot = nil }
}

/// A controller wired to fakes.
@MainActor
struct PlayerHarness {
    let engine: FakePlaybackEngine
    let session: FakeAudioSession
    let sessionEvents: FakeAudioSessionEvents
    let nowPlaying: FakeNowPlaying
    let remote: FakeRemoteCommands
    let queuePersistence: FakePlaybackQueuePersistence
    let controller: PlayerController

    init(progressUpdateInterval: Duration? = nil) {
        engine = FakePlaybackEngine()
        session = FakeAudioSession()
        sessionEvents = FakeAudioSessionEvents()
        nowPlaying = FakeNowPlaying()
        remote = FakeRemoteCommands()
        queuePersistence = FakePlaybackQueuePersistence()
        controller = PlayerController(
            engine: engine,
            audioSession: session,
            sessionEvents: sessionEvents,
            nowPlaying: nowPlaying,
            remoteCommands: remote,
            queuePersistence: queuePersistence,
            progressUpdateInterval: progressUpdateInterval
        )
    }
}

extension PlayableTrack {
    static func fixture(
        title: String = "Test Track",
        artist: String = "Test Artist",
        album: String = "Test Album"
    ) -> PlayableTrack {
        PlayableTrack(
            id: UUID(),
            title: title,
            artist: artist,
            album: album,
            fileURL: URL(fileURLWithPath: "/tmp/\(title).m4a"),
            duration: 0
        )
    }
}

/// Polls `condition` on the main actor until it is true or `timeout` elapses.
@MainActor
func waitUntil(timeout: Duration = .seconds(2), _ condition: () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    while !condition() {
        if clock.now >= deadline { return false }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return true
}
