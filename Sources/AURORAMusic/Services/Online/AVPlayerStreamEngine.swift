import AVFoundation

/// `StreamEngine` backed by `AVPlayer`.
@MainActor
final class AVPlayerStreamEngine: NSObject, StreamEngine {
    var onEvent: (@MainActor (StreamEvent) -> Void)?

    var audioSettings = AudioSettings() {
        didSet { effects.apply(audioSettings) }
    }
    /// The equalizer that all streams pass through.
    let effects = StreamEffects()

    private let player = AVPlayer()
    private var observations: [NSKeyValueObservation] = []
    private var tokens: [any NSObjectProtocol] = []
    private var timeObserver: Any?
    /// Rises with every loaded address, so that late reports about an older one are ignored.
    private var generation = 0

    var currentTime: TimeInterval { Self.seconds(player.currentTime()) }
    var duration: TimeInterval { player.currentItem.map { Self.seconds($0.duration) } ?? 0 }

    func load(_ url: URL) {
        stop()
        let item = AVPlayerItem(url: url)
        let current = generation

        observations = [
            item.observe(\.status) { [weak self] item, _ in
                guard item.status == .failed else { return }
                let reason = item.error?.localizedDescription ?? "?"
                AppLog.online.error("The stream failed: \(reason, privacy: .public)")
                Task { @MainActor in self?.report(.failed, from: current) }
            },
            // The tracks of a stream are known only once it has been opened.
            item.observe(\.tracks, options: [.initial, .new]) { [weak self] item, _ in
                guard let track = item.tracks.lazy.compactMap(\.assetTrack).first(where: { $0.mediaType == .audio })
                else { return }
                nonisolated(unsafe) let audio = (item: item, track: track)
                Task { @MainActor in self?.addEffects(to: audio.item, track: audio.track, generation: current) }
            },
            player.observe(\.timeControlStatus) { [weak self] player, _ in
                let status = player.timeControlStatus
                guard status != .paused else { return }
                Task { @MainActor in self?.report(status == .playing ? .playing : .buffering, from: current) }
            },
        ]
        tokens = [
            (AVPlayerItem.didPlayToEndTimeNotification, StreamEvent.finished),
            (AVPlayerItem.failedToPlayToEndTimeNotification, StreamEvent.failed),
        ].map { name, event in
            NotificationCenter.default.addObserver(forName: name, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.report(event, from: current) }
            }
        }
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 2), queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated { self?.report(.progress(Self.seconds(time)), from: current) }
        }
        let output = AVPlayerItemMetadataOutput(identifiers: nil)
        output.setDelegate(self, queue: .main)
        item.add(output)
        player.replaceCurrentItem(with: item)
    }

    func play() { player.play() }
    func pause() { player.pause() }

    func seek(to time: TimeInterval) {
        player.seek(to: CMTime(seconds: time, preferredTimescale: 600))
    }

    func stop() {
        generation += 1
        observations.forEach { $0.invalidate() }
        observations = []
        tokens.forEach { NotificationCenter.default.removeObserver($0) }
        tokens = []
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    private func addEffects(to item: AVPlayerItem, track: AVAssetTrack, generation: Int) {
        // Streams that deliver no track (HLS) play without the equalizer.
        guard generation == self.generation, item.audioMix == nil, let mix = effects.makeMix(for: track) else { return }
        item.audioMix = mix
    }

    private func report(_ event: StreamEvent, from generation: Int) {
        if generation == self.generation { onEvent?(event) }
    }

    nonisolated private static func seconds(_ time: CMTime) -> TimeInterval {
        let value = time.seconds
        return value.isFinite && value > 0 ? value : 0
    }
}

extension AVPlayerStreamEngine: AVPlayerItemMetadataOutputPushDelegate {
    nonisolated func metadataOutput(
        _ output: AVPlayerItemMetadataOutput,
        didOutputTimedMetadataGroups groups: [AVTimedMetadataGroup],
        from track: AVPlayerItemTrack?
    ) {
        // Metadata items do not change once delivered.
        nonisolated(unsafe) let found = groups.last?.items.first { $0.commonKey == .commonKeyTitle }
        guard found != nil else { return }
        // The delegate queue is the main queue.
        MainActor.assumeIsolated {
            let current = generation
            Task {
                guard let title = try? await found?.load(.stringValue) else { return }
                report(.announcement(title), from: current)
            }
        }
    }
}
