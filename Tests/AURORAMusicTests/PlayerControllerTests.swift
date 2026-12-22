import XCTest
@testable import AURORAMusic

@MainActor
final class PlayerControllerTests: XCTestCase {

    // MARK: - Play / pause / resume / stop

    func testInitialStateIsIdleAndDoesNotActivateAudioSession() {
        let h = PlayerHarness()

        XCTAssertEqual(h.controller.status, .idle)
        XCTAssertNil(h.controller.currentTrack)
        XCTAssertFalse(h.controller.isPlaying)
        XCTAssertEqual(h.session.activateCount, 0, "The session must not be activated before playback starts")
        XCTAssertTrue(h.remote.isRegistered)
    }

    func testPlayLoadsTrackActivatesSessionAndStartsPlayback() async {
        let h = PlayerHarness()
        let track = PlayableTrack.fixture(title: "Aurora", artist: "Borealis")

        await h.controller.play(track)

        XCTAssertEqual(h.controller.status, .playing)
        XCTAssertTrue(h.controller.isPlaying)
        XCTAssertEqual(h.controller.currentTrack, track)
        XCTAssertEqual(h.engine.loadedTrack, track)
        XCTAssertTrue(h.engine.isPlaying)
        XCTAssertEqual(h.controller.duration, 200)
        XCTAssertEqual(h.session.activateCount, 1)
        XCTAssertNil(h.controller.playbackError)
    }

    func testPlayPublishesNowPlayingWithTitleAndArtist() async throws {
        let h = PlayerHarness()
        await h.controller.play(.fixture(title: "Aurora", artist: "Borealis", album: "Lights"))

        let info = try XCTUnwrap(h.nowPlaying.latest)
        XCTAssertEqual(info.title, "Aurora")
        XCTAssertEqual(info.artist, "Borealis")
        XCTAssertEqual(info.album, "Lights")
        XCTAssertEqual(info.duration, 200)
        XCTAssertEqual(info.playbackRate, 1)
    }

    func testClosingKeepsTheQueueAndThePosition() async {
        let h = PlayerHarness()
        let tracks = [PlayableTrack.fixture(title: "One"), .fixture(title: "Two")]
        await h.controller.playQueue(tracks)
        h.engine.currentTime = 42
        h.controller.close()
        XCTAssertTrue(h.controller.isClosed)
        XCTAssertFalse(h.engine.isPlaying)
        XCTAssertNil(h.nowPlaying.latest)
        XCTAssertEqual(h.controller.queue, tracks)
        XCTAssertEqual(h.controller.currentTime, 42)

        await h.controller.playQueue(tracks)
        XCTAssertFalse(h.controller.isClosed)
        XCTAssertTrue(h.controller.isPlaying)
        XCTAssertEqual(h.engine.currentTime, 42, "The same song continues where it stopped")

        h.controller.close()
        await h.controller.playQueue(tracks, startingAt: 1)
        XCTAssertFalse(h.controller.isClosed)
        XCTAssertEqual(h.controller.currentTrack?.title, "Two")
        XCTAssertEqual(h.nowPlaying.latest?.title, "Two")
    }

    func testPauseThenResume() async {
        let h = PlayerHarness()
        await h.controller.play(.fixture())

        h.engine.currentTime = 42
        h.controller.pause()

        XCTAssertEqual(h.controller.status, .paused)
        XCTAssertFalse(h.engine.isPlaying)
        XCTAssertEqual(h.controller.currentTime, 42)
        XCTAssertEqual(h.nowPlaying.latest?.playbackRate, 0)
        XCTAssertEqual(h.nowPlaying.latest?.elapsedTime, 42)

        await h.controller.resume()

        XCTAssertEqual(h.controller.status, .playing)
        XCTAssertTrue(h.engine.isPlaying)
        XCTAssertEqual(h.session.activateCount, 2, "Resuming re-activates the session")
        XCTAssertEqual(h.nowPlaying.latest?.playbackRate, 1)
    }

