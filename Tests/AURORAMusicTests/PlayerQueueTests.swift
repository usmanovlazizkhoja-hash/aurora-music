import XCTest
@testable import AURORAMusic

/// Queue behaviour: failures, end of queue, "Play Next", deletion, and the sleep timer.
@MainActor
final class PlayerQueueTests: XCTestCase {
    private func makeTracks(_ count: Int) -> [PlayableTrack] {
        (1...count).map { PlayableTrack.fixture(title: "Track \($0)") }
    }

    // MARK: - Tracks that cannot be loaded

    func testNextSkipsTracksThatFailToLoad() async {
        let h = PlayerHarness()
        let tracks = makeTracks(4)
        h.engine.brokenTrackIDs = [tracks[1].id, tracks[2].id]
        await h.controller.playQueue(tracks)

        await h.controller.next()

        XCTAssertEqual(h.controller.currentTrack, tracks[3])
        XCTAssertEqual(h.controller.status, .playing)
        XCTAssertNil(h.controller.playbackError)
    }

    func testAutomaticAdvanceSkipsABrokenTrack() async {
        let h = PlayerHarness()
        let tracks = makeTracks(3)
        h.engine.brokenTrackIDs = [tracks[1].id]
        await h.controller.playQueue(tracks)

        h.engine.simulateFinish(successfully: true)
        await h.controller.lastRemoteCommandTask?.value

        XCTAssertEqual(h.controller.currentTrack, tracks[2])
        XCTAssertEqual(h.controller.status, .playing)
    }

    func testNextContinuesAfterTheTrackThatFailed() async {
        let h = PlayerHarness()
        let tracks = makeTracks(3)
        h.engine.brokenTrackIDs = [tracks[1].id]

        await h.controller.playQueue(tracks, startingAt: 1)
        XCTAssertEqual(h.controller.status, .idle)
        XCTAssertNotNil(h.controller.playbackError)

        await h.controller.next()
        XCTAssertEqual(h.controller.currentTrack, tracks[2])
    }

    func testAllTracksBrokenEndsWithAnError() async {
        let h = PlayerHarness()
        let tracks = makeTracks(3)
        h.engine.brokenTrackIDs = Set(tracks.map(\.id))
        await h.controller.playQueue(tracks)
        h.controller.cycleRepeatMode()

        await h.controller.next()

        XCTAssertEqual(h.controller.status, .idle)
        XCTAssertNotNil(h.controller.playbackError)
    }

    // MARK: - End of the queue

    func testShuffleWithRepeatOffStopsAfterEveryTrackPlayed() async {
        let h = PlayerHarness()
        let tracks = makeTracks(4)
        await h.controller.playQueue(tracks)
        h.controller.toggleShuffle()

        for _ in 0..<10 {
            h.engine.simulateFinish(successfully: true)
            await h.controller.lastRemoteCommandTask?.value
        }

        XCTAssertEqual(Set(h.engine.loadRequests.map(\.id)), Set(tracks.map(\.id)))
        XCTAssertEqual(h.engine.loadRequests.count, 4, "No track may play twice")
        XCTAssertEqual(h.controller.status, .paused)
    }

    func testNextOnLastTrackKeepsItSelected() async {
        let h = PlayerHarness()
        let tracks = makeTracks(2)
        await h.controller.playQueue(tracks, startingAt: 1)
        h.engine.currentTime = 50

        await h.controller.next()

        XCTAssertEqual(h.controller.currentTrack, tracks[1])
        XCTAssertEqual(h.controller.status, .paused)
        XCTAssertEqual(h.controller.currentTime, 0)
    }

    // MARK: - Editing the queue

    func testPlayNextInsertsAfterCurrentTrack() async {
        let h = PlayerHarness()
        let tracks = makeTracks(3)
        let inserted = PlayableTrack.fixture(title: "Inserted")
        await h.controller.playQueue(tracks)

        await h.controller.playNext(inserted)

        XCTAssertEqual(h.controller.queue, [tracks[0], inserted, tracks[1], tracks[2]])
        await h.controller.next()
        XCTAssertEqual(h.controller.currentTrack, inserted)
    }

    func testPlayNextIsHonouredWhileShuffling() async {
        let h = PlayerHarness()
        let tracks = makeTracks(20)
        await h.controller.playQueue(tracks)
        h.controller.toggleShuffle()

        await h.controller.playNext(tracks[13])
        await h.controller.next()

        XCTAssertEqual(h.controller.currentTrack, tracks[13])
    }

