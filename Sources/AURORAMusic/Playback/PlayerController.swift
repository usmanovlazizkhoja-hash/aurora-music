import Foundation
import Observation

enum RepeatMode: String, CaseIterable, Codable, Sendable {
    case off, all, one
}

enum PlaybackStatus: Equatable, Sendable {
    /// No track is loaded.
    case idle
    /// A track has been requested and is being opened by the engine.
    case loading
    case playing
    /// A track is loaded (or awaiting reload after a media-services reset) and not playing.
    case paused
}

/// UI-facing playback state and the single coordinator of engine, audio session,
/// Now Playing and remote commands.
///
/// Invariants maintained by this type:
/// - `currentTrack == nil` if and only if `status == .idle`.
/// - A track appears in `queue` at most once; queueing it again moves it.
/// - After a failed load, nothing is playing, `currentTrack` is `nil` and
///   `playbackError` describes the failure. `queueIndex` is kept, so Next continues
///   from the failed track instead of restarting the queue.
/// - The audio session is activated only immediately before playback starts.
/// - Only the most recent `play(_:)` request can change state once its load completes.
@MainActor
@Observable
final class PlayerController {
    private(set) var status: PlaybackStatus = .idle
    private(set) var currentTrack: PlayableTrack?
    private(set) var queue: [PlayableTrack] = []
    private(set) var shuffleEnabled = false
    private(set) var repeatMode: RepeatMode = .off
    private(set) var queueIndex: Int?
    private(set) var currentTime: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var playbackError: PlaybackError?
    /// Playback speed, 1 being normal. Applies to every track until changed.
    private(set) var speed: Float = 1
    /// When the running sleep timer pauses playback; `nil` when no timer is running.
    private(set) var sleepTimerEnd: Date?
    /// `true` when playback must stop once the current track finishes.
    private(set) var sleepsAtEndOfTrack = false
    /// `true` after the user closed the player: nothing is shown, but the queue and the
    /// position remain until something is played.
    private(set) var isClosed = false
    private var isSceneActive = true

    static let availableSpeeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    var isPlaying: Bool { status == .playing }

    private let engine: any PlaybackEngine
    private let audioSession: any AudioSessionControlling
    private let sessionEvents: any AudioSessionEventSource
    private let nowPlaying: any NowPlayingInfoPublishing
    private let remoteCommands: any RemoteCommandRegistering
    private let progressUpdateInterval: Duration?
    private let queuePersistence: any PlaybackQueuePersisting

    @ObservationIgnored private var progressTask: Task<Void, Never>?
    /// Incremented by every operation that supersedes an in-flight load.
    @ObservationIgnored private var loadGeneration = 0
    /// `true` when playback was paused by an interruption (not by the user).
    @ObservationIgnored private var resumeAfterInterruption = false
    /// `true` after a media-services reset: the engine lost the item and must reload it.
    @ObservationIgnored private var needsReload = false
    /// Track identities, rather than queue indices, keep shuffle history stable when the
    /// current queue is reordered. History is intentionally session-local.
    @ObservationIgnored private var shuffleHistory: [UUID] = []
    @ObservationIgnored private var shuffleHistoryCursor: Int = -1
    /// Tracks chosen with "Play Next", most recent first. They take precedence over the
    /// random choice while shuffle is on; without shuffle, queue order already covers them.
    @ObservationIgnored private var playNextIDs: [UUID] = []
    /// The random choice announced to the engine, kept so that the same track is chosen
    /// when playback actually moves on.
    @ObservationIgnored private var plannedShuffleID: UUID?
    @ObservationIgnored private var sleepTask: Task<Void, Never>?
    /// Called with the track's id each time a track starts from its beginning.
    @ObservationIgnored var onTrackStarted: (@MainActor (UUID) -> Void)?
    /// Called when the sleep timer runs out, to stop playback this controller does not own.
    @ObservationIgnored var onSleepTimerFired: (@MainActor () -> Void)?
    /// The task started by the most recent asynchronous remote command or automatic
    /// advance. Exposed for tests.
    @ObservationIgnored private(set) var lastRemoteCommandTask: Task<Void, Never>?

