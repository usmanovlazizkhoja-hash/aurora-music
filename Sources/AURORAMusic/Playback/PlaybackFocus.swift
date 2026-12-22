import Foundation

/// The library player and the online player share one audio session, one lock screen and one
/// set of headphone buttons. `PlaybackFocus` gives them to whichever started last.
///
/// Each player receives its own ports. Activating the session through a port takes the
/// focus, and the other player is told to fall silent. What a player without the focus
/// publishes is only remembered, and shown again when the focus returns to it.
@MainActor
final class PlaybackFocus {
    enum Source: Hashable, Sendable {
        case library, online
    }

    private(set) var holder: Source = .library
    /// Called on the player that has just lost the focus.
    var onLoss: [Source: @MainActor () -> Void] = [:]

    private let session: any AudioSessionControlling
    private let nowPlaying: any NowPlayingInfoPublishing
    private var published: [Source: NowPlayingInfo] = [:]
    private var commandHandlers: [Source: @MainActor @Sendable (RemoteCommand) -> Bool] = [:]

    init(
        session: any AudioSessionControlling,
        nowPlaying: any NowPlayingInfoPublishing,
        remoteCommands: any RemoteCommandRegistering
    ) {
        self.session = session
        self.nowPlaying = nowPlaying
        remoteCommands.register { [weak self] command in
            guard let self else { return false }
            return self.commandHandlers[self.holder]?(command) ?? false
        }
    }

    func port(for source: Source) -> Port { Port(source: source, focus: self) }

    /// The online player closed: the lock screen shows the library's track again.
    func returnToLibrary() {
        guard holder != .library else { return }
        session.deactivate()
        published[holder] = nil
        holder = .library
        nowPlaying.publish(published[.library])
    }

    private func take(for source: Source) {
        guard holder != source else { return }
        let previous = holder
        holder = source
        onLoss[previous]?()
        nowPlaying.publish(published[source])
    }

    /// The system services as one of the players sees them.
    @MainActor
    final class Port: AudioSessionControlling, NowPlayingInfoPublishing, RemoteCommandRegistering {
        private let source: Source
        private let focus: PlaybackFocus

        fileprivate init(source: Source, focus: PlaybackFocus) {
            self.source = source
            self.focus = focus
        }

        func activate() throws {
            focus.take(for: source)
            try focus.session.activate()
        }

        func deactivate() {
            if focus.holder == source { focus.session.deactivate() }
        }

        func invalidateConfiguration() { focus.session.invalidateConfiguration() }

        func publish(_ info: NowPlayingInfo?) {
            focus.published[source] = info
            if focus.holder == source { focus.nowPlaying.publish(info) }
        }

        func register(handler: @escaping @MainActor @Sendable (RemoteCommand) -> Bool) {
            focus.commandHandlers[source] = handler
        }
    }
}
