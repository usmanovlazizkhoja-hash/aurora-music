import Foundation

// Abstractions over the iOS system services that `PlayerController` coordinates.
// Real implementations live in `Services/Audio` and `Services/System`; tests inject
// fakes. Keeping these protocols free of AVFoundation/MediaPlayer types lets the
// controller be unit-tested without a device.

// MARK: - Audio session

@MainActor
protocol AudioSessionControlling: AnyObject {
    /// Configures the playback category if needed and activates the session.
    /// Called immediately before playback starts, never at app launch.
    func activate() throws
    /// Deactivates the session and lets other apps resume their audio.
    /// Failures are logged, not thrown: there is nothing the caller can do about them.
    func deactivate()
    /// Forgets any cached configuration so the next `activate()` reconfigures the
    /// session from scratch. Required after a media-services reset.
    func invalidateConfiguration()
}

/// Audio-session notifications that require a playback decision, already parsed into
/// a `Sendable` form.
enum AudioSessionEvent: Equatable, Sendable {
    case interruptionBegan
    case interruptionEnded(shouldResume: Bool)
    /// The previous output route became unavailable (for example, wired headphones were
    /// unplugged or a Bluetooth device disconnected).
    case oldOutputDeviceUnavailable
    /// The system's media services were reset; all audio objects are invalid.
    case mediaServicesReset
}

@MainActor
protocol AudioSessionEventSource: AnyObject {
    /// Begins delivering events to `handler` on the main actor. Replaces any previous handler.
    func start(handler: @escaping @MainActor @Sendable (AudioSessionEvent) -> Void)
}

// MARK: - Now Playing

struct NowPlayingInfo: Equatable, Sendable {
    let title: String
    let artist: String
    let album: String
    let duration: TimeInterval
    let elapsedTime: TimeInterval
    /// The playback speed while playing, 0 while paused. The system extrapolates elapsed time from this.
    let playbackRate: Double
    var artworkURL: URL? = nil
}

@MainActor
protocol NowPlayingInfoPublishing: AnyObject {
    /// Publishes `info` to the lock screen / Control Center, or clears it when `nil`.
    func publish(_ info: NowPlayingInfo?)
}

// MARK: - Remote commands

enum RemoteCommand: Equatable, Sendable {
    case play
    case pause
    case togglePlayPause
    case changePlaybackPosition(TimeInterval)
    case nextTrack
    case previousTrack
}

@MainActor
protocol RemoteCommandRegistering: AnyObject {
    /// Registers `handler` for supported remote commands. The handler returns `false`
    /// when there is nothing to act on (no track loaded).
    func register(handler: @escaping @MainActor @Sendable (RemoteCommand) -> Bool)
}