    func testTogglePlayPauseAlternatesState() async {
        let h = PlayerHarness()
        await h.controller.play(.fixture())

        await h.controller.togglePlayPause()
        XCTAssertEqual(h.controller.status, .paused)

        await h.controller.togglePlayPause()
        XCTAssertEqual(h.controller.status, .playing)
    }

    func testTogglePlayPauseWithoutTrackDoesNothing() async {
        let h = PlayerHarness()

        await h.controller.togglePlayPause()

        XCTAssertEqual(h.controller.status, .idle)
        XCTAssertEqual(h.engine.playCallCount, 0)
        XCTAssertEqual(h.session.activateCount, 0)
    }

    func testPauseWhenNotPlayingIsIgnored() {
        let h = PlayerHarness()

        h.controller.pause()

        XCTAssertEqual(h.controller.status, .idle)
        XCTAssertEqual(h.engine.pauseCallCount, 0)
    }

    func testStopUnloadsTrackClearsNowPlayingAndDeactivatesSession() async {
        let h = PlayerHarness()
        await h.controller.play(.fixture())

        h.controller.stop()

        XCTAssertEqual(h.controller.status, .idle)
        XCTAssertNil(h.controller.currentTrack)
        XCTAssertEqual(h.controller.currentTime, 0)
        XCTAssertEqual(h.controller.duration, 0)
        XCTAssertNil(h.engine.loadedTrack)
        XCTAssertNil(h.nowPlaying.latest)
        XCTAssertEqual(h.session.deactivateCount, 1)
    }

    func testDirectPlayCreatesSingleItemQueueAndPersistsIt() async {
        let h = PlayerHarness()
        let track = PlayableTrack.fixture(title: "Standalone")

        await h.controller.play(track)

        XCTAssertEqual(h.controller.queue, [track])
        XCTAssertEqual(h.controller.queueIndex, 0)
        XCTAssertEqual(h.queuePersistence.snapshot?.tracks, [track])
        XCTAssertEqual(h.queuePersistence.snapshot?.currentTrackID, track.id)
    }

    func testPlayQueuePersistsOrderAndPlaybackModes() async {
        let h = PlayerHarness()
        let first = PlayableTrack.fixture(title: "First")
        let second = PlayableTrack.fixture(title: "Second")
        let third = PlayableTrack.fixture(title: "Third")

        await h.controller.playQueue([first, second, third], startingAt: 1)
        h.controller.toggleShuffle()
        h.controller.cycleRepeatMode()

        let snapshot = try! XCTUnwrap(h.queuePersistence.snapshot)
        XCTAssertEqual(snapshot.tracks, [first, second, third])
        XCTAssertEqual(snapshot.queueIndex, 1)
        XCTAssertEqual(snapshot.currentTrackID, second.id)
        XCTAssertTrue(snapshot.shuffleEnabled)
        XCTAssertEqual(snapshot.repeatMode, .all)
    }

    func testNextAndPreviousNavigateWithinQueue() async {
        let h = PlayerHarness()
        let first = PlayableTrack.fixture(title: "First")
        let second = PlayableTrack.fixture(title: "Second")
        let third = PlayableTrack.fixture(title: "Third")

        await h.controller.playQueue([first, second, third])
        await h.controller.next()
        XCTAssertEqual(h.controller.currentTrack, second)
        XCTAssertEqual(h.controller.queueIndex, 1)

        await h.controller.next()
        XCTAssertEqual(h.controller.currentTrack, third)
        XCTAssertEqual(h.controller.queueIndex, 2)

        await h.controller.previous()
        XCTAssertEqual(h.controller.currentTrack, second)
        XCTAssertEqual(h.controller.queueIndex, 1)
    }