    func testAddingAQueuedTrackMovesItInsteadOfDuplicatingIt() async {
        let h = PlayerHarness()
        let tracks = makeTracks(3)
        await h.controller.playQueue(tracks, startingAt: 1)

        await h.controller.addToQueue(tracks[0])

        XCTAssertEqual(h.controller.queue, [tracks[1], tracks[2], tracks[0]])
        XCTAssertEqual(h.controller.queueIndex, 0)
    }

    func testCurrentTrackCannotBeRemovedFromQueue() async {
        let h = PlayerHarness()
        let tracks = makeTracks(3)
        await h.controller.playQueue(tracks, startingAt: 1)

        h.controller.removeFromQueue(at: IndexSet([0, 1]))

        XCTAssertEqual(h.controller.queue, [tracks[1], tracks[2]])
        XCTAssertEqual(h.controller.queueIndex, 0)
    }

    func testDeletingThePlayingTrackMovesOnToTheFollowingOne() async {
        let h = PlayerHarness()
        let tracks = makeTracks(3)
        await h.controller.playQueue(tracks, startingAt: 1)

        await h.controller.removeDeletedTrack(id: tracks[1].id)

        XCTAssertEqual(h.controller.queue, [tracks[0], tracks[2]])
        XCTAssertEqual(h.controller.currentTrack, tracks[2])
        XCTAssertEqual(h.controller.status, .playing)
    }

    func testDeletingAnotherTrackDoesNotInterruptPlayback() async {
        let h = PlayerHarness()
        let tracks = makeTracks(3)
        await h.controller.playQueue(tracks, startingAt: 1)

        await h.controller.removeDeletedTrack(id: tracks[0].id)

        XCTAssertEqual(h.controller.currentTrack, tracks[1])
        XCTAssertEqual(h.controller.queueIndex, 0)
        XCTAssertEqual(h.engine.loadRequests.count, 1)
    }

    // MARK: - System events

    func testUnpluggingHeadphonesDuringInterruptionPreventsAutoResume() async {
        let h = PlayerHarness()
        await h.controller.play(.fixture())

        h.sessionEvents.send(.interruptionBegan)
        h.sessionEvents.send(.oldOutputDeviceUnavailable)
        h.sessionEvents.send(.interruptionEnded(shouldResume: true))

        XCTAssertEqual(h.controller.status, .paused)
        XCTAssertEqual(h.engine.playCallCount, 1)
    }

    func testRemoteNextAndPreviousChangeTrack() async {
        let h = PlayerHarness()
        let tracks = makeTracks(2)
        await h.controller.playQueue(tracks)

        XCTAssertTrue(h.remote.send(.nextTrack))
        await h.controller.lastRemoteCommandTask?.value
        XCTAssertEqual(h.controller.currentTrack, tracks[1])

        XCTAssertTrue(h.remote.send(.previousTrack))
        await h.controller.lastRemoteCommandTask?.value
        XCTAssertEqual(h.controller.currentTrack, tracks[0])
    }

    // MARK: - Speed, history and sleep timer

    func testSpeedAppliesToEngineAndNowPlaying() async {
        let h = PlayerHarness()
        await h.controller.play(.fixture())

        h.controller.setSpeed(1.5)

        XCTAssertEqual(h.engine.rate, 1.5)
        XCTAssertEqual(h.nowPlaying.latest?.playbackRate, 1.5)
    }

    func testTrackStartIsReportedOnceAndNotOnResume() async {
        let h = PlayerHarness()
        let track = PlayableTrack.fixture()
        var started: [UUID] = []
        h.controller.onTrackStarted = { started.append($0) }

        await h.controller.play(track)
        h.controller.pause()
        await h.controller.resume()

        XCTAssertEqual(started, [track.id])
    }

    func testSleepAtEndOfTrackDoesNotAdvance() async {
        let h = PlayerHarness()
        let tracks = makeTracks(2)
        await h.controller.playQueue(tracks)
        h.controller.sleepAtEndOfTrack()

        h.engine.simulateFinish(successfully: true)
        await h.controller.lastRemoteCommandTask?.value

        XCTAssertEqual(h.controller.currentTrack, tracks[0])
        XCTAssertEqual(h.controller.status, .paused)
        XCTAssertFalse(h.controller.sleepsAtEndOfTrack)
    }

    func testSleepTimerCanBeCancelled() {
        let h = PlayerHarness()

        h.controller.startSleepTimer(minutes: 15)
        XCTAssertNotNil(h.controller.sleepTimerEnd)

        h.controller.cancelSleepTimer()
        XCTAssertNil(h.controller.sleepTimerEnd)
    }
}