    /// - Parameter progressUpdateInterval: How often `currentTime` is refreshed while
    ///   playing. Pass `nil` to disable periodic updates (unit tests call
    ///   `refreshProgress()` directly).
    init(
        engine: any PlaybackEngine,
        audioSession: any AudioSessionControlling,
        sessionEvents: any AudioSessionEventSource,
        nowPlaying: any NowPlayingInfoPublishing,
        remoteCommands: any RemoteCommandRegistering,
        queuePersistence: (any PlaybackQueuePersisting)? = nil,
        progressUpdateInterval: Duration? = .milliseconds(250)
    ) {
        self.engine = engine
        self.audioSession = audioSession
        self.sessionEvents = sessionEvents
        self.nowPlaying = nowPlaying
        self.remoteCommands = remoteCommands
        self.queuePersistence = queuePersistence ?? UserDefaultsPlaybackQueuePersistence()
        self.progressUpdateInterval = progressUpdateInterval

        engine.onEvent = { [weak self] event in
            self?.handleEngineEvent(event)
        }
        sessionEvents.start { [weak self] event in
            self?.handleSessionEvent(event)
        }
        remoteCommands.register { [weak self] command in
            self?.handleRemoteCommand(command) ?? false
        }
        restorePersistedQueue()
    }

    // MARK: - Transport

    /// Loads `track` and starts playing it, replacing whatever was playing.
    /// After closing the player, choosing the same track again continues where it stopped.
    func play(_ track: PlayableTrack, preservingShuffleHistory: Bool = false) async {
        if isClosed, status == .paused, currentTrack?.id == track.id {
            queueDidChange()
            await resume()
            return
        }
        _ = await startTrack(track, preservingShuffleHistory: preservingShuffleHistory)
    }

    private enum LoadOutcome {
        case loaded, failed, superseded
    }

    private func startTrack(_ track: PlayableTrack, preservingShuffleHistory: Bool) async -> LoadOutcome {
        let generation = beginNewLoad()
        isClosed = false
        stopProgressUpdates()
        // Not `stop()`: the engine fades out and `load(_:)` replaces the track.
        if engine.isPlaying { engine.pause() }
        needsReload = false
        resumeAfterInterruption = false

        if let index = queue.firstIndex(where: { $0.id == track.id }) {
            queueIndex = index
        } else {
            playNextIDs = []
            // Direct play requests (e.g. a single search result) still get a valid queue.
            queue = [track]
            queueIndex = 0
        }
        currentTrack = track
        playNextIDs.removeAll { $0 == track.id }
        if shuffleEnabled && !preservingShuffleHistory {
            shuffleHistory = [track.id]
            shuffleHistoryCursor = 0
        }
        status = .loading
        currentTime = 0
        duration = track.duration
        persistQueue()
        playbackError = nil
        publishNowPlaying()

        let outcome = await loadIntoEngine(track, generation: generation)
        guard outcome == .loaded else { return outcome }
        duration = engine.duration
        updateUpcoming()
        startPlayback()
        if status == .playing { onTrackStarted?(track.id) }
        return .loaded
    }

    /// Replaces the queue and starts playback at the requested position.
    func playQueue(_ tracks: [PlayableTrack], startingAt index: Int = 0) async {
        guard !tracks.isEmpty else { stop(); return }
        let selected = min(max(index, 0), tracks.count - 1)
        queue = tracks
        playNextIDs = []
        queueIndex = selected
        shuffleHistory = shuffleEnabled ? [tracks[selected].id] : []
        shuffleHistoryCursor = shuffleEnabled ? 0 : -1
        await play(tracks[selected], preservingShuffleHistory: true)
    }

