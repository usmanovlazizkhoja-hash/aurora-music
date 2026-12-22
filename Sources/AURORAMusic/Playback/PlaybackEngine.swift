import Foundation

/// Asynchronous notifications from a `PlaybackEngine`.
enum PlaybackEngineEvent: Equatable, Sendable {
    /// The loaded item reached its end. `successfully` is `false` when playback ended
    /// because of a decoding problem.
    case finished(successfully: Bool)
    /// A decoding error occurred during playback.
    case decodeError(reason: String)
}

/// Low-level playback of a single item.
///
/// An engine knows nothing about the library, the UI, the audio session, Now Playing
/// or remote commands; `PlayerController` coordinates those. Implementations must:
/// - perform blocking file work (opening, parsing, prebuffering) off the main thread
///   inside `load(_:)`;
/// - throw `CancellationError` from `load(_:)` when a newer `load(_:)` or `stop()`
///   superseded it, and never install a superseded item;
/// - deliver `onEvent` callbacks on the main actor and only for the current item.
@MainActor
protocol PlaybackEngine: AnyObject {
    var onEvent: (@MainActor (PlaybackEngineEvent) -> Void)? { get set }

    var isPlaying: Bool { get }
    /// Current position of the loaded item in seconds; 0 when nothing is loaded.
    var currentTime: TimeInterval { get }
    /// Duration of the loaded item in seconds; 0 when nothing is loaded.
    var duration: TimeInterval { get }

    /// Playback speed, 1 being normal. Kept across loads.
    var rate: Float { get set }

    /// Replaces any loaded item with `track`, prepared but not playing.
    /// Throws `PlaybackError` on failure, or `CancellationError` when superseded.
    func load(_ track: PlayableTrack) async throws

    /// Starts or resumes the loaded item. Returns `false` if playback did not start.
    func play() -> Bool
    func pause()
    /// Stops playback, releases the loaded item and cancels any in-flight load.
    func stop()
    /// Moves the playhead. Values are clamped to `0...duration`.
    func seek(to time: TimeInterval)
}
