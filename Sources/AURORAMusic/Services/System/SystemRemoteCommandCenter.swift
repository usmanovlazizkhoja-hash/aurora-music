import Foundation
import MediaPlayer

/// `RemoteCommandRegistering` backed by `MPRemoteCommandCenter`.
///
/// Enables play, pause, toggle play/pause, next/previous track and scrubbing.
/// Interval skipping and seek-forward/backward are disabled: iOS would show them in
/// place of the track buttons.
@MainActor
final class SystemRemoteCommandCenter: RemoteCommandRegistering {
    private let center: MPRemoteCommandCenter
    private var registrations: [(command: MPRemoteCommand, target: Any)] = []

    init(center: MPRemoteCommandCenter = .shared()) {
        self.center = center
    }

    func register(handler: @escaping @MainActor @Sendable (RemoteCommand) -> Bool) {
        unregister()

        addTarget(to: center.playCommand, handler: handler) { _ in .play }
        addTarget(to: center.pauseCommand, handler: handler) { _ in .pause }
        addTarget(to: center.togglePlayPauseCommand, handler: handler) { _ in .togglePlayPause }
        addTarget(to: center.nextTrackCommand, handler: handler) { _ in .nextTrack }
        addTarget(to: center.previousTrackCommand, handler: handler) { _ in .previousTrack }
        addTarget(to: center.changePlaybackPositionCommand, handler: handler) { event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return nil }
            return .changePlaybackPosition(event.positionTime)
        }

        let unsupported: [MPRemoteCommand] = [
            center.skipForwardCommand,
            center.skipBackwardCommand,
            center.seekForwardCommand,
            center.seekBackwardCommand,
        ]
        for command in unsupported {
            command.isEnabled = false
        }
    }

    func unregister() {
        for registration in registrations {
            registration.command.removeTarget(registration.target)
        }
        registrations.removeAll()
    }

    private func addTarget(
        to command: MPRemoteCommand,
        handler: @escaping @MainActor @Sendable (RemoteCommand) -> Bool,
        map: @escaping @Sendable (MPRemoteCommandEvent) -> RemoteCommand?
    ) {
        command.isEnabled = true
        let target = command.addTarget { event in
            guard let remoteCommand = map(event) else { return .commandFailed }
            return SystemRemoteCommandCenter.dispatch(remoteCommand, to: handler)
        }
        registrations.append((command: command, target: target))
    }

    /// MediaPlayer delivers command events on the main thread in practice, but this is
    /// not guaranteed by the API contract. Handle synchronously on the main thread (so the
    /// returned status is accurate) and fall back to an asynchronous hop otherwise.
    nonisolated private static func dispatch(
        _ command: RemoteCommand,
        to handler: @escaping @MainActor @Sendable (RemoteCommand) -> Bool
    ) -> MPRemoteCommandHandlerStatus {
        if Thread.isMainThread {
            return MainActor.assumeIsolated {
                handler(command) ? .success : .noActionableNowPlayingItem
            }
        }
        Task { @MainActor in
            _ = handler(command)
        }
        return .success
    }
}
