import AVFoundation

/// `PlaybackEngine` built on `AVAudioEngine`: gapless playback, crossfade, equalizer,
/// loudness normalisation and variable speed.
///
/// `TrackRenderer` produces one continuous PCM stream off the main actor. This class
/// keeps about two seconds of it scheduled, maps the played frame count back to a track
/// and a position, and reports track changes when they are heard, not when rendered.
@MainActor
final class AudioGraphEngine: PlaybackEngine {
    var onEvent: (@MainActor (PlaybackEngineEvent) -> Void)?

    var rate: Float = 1 {
        didSet {
            effects.setRate(rate)
            guard (rate == 1) != (oldValue == 1) else { return }
            needsReconnect = true
            if wantsPlayback { continueAfterGraphChange() }
        }
    }

    var audioSettings = AudioSettings() {
        // Crossfade and normalisation are read by the renderer with each new block.
        didSet { effects.apply(audioSettings) }
    }

    /// A player with its own volume control. The volume of a player connected directly to
    /// a shared mixer jumps instead of ramping when another player starts.
    private final class Voice {
        let player = AVAudioPlayerNode()
        let fader = AVAudioMixerNode()

        func attach(to engine: AVAudioEngine) {
            engine.attach(player)
            engine.attach(fader)
        }

        func connect(to mixer: AVAudioMixerNode, in engine: AVAudioEngine, format: AVAudioFormat) {
            engine.connect(player, to: fader, format: format)
            engine.connect(fader, to: mixer, format: format)
        }

        func fadeOut() { fader.outputVolume = 0 }

        func stop() {
            player.stop()
            fader.outputVolume = 1
        }
    }

    /// A stretch of the stream that belongs to one track.
    private struct Segment {
        let track: PlayableTrack
        let duration: TimeInterval
        /// Where the segment begins in the stream, in frames.
        let streamStart: Int64
        /// The track position at that point, in seconds.
        let trackStart: TimeInterval
    }

    /// Readable so that tests can record the output and simulate the system stopping it.
    private(set) var engine = AVAudioEngine()
    private var voice = Voice()
    /// Fades out discarded audio while `voice` already starts what replaces it. Cutting
    /// audio off at once is heard as a click.
    private var retiredVoice = Voice()
    private var voiceMixer = AVAudioMixerNode()
    private var player: AVAudioPlayerNode { voice.player }
    private var effects = EffectsChain()
    private var connectedFormat: AVAudioFormat?
    private var configurationObserver: (any NSObjectProtocol)?

    private var renderer: TrackRenderer?
    private var segment: Segment?
    /// The next track, once its beginning has been rendered but not yet heard.
    private var pendingSegment: Segment?
    private var upcoming: PlayableTrack?

    private var loadToken = 0
    /// Incremented whenever the scheduled audio is discarded.
    private var epoch = 0
    private var pendingRestart: (track: PlayableTrack, time: TimeInterval)?
    private var isRendering = false
    private var scheduledBlocks = 0
    private var scheduledFrames: Int64 = 0
    private var hasRenderedEverything = false
    private var hasFinished = false
    /// The last block was played; its sound is still passing through the effects.
    private var isDraining = false
    /// Frames played when the player node last reported its time.
    private var lastPlayedFrames: Int64 = 0
    private var wantsPlayback = false
    /// A rendering failure, reported once the audio scheduled before it has been heard.
    private var renderingError: String?
    /// Identifies the latest fade-out, so that an earlier one does not finish it.
    private var fadeToken = 0
    /// The scheduled audio may be gone after a pause (the system can stop the engine
    /// meanwhile), so playback continues with freshly rendered audio.
    private var needsRestart = false
    /// The output changed, so the graph must be connected again.
    private var needsReconnect = false

    private static let maximumScheduledBlocks = 10
    /// Starting with less risks an audible dropout right after play or seek.
    private static let blocksNeededToStart = 2
    /// A volume change takes about 25 ms plus one output buffer, and the speed unit, when
    /// used, holds another 75 ms. Stopping earlier would cut the sound off.
    private static let fadeOutTime: Duration = .milliseconds(200)