    /// Sets upcoming items while preserving the current item if it is present.
    func setQueue(_ tracks: [PlayableTrack]) {
        queue = tracks
        queueIndex = currentTrack.flatMap { current in tracks.firstIndex { $0.id == current.id } }
        resetShuffleHistory(anchoredAt: currentTrack?.id)
        queueDidChange()
    }

    /// Adds `track` to the end of the queue, or moves it there if it is already queued.
    /// Starts playing it when nothing is loaded.
    func addToQueue(_ track: PlayableTrack) async {
        guard let currentTrack else { await playQueue([track]); return }
        guard currentTrack.id != track.id else { return }
        isClosed = false
        detachFromQueue([track.id])
        queue.append(track)
        refreshQueueIndex()
        queueDidChange()
    }

    /// Queues `track` directly after the current one. Starts playing it when nothing is loaded.
    func playNext(_ track: PlayableTrack) async {
        guard let currentTrack else { await playQueue([track]); return }
        guard currentTrack.id != track.id else { return }
        isClosed = false
        detachFromQueue([track.id])
        refreshQueueIndex()
        queue.insert(track, at: min((queueIndex ?? -1) + 1, queue.count))
        playNextIDs.insert(track.id, at: 0)
        queueDidChange()
    }

    /// Plays the queued track at `index`.
    func playQueueItem(at index: Int) async {
        guard queue.indices.contains(index) else { return }
        await play(queue[index])
    }

    /// Call after a track was deleted from the library. If it was playing, playback moves
    /// on to the track that followed it, or stops at the end of the queue.
    func removeDeletedTrack(id: UUID) async {
        guard let index = queue.firstIndex(where: { $0.id == id }) else { return }
        let wasCurrent = currentTrack?.id == id
        let wasPlaying = status == .playing || status == .loading
        detachFromQueue([id])
        guard wasCurrent else {
            refreshQueueIndex()
            queueDidChange()
            return
        }
        if wasPlaying, queue.indices.contains(index) {
            await play(queue[index])
        } else {
            stop()
        }
    }

    /// Removes upcoming or past items. The current track cannot be removed.
    func removeFromQueue(at offsets: IndexSet) {
        let currentID = currentTrack?.id
        let removedIDs = Set(offsets.filter { queue.indices.contains($0) }.map { queue[$0].id })
            .filter { $0 != currentID }
        detachFromQueue(removedIDs)
        refreshQueueIndex()
        queueDidChange()
    }

    func moveQueueItem(from source: IndexSet, to destination: Int) {
        let moving = source.sorted().compactMap { queue.indices.contains($0) ? queue[$0] : nil }
        for index in source.sorted(by: >) where queue.indices.contains(index) { queue.remove(at: index) }
        let insertion = min(max(0, destination - source.filter { $0 < destination }.count), queue.count)
        queue.insert(contentsOf: moving, at: insertion)
        if let currentTrack, let index = queue.firstIndex(where: { $0.id == currentTrack.id }) { queueIndex = index }
        resetShuffleHistory(anchoredAt: currentTrack?.id)
        queueDidChange()
    }

    func toggleShuffle() {
        shuffleEnabled.toggle()
        resetShuffleHistory(anchoredAt: currentTrack?.id)
        queueDidChange()
    }