    func testShufflePreviousReturnsToActualPreviouslyPlayedTrack() async {
        let h = PlayerHarness()
        let tracks = (1...5).map { PlayableTrack.fixture(title: "Shuffle \($0)") }
        await h.controller.playQueue(tracks)
        h.controller.toggleShuffle()

        await h.controller.next()
        let secondPlayed = try! XCTUnwrap(h.controller.currentTrack)
        await h.controller.next()
        let thirdPlayed = try! XCTUnwrap(h.controller.currentTrack)
        XCTAssertNotEqual(secondPlayed.id, thirdPlayed.id)

        await h.controller.previous()
        XCTAssertEqual(h.controller.currentTrack?.id, secondPlayed.id)
    }

    func testShuffleVisitsEveryOtherTrackBeforeStartingANewCycle() async {
        let h = PlayerHarness()
        let tracks = (1...5).map { PlayableTrack.fixture(title: "Cycle \($0)") }
        await h.controller.playQueue(tracks)
        h.controller.toggleShuffle()
        var visited = Set<UUID>()
        visited.insert(try! XCTUnwrap(h.controller.currentTrack?.id))

        for _ in 0..<tracks.count - 1 {
            await h.controller.next()
            visited.insert(try! XCTUnwrap(h.controller.currentTrack?.id))
        }

        XCTAssertEqual(visited.count, tracks.count, "Shuffle must visit every queued track once per cycle")
        let previousID = h.controller.currentTrack?.id
        await h.controller.next()
        XCTAssertNotEqual(h.controller.currentTrack?.id, previousID, "A new cycle must not immediately repeat the current track")
    }

    func testRepeatAllWrapsToFirstTrackAtQueueEnd() async {
        let h = PlayerHarness()
        let first = PlayableTrack.fixture(title: "First")
        let second = PlayableTrack.fixture(title: "Second")

        await h.controller.playQueue([first, second], startingAt: 1)
        h.controller.cycleRepeatMode()
        await h.controller.next()

        XCTAssertEqual(h.controller.currentTrack, first)
        XCTAssertEqual(h.controller.queueIndex, 0)
    }

    func testRepeatOneAutomaticallyRestartsFinishedTrack() async {
        let h = PlayerHarness()
        let track = PlayableTrack.fixture(title: "Repeat")
        await h.controller.playQueue([track])
        h.controller.cycleRepeatMode()
        h.controller.cycleRepeatMode()

        h.engine.simulateFinish(successfully: true)
        await h.controller.lastRemoteCommandTask?.value

        XCTAssertEqual(h.controller.currentTrack, track)
        XCTAssertEqual(h.engine.loadRequests.count, 2)
        XCTAssertEqual(h.controller.status, .playing)
    }

    func testPausePersistsPlaybackPosition() async {
        let h = PlayerHarness()
        await h.controller.play(.fixture())
        h.engine.currentTime = 37

        h.controller.pause()

        XCTAssertEqual(h.queuePersistence.snapshot?.currentTime, 37)
    }

