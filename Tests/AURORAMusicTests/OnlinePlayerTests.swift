import XCTest
@testable import AURORAMusic

@MainActor
final class OnlinePlayerTests: XCTestCase {
    private var stream: FakeStreamEngine!
    private var libraryEngine: FakePlaybackEngine!
    private var session: FakeAudioSession!
    private var nowPlaying: FakeNowPlaying!
    private var commands: FakeRemoteCommands!
    private var events: FakeAudioSessionEvents!
    private var focus: PlaybackFocus!
    private var online: OnlinePlayer!
    private var library: PlayerController!

    override func setUp() async throws {
        stream = FakeStreamEngine()
        libraryEngine = FakePlaybackEngine()
        session = FakeAudioSession()
        nowPlaying = FakeNowPlaying()
        commands = FakeRemoteCommands()
        events = FakeAudioSessionEvents()
        focus = PlaybackFocus(session: session, nowPlaying: nowPlaying, remoteCommands: commands)
        online = OnlinePlayer(engine: stream, focus: focus, sessionEvents: events, loadArtwork: { _ in nil })
        let port = focus.port(for: .library)
        library = PlayerController(
            engine: libraryEngine, audioSession: port, sessionEvents: FakeAudioSessionEvents(), nowPlaying: port,
            remoteCommands: port, queuePersistence: FakePlaybackQueuePersistence(), progressUpdateInterval: nil
        )
        let controller = library!
        focus.onLoss[.library] = { controller.yieldPlayback() }
    }

    private var libraryTrack: PlayableTrack {
        PlayableTrack(id: UUID(), title: "Mine", artist: "Me", album: "A", fileURL: URL(filePath: "/mine.mp3"), duration: 200)
    }

    func testOnlineAndLibraryAreNeverHeardTogether() async {
        await library.playQueue([libraryTrack])
        XCTAssertTrue(library.isPlaying)

        online.play([.sample("one")])
        stream.onEvent?(.playing)
        XCTAssertEqual(library.status, .paused)
        XCTAssertFalse(libraryEngine.isPlaying)
        XCTAssertEqual(online.status, .playing)
        XCTAssertEqual(nowPlaying.latest?.title, "one")

        await library.resume()
        XCTAssertTrue(library.isPlaying)
        XCTAssertNil(online.current)
        XCTAssertFalse(stream.isPlaying)
        XCTAssertEqual(nowPlaying.latest?.title, "Mine")
    }

    func testHeadphoneButtonsControlWhatIsHeard() async {
        await library.playQueue([libraryTrack])
        online.play([.sample("one"), .sample("two")])
        stream.onEvent?(.playing)

        XCTAssertTrue(commands.send(.nextTrack))
        XCTAssertEqual(online.current?.title, "two")
        XCTAssertTrue(commands.send(.pause))
        XCTAssertEqual(online.status, .paused)
        XCTAssertFalse(library.isPlaying)
    }

    func testClosingOnlineReturnsTheLockScreenToTheLibrary() async {
        await library.playQueue([libraryTrack])
        online.play([.sample("one")])
        online.stop()
        XCTAssertNil(online.current)
        XCTAssertEqual(focus.holder, .library)
        XCTAssertEqual(nowPlaying.latest?.title, "Mine")
        XCTAssertEqual(nowPlaying.latest?.playbackRate, 0)
    }

    func testSongsFollowEachOtherAndTheLastOneStops() {
        online.play([.sample("one"), .sample("two")])
        stream.onEvent?(.playing)
        stream.onEvent?(.finished)
        XCTAssertEqual(online.current?.title, "two")
        stream.onEvent?(.playing)
        stream.onEvent?(.finished)
        XCTAssertEqual(online.status, .paused)
        XCTAssertEqual(online.currentTime, 0)
    }

    func testClosingKeepsTheQueueAndThePosition() {
        let songs = [OnlineTrack.sample("one"), .sample("two")]
        online.play(songs)
        stream.onEvent?(.playing)
        stream.onEvent?(.progress(42))
        online.close()
        XCTAssertTrue(online.isClosed)
        XCTAssertFalse(stream.isPlaying)
        XCTAssertNil(nowPlaying.latest)
        XCTAssertEqual(online.queue, songs)

        online.play(songs)
        XCTAssertFalse(online.isClosed)
        XCTAssertTrue(stream.isPlaying)
        XCTAssertEqual(online.currentTime, 42)
        XCTAssertEqual(stream.loaded.count, 1, "The same song continues where it stopped")

        online.close()
        online.play(songs, startingAt: 1)
        XCTAssertFalse(online.isClosed)
        XCTAssertEqual(online.current?.title, "two")
    }