    func cycleRepeatMode() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
        queueDidChange()
    }

    func next() async {
        await advance(automatically: false)
    }

    /// Moves to the next playable track. Tracks that fail to load are skipped; if none
    /// loads, `playbackError` describes the last failure.
    private func advance(automatically: Bool) async {
        for _ in 0..<queue.count {
            if automatically && !hasAutomaticSuccessor { return }
            guard let target = selectNextIndex() else {
                // Next on the last track: stay on it, rewound.
                pause()
                seek(to: 0)
                return
            }
            queueIndex = target
            let outcome = await startTrack(queue[target], preservingShuffleHistory: shuffleEnabled)
            guard outcome == .failed else { return }
        }
    }

    private var visitedIDs: Set<UUID> {
        Set(shuffleHistory.prefix(shuffleHistoryCursor + 1))
    }

    /// Whether playback continues by itself after the current track. With repeat off,
    /// shuffle ends once every queued track has been played.
    private var hasAutomaticSuccessor: Bool {
        guard !queue.isEmpty else { return false }
        if repeatMode == .all { return true }
        if shuffleEnabled && queue.count > 1 {
            let visited = visitedIDs
            return !playNextIDs.isEmpty || queue.contains { !visited.contains($0.id) }
        }
        guard let queueIndex else { return false }
        return queueIndex + 1 < queue.count
    }

    /// Chooses the next queue position and records it in the shuffle history.
    /// Returns `nil` at the end of the queue when repeat is off.
    private func selectNextIndex() -> Int? {
        if shuffleEnabled && queue.count > 1 {
            guard let selectedID = nextShuffleID(),
                  let index = queue.firstIndex(where: { $0.id == selectedID }) else { return nil }
            if playNextIDs.isEmpty && visitedIDs.isSuperset(of: queue.map(\.id)) {
                // Every queued track has been visited: start a new shuffle cycle.
                resetShuffleHistory(anchoredAt: currentTrack?.id)
            }
            plannedShuffleID = nil
            shuffleHistory = Array(shuffleHistory.prefix(shuffleHistoryCursor + 1))
            shuffleHistory.append(selectedID)
            shuffleHistoryCursor = shuffleHistory.count - 1
            return index
        }
        guard let queueIndex else { return queue.isEmpty ? nil : 0 }
        if queueIndex + 1 < queue.count { return queueIndex + 1 }
        return repeatMode == .all ? 0 : nil
    }

    /// The track shuffle plays next. Asking again gives the same answer until it is played
    /// or stops being a valid choice. The current track is never repeated immediately.
    private func nextShuffleID() -> UUID? {
        if let requested = playNextIDs.first { return requested }
        let visited = visitedIDs
        var choices = queue.map(\.id).filter { !visited.contains($0) }
        if choices.isEmpty { choices = queue.map(\.id).filter { $0 != currentTrack?.id } }
        if let plannedShuffleID, choices.contains(plannedShuffleID) { return plannedShuffleID }
        plannedShuffleID = choices.randomElement()
        return plannedShuffleID
    }

    /// The track that follows the current one without user action.
    private func automaticSuccessor() -> PlayableTrack? {
        if sleepsAtEndOfTrack { return nil }
        if repeatMode == .one { return currentTrack }
        guard hasAutomaticSuccessor else { return nil }
        if shuffleEnabled && queue.count > 1 {
            let id = nextShuffleID()
            return queue.first { $0.id == id }
        }
        guard let queueIndex else { return nil }
        return queueIndex + 1 < queue.count ? queue[queueIndex + 1] : queue.first
    }

    /// Tells the engine what to continue with. Call after anything that can change it.
    private func updateUpcoming() {
        guard status != .idle, !needsReload else { return }
        engine.setUpcoming(automaticSuccessor())
    }

    private func queueDidChange() {
        persistQueue()
        updateUpcoming()
    }

    func previous() async {
        guard !queue.isEmpty else { return }
        if currentTime > 3 { seek(to: 0); return }
        let target: Int
        if shuffleEnabled {
            guard shuffleHistoryCursor > 0 else { seek(to: 0); return }
            shuffleHistoryCursor -= 1
            let previousID = shuffleHistory[shuffleHistoryCursor]
            guard let previousIndex = queue.firstIndex(where: { $0.id == previousID }) else {
                resetShuffleHistory(anchoredAt: currentTrack?.id)
                seek(to: 0)
                return
            }
            target = previousIndex
        } else if let index = queueIndex, index > 0 {
            target = index - 1
        } else if repeatMode == .all {
            target = queue.count - 1
        } else {
            seek(to: 0)
            return
        }
        queueIndex = target
        await play(queue[target], preservingShuffleHistory: shuffleEnabled)
    }

    /// Keeps audio playback alive while suspending UI polling when the app is not visible.
    func setSceneActive(_ active: Bool) {
        guard isSceneActive != active else { return }
        isSceneActive = active
        if active, status == .playing {
            startProgressUpdates()
            refreshProgress()
        } else if !active {
            stopProgressUpdates()
            persistQueue()
        }
    }

    func pause() {
        guard status == .playing else { return }
        engine.pause()
        resumeAfterInterruption = false
        currentTime = engine.currentTime
        status = .paused
        stopProgressUpdates()
        publishNowPlaying()
        persistQueue()
    }

    /// Resumes the current track. Reloads it first if a media-services reset discarded it.
    func resume() async {
        guard let track = currentTrack, status == .paused else { return }
        isClosed = false
        resumeAfterInterruption = false

        if needsReload {
            let position = currentTime
            let generation = beginNewLoad()
            status = .loading
            publishNowPlaying()
            guard await loadIntoEngine(track, generation: generation) == .loaded else { return }
            needsReload = false
            duration = engine.duration
            engine.seek(to: min(position, duration))
            currentTime = engine.currentTime
            updateUpcoming()
        }

        startPlayback()
    }

    func togglePlayPause() async {
        switch status {
        case .playing:
            pause()
        case .paused:
            await resume()
        case .idle, .loading:
            break
        }
    }

    /// Pauses and hides the player, keeping the queue and the position.
    func close() {
        guard currentTrack != nil else { return }
        if status == .loading {
            // The load is abandoned; `resume()` starts it again.
            _ = beginNewLoad()
            engine.stop()
            needsReload = true
            status = .paused
        } else {
            pause()
        }
        resumeAfterInterruption = false
        isClosed = true
        publishNowPlaying()
        persistQueue()
    }

    /// Stops playback, unloads the track, clears Now Playing and releases the audio session.
    func stop() {
        _ = beginNewLoad()
        stopProgressUpdates()
        engine.stop()
        resetToIdle()
        audioSession.deactivate()
    }

    /// Moves the playhead, clamped to the track's duration. Ignored when nothing is loaded.
    func seek(to time: TimeInterval) {
        guard currentTrack != nil, status == .playing || status == .paused else { return }
        let target = min(max(time, 0), max(duration, 0))
        if needsReload {
            // Applied when the track is reloaded by `resume()`.
            currentTime = target
            persistQueue()
            return
        }
        engine.seek(to: target)
        currentTime = engine.currentTime
        publishNowPlaying()
        persistQueue()
    }

    /// Reads the current position from the engine.
    func refreshProgress() {
        guard status == .playing || status == .paused, !needsReload else { return }
        currentTime = engine.currentTime
    }

    func clearError() {
        playbackError = nil
    }

    /// Changes the playback speed. Values outside 0.5...2 are clamped.
    func setSpeed(_ newSpeed: Float) {
        speed = min(max(newSpeed, 0.5), 2)
        engine.rate = speed
        refreshProgress()
        publishNowPlaying()
    }

    /// Changes the equalizer, crossfade and volume preferences, also while playing.
    func apply(_ settings: AudioSettings) {
        engine.audioSettings = settings
    }

    /// Stores a loudness measurement made after the track was queued. A track that is
    /// already playing keeps its volume.
    func setNormalizationGain(_ gain: Double, for trackID: UUID) {
        guard let index = queue.firstIndex(where: { $0.id == trackID }) else { return }
        queue[index].normalizationGain = gain
        queueDidChange()
    }

    /// Shows a corrected name for a queued track.
    func updateDetails(title: String, artist: String, for trackID: UUID) {
        guard let index = queue.firstIndex(where: { $0.id == trackID }) else { return }
        queue[index].title = title
        queue[index].artist = artist
        if currentTrack?.id == trackID {
            currentTrack = queue[index]
            publishNowPlaying()
        }
        queueDidChange()
    }

    /// Shows the edited name and cover of a queued track.
    func updateDetails(of track: PlayableTrack) {
        guard let index = queue.firstIndex(where: { $0.id == track.id }) else { return }
        queue[index].album = track.album
        queue[index].artworkURL = track.artworkURL
        updateDetails(title: track.title, artist: track.artist, for: track.id)
    }

    // MARK: - Sleep timer

    func startSleepTimer(minutes: Int) {
        cancelSleepTimer()
        let seconds = max(minutes, 1) * 60
        sleepTimerEnd = Date.now.addingTimeInterval(TimeInterval(seconds))
        sleepTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.sleepTimerFired()
        }
    }

    func sleepAtEndOfTrack() {
        cancelSleepTimer()
        sleepsAtEndOfTrack = true
        updateUpcoming()
    }

    func cancelSleepTimer() {
        sleepTask?.cancel()
        sleepTask = nil
        sleepTimerEnd = nil
        if sleepsAtEndOfTrack {
            sleepsAtEndOfTrack = false
            updateUpcoming()
        }
    }

    private func sleepTimerFired() {
        cancelSleepTimer()
        onSleepTimerFired?()
        yieldPlayback()
    }

    /// Falls silent because something else is about to play. The track stays available
    /// unless it was still loading.
    func yieldPlayback() {
        // A track that is still loading would otherwise start all the same.
        if status == .loading { stop() } else { pause() }
    }

    // MARK: - Remote commands

    /// Handles a lock-screen / Control Center / headphone command.
    /// Returns `false` when there is no track to act on.
    @discardableResult
    func handleRemoteCommand(_ command: RemoteCommand) -> Bool {
        guard currentTrack != nil else { return false }
        switch command {
        case .play:
            if status == .paused {
                lastRemoteCommandTask = Task { await self.resume() }
            }
        case .pause:
            pause()
        case .togglePlayPause:
            if status == .playing {
                pause()
            } else if status == .paused {
                lastRemoteCommandTask = Task { await self.resume() }
            }
        case let .changePlaybackPosition(time):
            seek(to: time)
        case .nextTrack:
            lastRemoteCommandTask = Task { await self.next() }
        case .previousTrack:
            lastRemoteCommandTask = Task { await self.previous() }
        }
        return true
    }

    // MARK: - Engine events

    private func handleEngineEvent(_ event: PlaybackEngineEvent) {
        guard status == .playing || status == .paused else { return }
        switch event {
        case let .advanced(trackID):
            engineAdvanced(to: trackID)
        case let .finished(successfully):
            stopProgressUpdates()
            resumeAfterInterruption = false
            status = .paused
            if successfully {
                // Rewind so the next play starts from the beginning.
                engine.seek(to: 0)
                currentTime = 0
            } else {
                currentTime = engine.currentTime
                playbackError = .decodingFailed(reason: String(localized: "Playback ended unexpectedly."))
            }
            publishNowPlaying()
            if successfully {
                continueAfterFinishedTrack()
            } else {
                audioSession.deactivate()
            }
        case let .decodeError(reason):
            stopProgressUpdates()
            engine.pause()
            resumeAfterInterruption = false
            currentTime = engine.currentTime
            status = .paused
            playbackError = .decodingFailed(reason: reason)
            publishNowPlaying()
        }
    }

    /// The engine moved on to the announced track by itself.
    private func engineAdvanced(to trackID: UUID) {
        guard let index = queue.firstIndex(where: { $0.id == trackID }) else { return }
        if repeatMode != .one || currentTrack?.id != trackID, selectNextIndex() != index {
            resetShuffleHistory(anchoredAt: trackID)
        }
        queueIndex = index
        currentTrack = queue[index]
        playNextIDs.removeAll { $0 == trackID }
        currentTime = engine.currentTime
        duration = engine.duration
        publishNowPlaying()
        queueDidChange()
        onTrackStarted?(trackID)
    }

    /// Repeats, advances, or ends playback with the finished track still selected.
    private func continueAfterFinishedTrack() {
        if sleepsAtEndOfTrack {
            cancelSleepTimer()
            audioSession.deactivate()
            return
        }
        let repeatedTrack = repeatMode == .one ? currentTrack : nil
        guard repeatedTrack != nil || hasAutomaticSuccessor else {
            audioSession.deactivate()
            persistQueue()
            return
        }
        // Anything the user starts or stops before this task runs takes precedence.
        let generation = loadGeneration
        lastRemoteCommandTask = Task { [weak self] in
            guard let self, self.loadGeneration == generation else { return }
            if let repeatedTrack {
                await self.play(repeatedTrack, preservingShuffleHistory: true)
            } else {
                await self.advance(automatically: true)
            }
        }
    }

    // MARK: - Audio-session events

    private func handleSessionEvent(_ event: AudioSessionEvent) {
        switch event {
        case .interruptionBegan:
            guard status == .playing else { return }
            // The system has already paused output; keep the engine and state consistent.
            engine.pause()
            currentTime = engine.currentTime
            status = .paused
            resumeAfterInterruption = true
            stopProgressUpdates()
            publishNowPlaying()

        case let .interruptionEnded(shouldResume):
            let wasPlaying = resumeAfterInterruption
            resumeAfterInterruption = false
            guard wasPlaying, shouldResume, status == .paused, !needsReload else { return }
            startPlayback()

        case .oldOutputDeviceUnavailable:
            // Apple's guidance: pause when headphones are removed, never switch to the speaker.
            // Unplugging during an interruption must also cancel the automatic resume.
            resumeAfterInterruption = false
            pause()

        case .mediaServicesReset:
            // All audio objects are invalid. Discard them and reload lazily on next play.
            stopProgressUpdates()
            engine.reset()
            audioSession.invalidateConfiguration()
            resumeAfterInterruption = false
            guard currentTrack != nil else { return }
            _ = beginNewLoad()
            needsReload = true
            status = .paused
            publishNowPlaying()
        }
    }

    // MARK: - Helpers

    private func resetShuffleHistory(anchoredAt trackID: UUID?) {
        guard shuffleEnabled, let trackID, queue.contains(where: { $0.id == trackID }) else {
            shuffleHistory = []
            shuffleHistoryCursor = -1
            return
        }
        shuffleHistory = [trackID]
        shuffleHistoryCursor = 0
    }

    /// Removes tracks from the queue and from the shuffle bookkeeping. Callers must then
    /// update `queueIndex` and persist.
    private func detachFromQueue(_ ids: Set<UUID>) {
        queue.removeAll { ids.contains($0.id) }
        playNextIDs.removeAll { ids.contains($0) }
        let visited = shuffleHistory.prefix(shuffleHistoryCursor + 1).filter { !ids.contains($0) }
        let abandoned = shuffleHistory.dropFirst(shuffleHistoryCursor + 1).filter { !ids.contains($0) }
        shuffleHistory = Array(visited) + Array(abandoned)
        shuffleHistoryCursor = visited.count - 1
    }

    private func refreshQueueIndex() {
        if let currentTrack {
            queueIndex = queue.firstIndex { $0.id == currentTrack.id }
        } else if let index = queueIndex {
            queueIndex = queue.isEmpty ? nil : min(index, queue.count - 1)
        }
    }

    private func beginNewLoad() -> Int {
        loadGeneration += 1
        return loadGeneration
    }

    /// Loads `track` into the engine. Returns `.loaded` if the load succeeded and is
    /// still the most recent request. On failure, moves to `.idle` with `playbackError` set.
    private func loadIntoEngine(_ track: PlayableTrack, generation: Int) async -> LoadOutcome {
        do {
            try await engine.load(track)
        } catch is CancellationError {
            return .superseded
        } catch {
            guard generation == loadGeneration else { return .superseded }
            failLoad(with: Self.playbackError(from: error, track: track))
            return .failed
        }
        return generation == loadGeneration ? .loaded : .superseded
    }

    /// Activates the session and starts the engine. On failure the track stays loaded
    /// and paused so the user can retry.
    private func startPlayback() {
        do {
            try audioSession.activate()
        } catch {
            status = .paused
            playbackError = .sessionActivationFailed(reason: error.localizedDescription)
            publishNowPlaying()
            return
        }

        engine.rate = speed
        guard engine.play() else {
            status = .paused
            playbackError = .playbackStartFailed
            publishNowPlaying()
            return
        }

        status = .playing
        playbackError = nil
        startProgressUpdates()
        publishNowPlaying()
        persistQueue()
    }

    private func failLoad(with error: PlaybackError) {
        stopProgressUpdates()
        engine.stop()
        let failedIndex = queueIndex
        resetToIdle()
        queueIndex = failedIndex
        playbackError = error
        audioSession.deactivate()
    }

    private func resetToIdle() {
        isClosed = false
        currentTrack = nil
        queueIndex = nil
        status = .idle
        currentTime = 0
        duration = 0
        needsReload = false
        resumeAfterInterruption = false
        nowPlaying.publish(nil)
        persistQueue()
    }

    private func restorePersistedQueue() {
        guard let snapshot = queuePersistence.load(),
              snapshot.version == PlaybackQueueSnapshot.currentVersion else { return }
        // Imported tracks are app-managed files. Drop stale entries instead of restoring
        // a queue that points to media which no longer exists on disk.
        let availableTracks = snapshot.tracks.filter { FileManager.default.fileExists(atPath: $0.fileURL.path) }
        queue = availableTracks
        shuffleEnabled = snapshot.shuffleEnabled
        repeatMode = snapshot.repeatMode

        guard !availableTracks.isEmpty else {
            queueIndex = nil
            currentTrack = nil
            status = .idle
            currentTime = 0
            return
        }

        guard let currentTrackID = snapshot.currentTrackID,
              let restoredIndex = availableTracks.firstIndex(where: { $0.id == currentTrackID }) else {
            queueIndex = nil
            currentTrack = nil
            status = .idle
            currentTime = 0
            duration = 0
            return
        }
        queueIndex = restoredIndex
        let track = availableTracks[restoredIndex]
        currentTrack = track
        currentTime = max(snapshot.currentTime, 0)
        duration = track.duration
        status = .paused
        needsReload = true
        resetShuffleHistory(anchoredAt: track.id)
        publishNowPlaying()
    }

    private func persistQueue() {
        queuePersistence.save(
            PlaybackQueueSnapshot(
                tracks: queue,
                currentTrackID: currentTrack?.id,
                queueIndex: queueIndex,
                shuffleEnabled: shuffleEnabled,
                repeatMode: repeatMode,
                currentTime: currentTime
            )
        )
    }

    private func publishNowPlaying() {
        guard let track = currentTrack, !isClosed else {
            nowPlaying.publish(nil)
            return
        }
        nowPlaying.publish(
            NowPlayingInfo(
                title: track.title,
                artist: track.artist,
                album: track.album,
                duration: duration,
                elapsedTime: currentTime,
                playbackRate: status == .playing ? Double(speed) : 0,
                artworkURL: track.artworkURL
            )
        )
    }

    private func startProgressUpdates() {
        progressTask?.cancel()
        guard isSceneActive, let interval = progressUpdateInterval else { return }
        progressTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self else { return }
                self.refreshProgress()
            }
        }
    }

    private func stopProgressUpdates() {
        progressTask?.cancel()
        progressTask = nil
    }

    private static func playbackError(from error: Error, track: PlayableTrack) -> PlaybackError {
        if let playbackError = error as? PlaybackError {
            return playbackError
        }
        return .cannotOpenFile(
            fileName: track.fileURL.lastPathComponent,
            reason: error.localizedDescription
        )
    }
}
