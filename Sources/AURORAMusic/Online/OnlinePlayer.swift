import Foundation
import Observation

/// Plays songs and radio stations from the internet. Files of the library are played by
/// `PlayerController`; `PlaybackFocus` makes sure that only one of the two is heard.
@MainActor
@Observable
final class OnlinePlayer {
    enum Status: Equatable, Sendable {
        case idle, buffering, playing, paused, failed
    }

    private(set) var status: Status = .idle
    private(set) var current: OnlineTrack?
    private(set) var queue: [OnlineTrack] = []
    private(set) var currentTime: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    /// The song a radio station says it is playing.
    private(set) var announcement: String?

    /// Whether the user wants sound: true while playing and while waiting for data.
    var isActive: Bool { status == .playing || status == .buffering }
    var canGoForward: Bool { index.map { $0 + 1 < queue.count || (repeatMode == .all && queue.count > 1) } ?? false }
    /// `true` after the user closed the player: nothing is shown, but the queue and the
    /// position remain until something is played.
    private(set) var isClosed = false
    private(set) var isShuffled = false
    private(set) var repeatMode: RepeatMode = .off
    /// The queue as it was before shuffling.
    @ObservationIgnored private var originalQueue: [OnlineTrack] = []

    private var index: Int?
    @ObservationIgnored private var resumeAfterInterruption = false
    /// Songs in a row that could not be played.
    @ObservationIgnored private var failures = 0
    /// Without a connection every song fails, so the player gives up soon.
    private static let toleratedFailures = 3
    @ObservationIgnored private var artworkFile: URL?
    @ObservationIgnored private var artworkTask: Task<Void, Never>?
    @ObservationIgnored private let engine: any StreamEngine
    @ObservationIgnored private let focus: PlaybackFocus
    @ObservationIgnored private let port: PlaybackFocus.Port
    @ObservationIgnored private let sessionEvents: any AudioSessionEventSource
    /// Fetches a cover into a local file for the lock screen.
    @ObservationIgnored private let loadArtwork: @Sendable (URL) async -> URL?

    init(
        engine: any StreamEngine,
        focus: PlaybackFocus,
        sessionEvents: any AudioSessionEventSource,
        loadArtwork: @escaping @Sendable (URL) async -> URL?
    ) {
        self.engine = engine
        self.focus = focus
        self.sessionEvents = sessionEvents
        self.loadArtwork = loadArtwork
        port = focus.port(for: .online)
        engine.onEvent = { [weak self] in self?.handle($0) }
        sessionEvents.start { [weak self] in self?.handle($0) }
        port.register { [weak self] in self?.handle($0) ?? false }
        focus.onLoss[.online] = { [weak self] in self?.clear() }
    }

    // MARK: - Transport

    func play(_ tracks: [OnlineTrack], startingAt position: Int = 0) {
        guard tracks.indices.contains(position) else { return }
        originalQueue = tracks
        queue = tracks
        index = position
        if isShuffled { shuffleQueue() }
        // After closing the player, choosing the same song continues where it stopped.
        if isClosed, status == .paused, current?.id == tracks[position].id {
            resume()
        } else {
            start(at: index ?? position)
        }
    }

    func jump(to position: Int) {
        if queue.indices.contains(position) { start(at: position) }
    }

    func toggleShuffle() {
        isShuffled.toggle()
        if isShuffled {
            shuffleQueue()
        } else {
            queue = originalQueue
            index = current.flatMap(queue.firstIndex)
        }
    }

    func cycleRepeatMode() {
        repeatMode = switch repeatMode {
        case .off: .all
        case .all: .one
        case .one: .off
        }
    }

    func apply(_ settings: AudioSettings) { engine.audioSettings = settings }

    func toggle() {
        switch status {
        case .playing, .buffering: pause()
        case .paused: resume()
        case .failed: if let index { start(at: index) }
        case .idle: break
        }
    }

    func pause() {
        guard isActive, let current else { return }
        resumeAfterInterruption = false
        // Paused radio would continue from an old moment, so it is closed and opened again.
        if current.isLive { engine.stop() } else { engine.pause() }
        status = .paused
        publish()
    }

    func resume() {
        guard status == .paused, let current else { return }
        if current.isLive { engine.load(current.streamURL) }
        startEngine()
    }

    func next() {
        guard let index, canGoForward else { return }
        start(at: (index + 1) % queue.count)
    }

    /// Returns to the start of a song first, as the library player does.
    func previous() {
        guard let index, let current else { return }
        if !current.isLive && currentTime > 3 {
            seek(to: 0)
        } else if index > 0 {
            start(at: index - 1)
        } else if repeatMode == .all && queue.count > 1 {
            start(at: queue.count - 1)
        } else if !current.isLive {
            seek(to: 0)
        }
    }

