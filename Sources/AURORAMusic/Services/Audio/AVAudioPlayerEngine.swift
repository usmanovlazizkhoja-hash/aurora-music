import AVFoundation
import Foundation

/// `PlaybackEngine` backed by `AVAudioPlayer`: the "simple player" users can switch to if
/// `AudioGraphEngine` misbehaves on their device. It plays one track at a time and ignores
/// the sound settings.
@MainActor
final class AVAudioPlayerEngine: NSObject, PlaybackEngine {
    var onEvent: (@MainActor (PlaybackEngineEvent) -> Void)?

    /// Stored only to satisfy the protocol; this engine has no equalizer or crossfade.
    var audioSettings = AudioSettings()

    private var player: AVAudioPlayer?
    /// Incremented by `load(_:)` and `stop()` so that a superseded load never installs its player.
    private var loadToken = 0

    var rate: Float = 1 {
        didSet { player?.rate = rate }
    }

    var isPlaying: Bool { player?.isPlaying ?? false }
    var currentTime: TimeInterval { player?.currentTime ?? 0 }
    var duration: TimeInterval { player?.duration ?? 0 }

    func load(_ track: PlayableTrack) async throws {
        loadToken += 1
        let token = loadToken
        releasePlayer()

        let url = track.fileURL
        // Opening the file and prebuffering are blocking I/O: do them off the main actor.
        let prepared = try await Task.detached(priority: .userInitiated) {
            try AVAudioPlayerEngine.makePreparedPlayer(url: url)
        }.value

        guard token == loadToken else {
            throw CancellationError()
        }
        prepared.player.delegate = self
        prepared.player.rate = rate
        player = prepared.player
    }

    func play() -> Bool {
        player?.play() ?? false
    }

    func pause() {
        player?.pause()
    }

    func stop() {
        loadToken += 1
        releasePlayer()
    }

    func seek(to time: TimeInterval) {
        guard let player else { return }
        player.currentTime = min(max(time, 0), player.duration)
    }

    /// Not supported: the track finishes and the controller loads the next one.
    func setUpcoming(_ track: PlayableTrack?) {}

    func reset() { stop() }

    private func releasePlayer() {
        guard let player else { return }
        player.delegate = nil
        player.stop()
        self.player = nil
    }

    private func handleFinished(playerID: ObjectIdentifier, successfully: Bool) {
        guard let player, ObjectIdentifier(player) == playerID else { return }
        onEvent?(.finished(successfully: successfully))
    }

    private func handleDecodeError(playerID: ObjectIdentifier, reason: String) {
        guard let player, ObjectIdentifier(player) == playerID else { return }
        onEvent?(.decodeError(reason: reason))
    }

    nonisolated private static func makePreparedPlayer(url: URL) throws -> PreparedPlayer {
        let fileName = url.lastPathComponent
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            throw PlaybackError.fileNotFound(fileName: fileName)
        }

        let player: AVAudioPlayer
        do {
            player = try AVAudioPlayer(contentsOf: url)
        } catch {
            throw PlaybackError.cannotOpenFile(fileName: fileName, reason: error.localizedDescription)
        }

        // Must be set before `prepareToPlay()` for `rate` to take effect.
        player.enableRate = true
        guard player.prepareToPlay() else {
            throw PlaybackError.cannotOpenFile(
                fileName: fileName,
                reason: String(localized: "The file could not be prepared for playback.")
            )
        }
        return PreparedPlayer(player: player)
    }
}

extension AVAudioPlayerEngine: AVAudioPlayerDelegate {
    // AVFoundation does not document the delegate callback thread, so hop to the main
    // actor explicitly. Only Sendable values (an object identifier, a Bool, a String)
    // cross the boundary; the player itself does not.
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let playerID = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            self?.handleFinished(playerID: playerID, successfully: flag)
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        let playerID = ObjectIdentifier(player)
        let reason = error?.localizedDescription ?? "Unknown decoding error."
        Task { @MainActor [weak self] in
            self?.handleDecodeError(playerID: playerID, reason: reason)
        }
    }
}

/// Transfers ownership of an `AVAudioPlayer` created on a background thread to the main
/// actor. `@unchecked Sendable` is sound here because the creating task returns the box
/// and keeps no reference, so the player is never accessed concurrently.
private final class PreparedPlayer: @unchecked Sendable {
    let player: AVAudioPlayer

    init(player: AVAudioPlayer) {
        self.player = player
    }
}