    /// Runs on each new `AVAudioEngine` before it is used. Tests switch it to manual rendering.
    private let prepareEngine: ((AVAudioEngine) -> Void)?

    init(prepareEngine: ((AVAudioEngine) -> Void)? = nil) {
        self.prepareEngine = prepareEngine
        buildGraph()
    }

    var isPlaying: Bool { wantsPlayback }
    var duration: TimeInterval { segment?.duration ?? 0 }

    var currentTime: TimeInterval {
        guard let segment, let sampleRate = connectedFormat?.sampleRate else { return 0 }
        let elapsed = Double(playedFrames() - segment.streamStart) / sampleRate
        return min(max(segment.trackStart + elapsed, 0), segment.duration)
    }

    // MARK: - PlaybackEngine

    func load(_ track: PlayableTrack) async throws {
        pause()
        unload()
        let token = loadToken
        let fileName = track.fileURL.lastPathComponent
        let renderer = try await Task.detached(priority: .userInitiated) {
            guard FileManager.default.fileExists(atPath: track.fileURL.path(percentEncoded: false)) else {
                throw PlaybackError.fileNotFound(fileName: fileName)
            }
            do {
                return try TrackRenderer(track: track)
            } catch let error as PlaybackError {
                throw error
            } catch {
                throw PlaybackError.cannotOpenFile(fileName: fileName, reason: error.localizedDescription)
            }
        }.value
        guard token == loadToken else { throw CancellationError() }

        guard let format = AVAudioFormat(standardFormatWithSampleRate: renderer.sampleRate, channels: 2) else {
            throw PlaybackError.playbackStartFailed
        }
        if engine.isRunning, format != connectedFormat {
            // Changing the graph stops the engine; let the previous track fade out first.
            try? await Task.sleep(for: Self.fadeOutTime)
            guard token == loadToken else { throw CancellationError() }
            engine.stop()
        }
        connect(format: format)
        self.renderer = renderer
        segment = Segment(track: track, duration: renderer.firstTrackDuration, streamStart: 0, trackStart: 0)
        restartStream(at: 0)
    }

    func setUpcoming(_ track: PlayableTrack?) {
        guard renderer != nil else { return }
        if let pendingSegment {
            guard pendingSegment.track.id != track?.id else { return }
            // The wrong track is already scheduled: render again from here.
            upcoming = track
            restartStream(at: currentTime)
            return
        }
        upcoming = track
        if track != nil, !hasFinished {
            hasRenderedEverything = false
            // A damaged track is skipped when there is something to continue with.
            renderingError = nil
        }
        renderIfNeeded()
    }

    func play() -> Bool {
        guard renderer != nil else { return false }
        if needsReconnect, let format = connectedFormat {
            _ = playedFrames()
            needsRestart = true
            engine.stop()
            connectedFormat = nil
            connect(format: format)
        }
        if hasFinished {
            restartStream(at: 0)
        } else if needsRestart {
            restartStream(at: currentTime)
        }
        do {
            try startEngine()
        } catch {
            AppLog.playback.error("Audio engine did not start: \(error.localizedDescription, privacy: .public)")
            return false
        }
        wantsPlayback = true
        startPlayerIfReady()
        // Everything may have been played already, for example in an empty file. Report the
        // end only after the caller knows that playback started.
        Task { [weak self] in self?.finishIfDone() }
        return true
    }

    func pause() {
        guard wantsPlayback else { return }
        _ = playedFrames()
        wantsPlayback = false
        needsRestart = true
        voice.fadeOut()
        fadeToken += 1
        let token = fadeToken
        Task { [weak self] in
            try? await Task.sleep(for: Self.fadeOutTime)
            guard let self, token == self.fadeToken, !self.wantsPlayback else { return }
            if self.needsRestart {
                // Playback continues on the other voice, whose volume needs no ramp.
                self.voice.stop()
                swap(&self.voice, &self.retiredVoice)
            }
            self.engine.pause()
        }
    }