    func testShuffleKeepsTheSongAndCanBeUndone() {
        let songs = (0..<20).map { OnlineTrack.sample("\($0)") }
        online.play(songs, startingAt: 3)
        online.toggleShuffle()
        XCTAssertEqual(online.current, songs[3])
        XCTAssertEqual(online.queue.first, songs[3])
        XCTAssertEqual(Set(online.queue.map(\.id)), Set(songs.map(\.id)))
        online.toggleShuffle()
        XCTAssertEqual(online.queue, songs)
        online.next()
        XCTAssertEqual(online.current, songs[4])
    }

    func testRepeating() {
        online.play([.sample("one"), .sample("two")], startingAt: 1)
        XCTAssertFalse(online.canGoForward)
        online.cycleRepeatMode()
        stream.onEvent?(.playing)
        stream.onEvent?(.finished)
        XCTAssertEqual(online.current?.title, "one")
        online.cycleRepeatMode()
        stream.onEvent?(.playing)
        stream.onEvent?(.finished)
        XCTAssertEqual(online.current?.title, "one")
        XCTAssertEqual(stream.seeks.last, 0)
        XCTAssertTrue(stream.isPlaying)
    }

    func testSoundSettingsReachTheStream() {
        var settings = AudioSettings()
        settings.isEqualizerEnabled = true
        online.apply(settings)
        XCTAssertEqual(stream.audioSettings, settings)
    }

    func testPausedRadioReturnsToTheLiveMoment() {
        online.play([.sample("jazz", source: .radio)])
        stream.onEvent?(.playing)
        stream.onEvent?(.announcement("Artist - Song"))
        XCTAssertEqual(nowPlaying.latest?.title, "Artist - Song")
        online.toggle()
        XCTAssertFalse(stream.isPlaying)
        online.toggle()
        XCTAssertEqual(stream.loaded.count, 2)
        XCTAssertTrue(stream.isPlaying)
    }

    func testAFailedStreamCanBeTriedAgain() {
        online.play([.sample("one")])
        stream.onEvent?(.failed)
        XCTAssertEqual(online.status, .failed)
        online.toggle()
        XCTAssertEqual(online.status, .buffering)
        XCTAssertEqual(stream.loaded.count, 2)
    }

    func testBrokenSongsAreSkippedButNotTheWholeQueue() {
        online.play(["one", "two", "three", "four", "five"].map { .sample($0) })
        stream.onEvent?(.failed)
        XCTAssertEqual(online.current?.title, "two")
        XCTAssertEqual(online.status, .buffering)
        stream.onEvent?(.playing)
        stream.onEvent?(.failed)
        stream.onEvent?(.failed)
        XCTAssertEqual(online.current?.title, "four")
        stream.onEvent?(.failed)
        XCTAssertEqual(online.current?.title, "four")
        XCTAssertEqual(online.status, .failed)
    }

    func testBackFromTheFirstSongWhenTheQueueRepeats() {
        online.play([.sample("one"), .sample("two")])
        online.previous()
        XCTAssertEqual(online.current?.title, "one")
        online.cycleRepeatMode()
        online.previous()
        XCTAssertEqual(online.current?.title, "two")
    }

    func testACallPausesAndResumesTheStream() {
        online.play([.sample("one")])
        stream.onEvent?(.playing)
        events.send(.interruptionBegan)
        XCTAssertEqual(online.status, .paused)
        events.send(.interruptionEnded(shouldResume: true))
        XCTAssertEqual(online.status, .buffering)
        events.send(.oldOutputDeviceUnavailable)
        XCTAssertEqual(online.status, .paused)
        events.send(.interruptionEnded(shouldResume: true))
        XCTAssertEqual(online.status, .paused)
    }

    func testAudioSessionProblemIsShownAsAFailure() {
        session.activationError = FakeError(message: "busy")
        online.play([.sample("one")])
        XCTAssertEqual(online.status, .failed)
        XCTAssertFalse(stream.isPlaying)
    }

    func testARenamedTrackIsUpdatedWhilePlaying() async {
        let track = libraryTrack
        await library.playQueue([track])
        library.updateDetails(title: "New", artist: "Name", for: track.id)
        XCTAssertEqual(library.currentTrack?.title, "New")
        XCTAssertEqual(nowPlaying.latest?.artist, "Name")
        XCTAssertTrue(library.isPlaying)
    }
}