    func testRestoreQueueAfterControllerRecreation() async throws {
        let h = PlayerHarness()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([0x01]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let track = PlayableTrack(id: UUID(), title: "Restored", artist: "Artist", album: "Album", fileURL: file, duration: 180)
        h.queuePersistence.save(PlaybackQueueSnapshot(
            tracks: [track], currentTrackID: track.id, queueIndex: 0,
            shuffleEnabled: true, repeatMode: .all, currentTime: 52
        ))

        let engine = FakePlaybackEngine()
        let session = FakeAudioSession()
        let events = FakeAudioSessionEvents()
        let nowPlaying = FakeNowPlaying()
        let remote = FakeRemoteCommands()
        let restored = PlayerController(
            engine: engine, audioSession: session, sessionEvents: events,
            nowPlaying: nowPlaying, remoteCommands: remote,
            queuePersistence: h.queuePersistence, progressUpdateInterval: nil
        )

        XCTAssertEqual(restored.queue, [track])
        XCTAssertEqual(restored.currentTrack, track)
        XCTAssertEqual(restored.queueIndex, 0)
        XCTAssertEqual(restored.currentTime, 52)
        XCTAssertEqual(restored.status, .paused)
        XCTAssertTrue(restored.shuffleEnabled)
        XCTAssertEqual(restored.repeatMode, .all)

        await restored.resume()
        XCTAssertEqual(engine.loadRequests, [track])
        XCTAssertEqual(engine.seekRequests.last, 52)
        XCTAssertEqual(restored.status, .playing)
    }

    // MARK: - Failure handling

    func testLoadFailureLeavesConsistentIdleStateAndExposesError() async {
        let h = PlayerHarness()
        let first = PlayableTrack.fixture(title: "First")
        await h.controller.play(first)
        XCTAssertEqual(h.controller.status, .playing)

        h.engine.loadError = PlaybackError.fileNotFound(fileName: "missing.m4a")
        await h.controller.play(.fixture(title: "Second"))

        XCTAssertEqual(h.controller.status, .idle)
        XCTAssertNil(h.controller.currentTrack, "No track may be reported as current after a failed load")
        XCTAssertFalse(h.controller.isPlaying)
        XCTAssertFalse(h.engine.isPlaying, "The previous track must not keep playing")
        XCTAssertNil(h.engine.loadedTrack)
        XCTAssertEqual(h.controller.playbackError, .fileNotFound(fileName: "missing.m4a"))
        XCTAssertNil(h.nowPlaying.latest)
        XCTAssertEqual(h.session.deactivateCount, 1)
    }

    func testNonPlaybackErrorFromEngineIsMappedToCannotOpenFile() async {
        let h = PlayerHarness()
        h.engine.loadError = FakeError(message: "boom")
        let track = PlayableTrack.fixture(title: "Broken")

        await h.controller.play(track)

        XCTAssertEqual(
            h.controller.playbackError,
            .cannotOpenFile(fileName: track.fileURL.lastPathComponent, reason: "boom")
        )
        XCTAssertEqual(h.controller.status, .idle)
    }

    func testSessionActivationFailureKeepsTrackPausedWithError() async {
        let h = PlayerHarness()
        h.session.activationError = FakeError(message: "Session busy")
        let track = PlayableTrack.fixture()

        await h.controller.play(track)

        XCTAssertEqual(h.controller.status, .paused)
        XCTAssertEqual(h.controller.currentTrack, track)
        XCTAssertEqual(h.engine.playCallCount, 0, "The engine must not start without an active session")
        XCTAssertEqual(h.controller.playbackError, .sessionActivationFailed(reason: "Session busy"))

        // Retrying after the session becomes available works and clears the error.
        h.session.activationError = nil
        await h.controller.resume()
        XCTAssertEqual(h.controller.status, .playing)
        XCTAssertNil(h.controller.playbackError)
    }

    func testEngineRefusingToPlayReportsPlaybackStartFailed() async {
        let h = PlayerHarness()
        h.engine.playSucceeds = false

        await h.controller.play(.fixture())

        XCTAssertEqual(h.controller.status, .paused)
        XCTAssertNotNil(h.controller.currentTrack)
        XCTAssertEqual(h.controller.playbackError, .playbackStartFailed)
    }

    func testClearErrorResetsError() async {
        let h = PlayerHarness()
        h.engine.loadError = PlaybackError.playbackStartFailed
        await h.controller.play(.fixture())
        XCTAssertNotNil(h.controller.playbackError)

        h.controller.clearError()

        XCTAssertNil(h.controller.playbackError)
    }

    func testSuccessfulPlayClearsPreviousError() async {
        let h = PlayerHarness()
        h.engine.loadError = PlaybackError.playbackStartFailed
        await h.controller.play(.fixture())

        h.engine.loadError = nil
        await h.controller.play(.fixture())

        XCTAssertNil(h.controller.playbackError)
        XCTAssertEqual(h.controller.status, .playing)
    }

    func testNewerPlayRequestWinsOverSlowerEarlierLoad() async {
        let h = PlayerHarness()
        h.engine.holdsLoads = true
        let first = PlayableTrack.fixture(title: "First")
        let second = PlayableTrack.fixture(title: "Second")

        let firstTask = Task { await h.controller.play(first) }
        let firstPending = await waitUntil { h.engine.pendingLoadCount == 1 }
        XCTAssertTrue(firstPending)
        let secondTask = Task { await h.controller.play(second) }
        let secondPending = await waitUntil { h.engine.pendingLoadCount == 2 }
        XCTAssertTrue(secondPending)

        // The newer request finishes first, then the stale one completes.
        h.engine.completePendingLoad(for: second)
        await secondTask.value
        h.engine.completePendingLoad(for: first)
        await firstTask.value

        XCTAssertEqual(h.controller.currentTrack, second)
        XCTAssertEqual(h.engine.loadedTrack, second)
        XCTAssertEqual(h.controller.status, .playing)
        XCTAssertEqual(h.engine.playCallCount, 1)
        XCTAssertNil(h.controller.playbackError)
    }

    func testStateWhileLoadingShowsRequestedTrack() async {
        let h = PlayerHarness()
        h.engine.holdsLoads = true
        let track = PlayableTrack.fixture(title: "Pending")

        let task = Task { await h.controller.play(track) }
        let pending = await waitUntil { h.engine.pendingLoadCount == 1 }
        XCTAssertTrue(pending)

        XCTAssertEqual(h.controller.status, .loading)
        XCTAssertEqual(h.controller.currentTrack, track)
        XCTAssertEqual(h.session.activateCount, 0)

        h.engine.completePendingLoad(for: track)
        await task.value
        XCTAssertEqual(h.controller.status, .playing)
    }

    // MARK: - Track completion

    func testSuccessfulCompletionRewindsPausesAndReleasesSession() async {
        let h = PlayerHarness()
        let track = PlayableTrack.fixture()
        await h.controller.play(track)
        h.engine.currentTime = 200

        h.engine.simulateFinish(successfully: true)

        XCTAssertEqual(h.controller.status, .paused)
        XCTAssertEqual(h.controller.currentTrack, track, "The finished track stays selected")
        XCTAssertEqual(h.controller.currentTime, 0)
        XCTAssertEqual(h.engine.seekRequests.last, 0)
        XCTAssertEqual(h.session.deactivateCount, 1)
        XCTAssertEqual(h.nowPlaying.latest?.playbackRate, 0)
        XCTAssertNil(h.controller.playbackError)

        // Playing again replays the track.
        await h.controller.togglePlayPause()
        XCTAssertEqual(h.controller.status, .playing)
    }

    func testUnsuccessfulCompletionReportsDecodingError() async {
        let h = PlayerHarness()
        await h.controller.play(.fixture())

        h.engine.simulateFinish(successfully: false)

        XCTAssertEqual(h.controller.status, .paused)
        XCTAssertEqual(h.controller.playbackError, .decodingFailed(reason: "Playback ended unexpectedly."))
    }

    func testDecodeErrorPausesAndReportsError() async {
        let h = PlayerHarness()
        await h.controller.play(.fixture())

        h.engine.simulateDecodeError("Corrupt frame")

        XCTAssertEqual(h.controller.status, .paused)
        XCTAssertFalse(h.engine.isPlaying)
        XCTAssertEqual(h.controller.playbackError, .decodingFailed(reason: "Corrupt frame"))
    }

    func testCompletionEventWhenIdleIsIgnored() {
        let h = PlayerHarness()

        h.engine.simulateFinish(successfully: true)

        XCTAssertEqual(h.controller.status, .idle)
        XCTAssertEqual(h.session.deactivateCount, 0)
    }

    // MARK: - Progress and seeking

    func testRefreshProgressReadsEngineTime() async {
        let h = PlayerHarness()
        await h.controller.play(.fixture())

        h.engine.currentTime = 42.5
        h.controller.refreshProgress()

        XCTAssertEqual(h.controller.currentTime, 42.5)
    }

    func testPeriodicProgressUpdatesWhilePlaying() async {
        let h = PlayerHarness(progressUpdateInterval: .milliseconds(10))
        await h.controller.play(.fixture())

        h.engine.currentTime = 12
        let updated = await waitUntil { h.controller.currentTime == 12 }

        XCTAssertTrue(updated, "currentTime should be refreshed periodically while playing")
        h.controller.stop()
    }

    func testSeekMovesPlayheadAndUpdatesNowPlaying() async {
        let h = PlayerHarness()
        await h.controller.play(.fixture())

        h.controller.seek(to: 60)

        XCTAssertEqual(h.engine.seekRequests.last, 60)
        XCTAssertEqual(h.controller.currentTime, 60)
        XCTAssertEqual(h.nowPlaying.latest?.elapsedTime, 60)
    }

    func testSeekIsClampedToTrackBounds() async {
        let h = PlayerHarness()
        await h.controller.play(.fixture())

        h.controller.seek(to: 500)
        XCTAssertEqual(h.controller.currentTime, 200)

        h.controller.seek(to: -5)
        XCTAssertEqual(h.controller.currentTime, 0)
    }

    func testSeekWhilePausedKeepsPausedState() async {
        let h = PlayerHarness()
        await h.controller.play(.fixture())
        h.controller.pause()

        h.controller.seek(to: 30)

        XCTAssertEqual(h.controller.status, .paused)
        XCTAssertEqual(h.controller.currentTime, 30)
    }

    func testSeekWithoutTrackIsIgnored() {
        let h = PlayerHarness()

        h.controller.seek(to: 10)

        XCTAssertTrue(h.engine.seekRequests.isEmpty)
        XCTAssertEqual(h.controller.currentTime, 0)
    }

    // MARK: - Interruptions

    func testInterruptionPausesAndResumesWhenSystemAllows() async {
        let h = PlayerHarness()
        await h.controller.play(.fixture())

        h.sessionEvents.send(.interruptionBegan)
        XCTAssertEqual(h.controller.status, .paused)
        XCTAssertFalse(h.engine.isPlaying)

        h.sessionEvents.send(.interruptionEnded(shouldResume: true))
        XCTAssertEqual(h.controller.status, .playing)
        XCTAssertEqual(h.session.activateCount, 2, "The session is re-activated after an interruption")
    }

    func testInterruptionEndedWithoutShouldResumeStaysPaused() async {
        let h = PlayerHarness()
        await h.controller.play(.fixture())

        h.sessionEvents.send(.interruptionBegan)
        h.sessionEvents.send(.interruptionEnded(shouldResume: false))

        XCTAssertEqual(h.controller.status, .paused)
        XCTAssertEqual(h.engine.playCallCount, 1)
    }

    func testInterruptionDoesNotResumeTrackTheUserHadPaused() async {
        let h = PlayerHarness()
        await h.controller.play(.fixture())
        h.controller.pause()

        h.sessionEvents.send(.interruptionBegan)
        h.sessionEvents.send(.interruptionEnded(shouldResume: true))

        XCTAssertEqual(h.controller.status, .paused)
        XCTAssertEqual(h.engine.playCallCount, 1)
    }

    func testUserPauseDuringInterruptionPreventsAutoResume() async {
        let h = PlayerHarness()
        await h.controller.play(.fixture())

        h.sessionEvents.send(.interruptionBegan)
        // After the interruption began, the user starts another track and pauses it:
        // the stale interruption must not resume anything.
        await h.controller.play(.fixture(title: "Other"))
        h.controller.pause()
        h.sessionEvents.send(.interruptionEnded(shouldResume: true))

        XCTAssertEqual(h.controller.status, .paused)
    }

    // MARK: - Route changes

    func testHeadphoneDisconnectionPausesPlayback() async {
        let h = PlayerHarness()
        await h.controller.play(.fixture())

        h.sessionEvents.send(.oldOutputDeviceUnavailable)

        XCTAssertEqual(h.controller.status, .paused)
        XCTAssertFalse(h.engine.isPlaying)
        XCTAssertEqual(h.engine.pauseCallCount, 1)
        XCTAssertEqual(h.nowPlaying.latest?.playbackRate, 0)
    }

    func testHeadphoneDisconnectionWhilePausedChangesNothing() async {
        let h = PlayerHarness()
        await h.controller.play(.fixture())
        h.controller.pause()

        h.sessionEvents.send(.oldOutputDeviceUnavailable)

        XCTAssertEqual(h.controller.status, .paused)
        XCTAssertEqual(h.engine.pauseCallCount, 1)
    }

    // MARK: - Media services reset

    func testMediaServicesResetReloadsTrackAtPreviousPositionOnResume() async {
        let h = PlayerHarness()
        let track = PlayableTrack.fixture()
        await h.controller.play(track)
        h.engine.currentTime = 30
        h.controller.refreshProgress()

        h.sessionEvents.send(.mediaServicesReset)

        XCTAssertEqual(h.controller.status, .paused)
        XCTAssertEqual(h.controller.currentTrack, track)
        XCTAssertEqual(h.controller.currentTime, 30)
        XCTAssertNil(h.engine.loadedTrack, "Audio objects are discarded after a reset")
        XCTAssertEqual(h.session.invalidateCount, 1)

        await h.controller.resume()

        XCTAssertEqual(h.engine.loadRequests.count, 2)
        XCTAssertEqual(h.engine.seekRequests.last, 30)
        XCTAssertEqual(h.controller.currentTime, 30)
        XCTAssertEqual(h.controller.status, .playing)
    }

    func testMediaServicesResetWhenIdleOnlyInvalidatesSession() {
        let h = PlayerHarness()

        h.sessionEvents.send(.mediaServicesReset)

        XCTAssertEqual(h.controller.status, .idle)
        XCTAssertEqual(h.session.invalidateCount, 1)
    }

    // MARK: - Remote commands

    func testRemoteCommandsWithoutTrackReportNoActionableItem() {
        let h = PlayerHarness()

        XCTAssertFalse(h.remote.send(.play))
        XCTAssertFalse(h.remote.send(.togglePlayPause))
        XCTAssertEqual(h.controller.status, .idle)
    }

    func testRemotePauseAndPlay() async {
        let h = PlayerHarness()
        await h.controller.play(.fixture())

        XCTAssertTrue(h.remote.send(.pause))
        XCTAssertEqual(h.controller.status, .paused)

        XCTAssertTrue(h.remote.send(.play))
        await h.controller.lastRemoteCommandTask?.value
        XCTAssertEqual(h.controller.status, .playing)
    }

    func testRemoteTogglePlayPause() async {
        let h = PlayerHarness()
        await h.controller.play(.fixture())

        XCTAssertTrue(h.remote.send(.togglePlayPause))
        XCTAssertEqual(h.controller.status, .paused)

        XCTAssertTrue(h.remote.send(.togglePlayPause))
        await h.controller.lastRemoteCommandTask?.value
        XCTAssertEqual(h.controller.status, .playing)
    }

    func testRemoteChangePlaybackPositionSeeks() async {
        let h = PlayerHarness()
        await h.controller.play(.fixture())

        XCTAssertTrue(h.remote.send(.changePlaybackPosition(75)))

        XCTAssertEqual(h.controller.currentTime, 75)
        XCTAssertEqual(h.engine.seekRequests.last, 75)
    }

    func testRemotePlayWhilePlayingIsHarmless() async {
        let h = PlayerHarness()
        await h.controller.play(.fixture())

        XCTAssertTrue(h.remote.send(.play))

        XCTAssertEqual(h.controller.status, .playing)
        XCTAssertEqual(h.engine.playCallCount, 1)
    }
}