    func stop() {
        unload()
        engine.stop()
    }

    private func unload() {
        loadToken += 1
        discardScheduledAudio()
        wantsPlayback = false
        renderer = nil
        segment = nil
        upcoming = nil
        pendingRestart = nil
    }

    func seek(to time: TimeInterval) {
        guard let segment else { return }
        restartStream(at: min(max(time, 0), segment.duration))
    }

    func reset() {
        stop()
        buildGraph()
    }

    // MARK: - Graph

    private func buildGraph() {
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        engine = AVAudioEngine()
        prepareEngine?(engine)
        voice = Voice()
        retiredVoice = Voice()
        voiceMixer = AVAudioMixerNode()
        effects = EffectsChain()
        connectedFormat = nil
        voice.attach(to: engine)
        retiredVoice.attach(to: engine)
        engine.attach(voiceMixer)
        effects.attach(to: engine)
        effects.apply(audioSettings)
        effects.setRate(rate)
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in await self?.recoverFromConfigurationChange() }
        }
    }

    private func connect(format: AVAudioFormat) {
        guard connectedFormat != format else { return }
        voice.connect(to: voiceMixer, in: engine, format: format)
        retiredVoice.connect(to: voiceMixer, in: engine, format: format)
        effects.connect(voiceMixer, in: engine, format: format)
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
        needsReconnect = false
        connectedFormat = format
    }

    private func startEngine() throws {
        guard !engine.isRunning else { return }
        engine.prepare()
        try engine.start()
    }

    /// The system stops the engine when the output changes, for example to Bluetooth.
    private func recoverFromConfigurationChange() async {
        needsReconnect = true
        guard wantsPlayback else { return }
        // When headphones were unplugged, the controller is about to pause. Restarting
        // before that would play through the speaker for a moment.
        try? await Task.sleep(for: .milliseconds(300))
        guard wantsPlayback, !engine.isRunning, renderer != nil else { return }
        continueAfterGraphChange()
    }

    private func continueAfterGraphChange() {
        needsRestart = true
        guard !play() else { return }
        wantsPlayback = false
        onEvent?(.decodeError(reason: String(localized: "The audio output changed and playback could not continue.")))
    }

    // MARK: - Stream

    private func discardScheduledAudio() {
        epoch += 1
        retireVoice()
        renderingError = nil
        isRendering = false
        scheduledBlocks = 0
        scheduledFrames = 0
        lastPlayedFrames = 0
        needsRestart = false
        pendingSegment = nil
        hasRenderedEverything = false
        hasFinished = false
        isDraining = false
    }

    /// Makes `voice` empty and ready for new audio. What it was playing fades out.
    private func retireVoice() {
        guard engine.isRunning, player.isPlaying else {
            voice.stop()
            return
        }
        retiredVoice.stop()
        swap(&voice, &retiredVoice)
        let retired = retiredVoice
        retired.fadeOut()
        Task { [weak self] in
            try? await Task.sleep(for: Self.fadeOutTime)
            // It may have become the active voice again in the meantime.
            guard let self, self.retiredVoice === retired else { return }
            retired.stop()
        }
    }

    /// Renders and schedules again from `time` in the track being heard.
    private func restartStream(at time: TimeInterval) {
        guard let segment else { return }
        discardScheduledAudio()
        self.segment = Segment(track: segment.track, duration: segment.duration, streamStart: 0, trackStart: time)
        pendingRestart = (track: segment.track, time: time)
        renderIfNeeded()
    }

    private func renderIfNeeded() {
        guard let renderer, !isRendering, !hasRenderedEverything,
              scheduledBlocks < Self.maximumScheduledBlocks else { return }
        isRendering = true
        let epoch = epoch
        let restart = pendingRestart
        pendingRestart = nil
        // Once the transition is rendered, what follows it is not known yet.
        let upcoming = pendingSegment == nil ? upcoming : nil
        let settings = audioSettings
        Task { [weak self] in
            do {
                if let restart {
                    try await renderer.restart(with: restart.track, at: restart.time, epoch: epoch)
                }
                let block = try await renderer.nextBlock(upcoming: upcoming, settings: settings, epoch: epoch)
                self?.schedule(block, epoch: epoch)
            } catch {
                self?.renderingFailed(error, epoch: epoch)
            }
        }
    }

    private func schedule(_ block: RenderedBlock?, epoch: Int) {
        guard epoch == self.epoch else { return }
        isRendering = false
        guard let block else { return }

        if let transition = block.transition {
            guard transition.track.id == upcoming?.id else {
                // The queue changed while this block was being rendered.
                restartStream(at: currentTime)
                return
            }
            pendingSegment = Segment(
                track: transition.track,
                duration: transition.duration,
                streamStart: scheduledFrames + Int64(transition.frameOffset),
                trackStart: 0
            )
        }
        // `upcoming` may have been set while the last block was being rendered.
        hasRenderedEverything = block.isLast && (upcoming == nil || pendingSegment != nil || block.buffer.frameLength == 0)

        if block.buffer.frameLength > 0 {
            scheduledBlocks += 1
            scheduledFrames += Int64(block.buffer.frameLength)
            // Without a device (tests), nothing is ever reported as played back.
            let callbackType: AVAudioPlayerNodeCompletionCallbackType =
                engine.isInManualRenderingMode ? .dataRendered : .dataPlayedBack
            player.scheduleBuffer(block.buffer, completionCallbackType: callbackType) { [weak self] _ in
                Task { @MainActor [weak self] in self?.blockPlayed(epoch: epoch) }
            }
        }
        startPlayerIfReady()
        finishIfDone()
        renderIfNeeded()
    }

    private func startPlayerIfReady() {
        guard wantsPlayback, engine.isRunning, !player.isPlaying,
              scheduledBlocks >= Self.blocksNeededToStart || hasRenderedEverything else { return }
        player.play()
    }

    private func blockPlayed(epoch: Int) {
        // Stopping a player also reports its blocks; those are rendered again on resuming.
        guard epoch == self.epoch, !needsRestart else { return }
        scheduledBlocks -= 1
        if let pendingSegment, playedFrames() >= pendingSegment.streamStart {
            segment = pendingSegment
            self.pendingSegment = nil
            upcoming = nil
            onEvent?(.advanced(to: pendingSegment.track.id))
            // The handler may have started something else.
            guard epoch == self.epoch else { return }
        }
        finishIfDone()
        renderIfNeeded()
    }

    private func finishIfDone() {
        guard isDone, !isDraining else { return }
        isDraining = true
        let epoch = epoch
        Task { [weak self] in
            try? await Task.sleep(for: Self.fadeOutTime)
            guard let self, epoch == self.epoch else { return }
            self.isDraining = false
            // Paused or continued with another track in the meantime?
            if self.isDone { self.finish() }
        }
    }

    private var isDone: Bool {
        hasRenderedEverything && scheduledBlocks == 0 && !hasFinished && wantsPlayback
    }

    private func finish() {
        hasFinished = true
        wantsPlayback = false
        player.stop()
        engine.pause()
        if let renderingError {
            onEvent?(.decodeError(reason: renderingError))
        } else {
            onEvent?(.finished(successfully: true))
        }
    }

    private func renderingFailed(_ error: any Error, epoch: Int) {
        guard epoch == self.epoch else { return }
        isRendering = false
        hasRenderedEverything = true
        renderingError = error.localizedDescription
        startPlayerIfReady()
        finishIfDone()
    }

    /// Frames of the current stream that have been played. While the player is not
    /// running this is the last known value.
    private func playedFrames() -> Int64 {
        if wantsPlayback, player.isPlaying,
           let nodeTime = player.lastRenderTime,
           let playerTime = player.playerTime(forNodeTime: nodeTime),
           playerTime.isSampleTimeValid {
            // The node keeps counting if it runs out of audio, so limit to what it was given.
            lastPlayedFrames = min(max(playerTime.sampleTime, lastPlayedFrames), scheduledFrames)
        }
        return lastPlayedFrames
    }
}