    func seek(to time: TimeInterval) {
        guard let current, !current.isLive, duration > 0, status != .failed else { return }
        currentTime = min(max(time, 0), duration)
        engine.seek(to: currentTime)
        publish()
    }

    /// Pauses and hides the player, keeping the queue and the position.
    func close() {
        guard current != nil else { return }
        pause()
        resumeAfterInterruption = false
        isClosed = true
        port.publish(nil)
    }

    /// Empties the online player and gives the lock screen back to the library.
    func stop() {
        guard current != nil else { return }
        clear()
        focus.returnToLibrary()
    }

    // MARK: - Internals

    /// The current song stays and becomes the first.
    private func shuffleQueue() {
        guard let index, queue.indices.contains(index) else { return }
        var others = queue
        let first = others.remove(at: index)
        queue = [first] + others.shuffled()
        self.index = 0
    }

    private func start(at position: Int) {
        let track = queue[position]
        index = position
        current = track
        currentTime = 0
        duration = track.isLive ? 0 : track.duration
        announcement = nil
        loadCover(of: track)
        engine.load(track.streamURL)
        startEngine()
    }

    private func startEngine() {
        isClosed = false
        resumeAfterInterruption = false
        do {
            try port.activate()
        } catch {
            AppLog.audioSession.error("Online playback could not start: \(error.localizedDescription, privacy: .public)")
            fail()
            return
        }
        status = .buffering
        engine.play()
        publish()
    }

    private func fail() {
        engine.stop()
        status = .failed
        publish()
    }

    private func clear() {
        engine.stop()
        artworkTask?.cancel()
        artworkFile = nil
        status = .idle
        isClosed = false
        current = nil
        queue = []
        originalQueue = []
        index = nil
        currentTime = 0
        duration = 0
        announcement = nil
        resumeAfterInterruption = false
        port.publish(nil)
    }

    private func handle(_ event: StreamEvent) {
        guard current != nil else { return }
        switch event {
        case .buffering:
            if status == .playing { status = .buffering; publish() }
        case .playing:
            guard isActive else { return }
            status = .playing
            failures = 0
            updateDuration()
            publish()
        case let .progress(time):
            guard status == .playing else { return }
            currentTime = time
            updateDuration()
        case let .announcement(text):
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            announcement = text.isEmpty ? nil : text
            publish()
        case .finished:
            if current?.isLive == true {
                fail()
            } else if repeatMode == .one, current?.isExcerpt == false {
                engine.seek(to: 0)
                currentTime = 0
                engine.play()
                publish()
            } else if canGoForward {
                next()
            } else {
                engine.pause()
                engine.seek(to: 0)
                currentTime = 0
                status = .paused
                publish()
                port.deactivate()
            }
        case .failed:
            failures += 1
            // A broken song is skipped, as in the library.
            if isActive, current?.isLive == false, canGoForward, failures < Self.toleratedFailures {
                next()
            } else {
                failures = 0
                fail()
            }
        }
    }

    private func updateDuration() {
        if current?.isLive == false, engine.duration > 0 { duration = engine.duration }
    }

    private func handle(_ event: AudioSessionEvent) {
        switch event {
        case .interruptionBegan:
            guard isActive else { return }
            pause()
            resumeAfterInterruption = true
        case let .interruptionEnded(shouldResume):
            let wasPlaying = resumeAfterInterruption
            resumeAfterInterruption = false
            if wasPlaying && shouldResume { resume() }
        case .oldOutputDeviceUnavailable:
            resumeAfterInterruption = false
            pause()
        case .mediaServicesReset:
            port.invalidateConfiguration()
            stop()
        }
    }

    private func handle(_ command: RemoteCommand) -> Bool {
        guard current != nil else { return false }
        switch command {
        case .play: if !isActive { toggle() }
        case .pause: pause()
        case .togglePlayPause: toggle()
        case let .changePlaybackPosition(time): seek(to: time)
        case .nextTrack: next()
        case .previousTrack: previous()
        }
        return true
    }

    private func loadCover(of track: OnlineTrack) {
        artworkTask?.cancel()
        artworkFile = nil
        // What Apple lends for an excerpt is not kept in a file.
        guard !track.isExcerpt, let address = track.artworkURL else { return }
        artworkTask = Task { [weak self, loadArtwork] in
            let file = await loadArtwork(address)
            guard !Task.isCancelled, let self, self.current?.id == track.id else { return }
            self.artworkFile = file
            self.publish()
        }
    }

    private func publish() {
        guard let current, !isClosed else { return }
        port.publish(NowPlayingInfo(
            title: announcement ?? current.title,
            artist: announcement == nil ? current.artist : current.title,
            album: current.album ?? current.source.name,
            duration: duration,
            elapsedTime: currentTime,
            playbackRate: status == .playing ? 1 : 0,
            artworkURL: artworkFile
        ))
    }
}
