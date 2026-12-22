import XCTest
@testable import AURORAMusic

/// How the controller plans the next track and follows an engine that moves on by itself.
@MainActor
final class ContinuousPlaybackTests: XCTestCase {
    private let tracks = ["A", "B", "C", "D"].map { PlayableTrack.fixture(title: $0) }

    func testTheNextTrackIsAnnouncedAndFollowed() async {
        let harness = PlayerHarness()
        var started: [UUID] = []
        harness.controller.onTrackStarted = { started.append($0) }
        await harness.controller.playQueue(tracks)
        XCTAssertEqual(harness.engine.upcoming, tracks[1])

        harness.engine.simulateAdvance()

        XCTAssertEqual(harness.controller.currentTrack, tracks[1])
        XCTAssertEqual(harness.controller.queueIndex, 1)
        XCTAssertEqual(harness.controller.status, .playing)
        XCTAssertEqual(harness.nowPlaying.latest?.title, "B")
        XCTAssertEqual(harness.engine.upcoming, tracks[2])
        XCTAssertEqual(harness.engine.loadRequests.count, 1)
        XCTAssertEqual(started, [tracks[0].id, tracks[1].id])
    }

    func testNothingIsAnnouncedAfterTheLastTrack() async {
        let harness = PlayerHarness()
        await harness.controller.playQueue(tracks, startingAt: 3)
        XCTAssertNil(harness.engine.upcoming)
        harness.controller.cycleRepeatMode()
        XCTAssertEqual(harness.engine.upcoming, tracks[0])
        harness.controller.cycleRepeatMode()
        XCTAssertEqual(harness.engine.upcoming, tracks[3], "Repeat one continues with the same track")
        harness.engine.simulateAdvance()
        XCTAssertEqual(harness.controller.queueIndex, 3)
        XCTAssertEqual(harness.engine.upcoming, tracks[3])
    }

    func testQueueChangesReplaceTheAnnouncedTrack() async {
        let harness = PlayerHarness()
        await harness.controller.playQueue(tracks)
        await harness.controller.playNext(tracks[3])
        XCTAssertEqual(harness.engine.upcoming, tracks[3])
        harness.controller.removeFromQueue(at: [1])
        XCTAssertEqual(harness.engine.upcoming, tracks[1])
        harness.controller.moveQueueItem(from: [2], to: 1)
        XCTAssertEqual(harness.engine.upcoming, tracks[2])
    }

    func testSleepAtEndOfTrackStopsContinuousPlayback() async {
        let harness = PlayerHarness()
        await harness.controller.playQueue(tracks)
        harness.controller.sleepAtEndOfTrack()
        XCTAssertNil(harness.engine.upcoming)
        harness.controller.cancelSleepTimer()
        XCTAssertEqual(harness.engine.upcoming, tracks[1])
    }

    func testShuffleKeepsItsChoiceAndPlaysEveryTrackOnce() async {
        let harness = PlayerHarness()
        await harness.controller.playQueue(tracks)
        harness.controller.toggleShuffle()
        var played = [tracks[0].id]
        for _ in 0..<3 {
            let announced = harness.engine.upcoming
            XCTAssertNotNil(announced)
            harness.controller.seek(to: 10)
            // Replans the next track, which must not change the random choice.
            harness.controller.setNormalizationGain(-1, for: tracks[0].id)
            XCTAssertEqual(harness.engine.upcoming, announced)
            harness.engine.simulateAdvance()
            XCTAssertEqual(harness.controller.currentTrack, announced)
            played.append(harness.controller.currentTrack?.id ?? UUID())
        }
        XCTAssertEqual(Set(played).count, 4)
        XCTAssertNil(harness.engine.upcoming)
    }

    func testATrackQueuedAgainWhileShufflingIsPlayedAgain() async {
        let harness = PlayerHarness()
        await harness.controller.playQueue(Array(tracks.prefix(2)))
        harness.controller.toggleShuffle()
        harness.engine.simulateAdvance()
        XCTAssertNil(harness.engine.upcoming)
        await harness.controller.addToQueue(tracks[0])
        XCTAssertEqual(harness.engine.upcoming, tracks[0])
    }

    func testNextPlaysTheAnnouncedShuffleTrack() async {
        let harness = PlayerHarness()
        await harness.controller.playQueue(tracks)
        harness.controller.toggleShuffle()
        let announced = harness.engine.upcoming
        await harness.controller.next()
        XCTAssertEqual(harness.controller.currentTrack, announced)
    }

    func testSettingsAndLateMeasurementsReachTheEngine() async {
        let harness = PlayerHarness()
        await harness.controller.playQueue(tracks)
        var settings = AudioSettings()
        settings.crossfadeSeconds = 4
        harness.controller.apply(settings)
        XCTAssertEqual(harness.engine.audioSettings, settings)

        harness.controller.setNormalizationGain(-3, for: tracks[1].id)
        XCTAssertEqual(harness.engine.upcoming?.normalizationGain, -3)
    }

    func testMediaServicesResetRebuildsTheEngine() async {
        let harness = PlayerHarness()
        await harness.controller.playQueue(tracks)
        harness.sessionEvents.send(.mediaServicesReset)
        XCTAssertEqual(harness.engine.resetCallCount, 1)
        await harness.controller.resume()
        XCTAssertEqual(harness.controller.status, .playing)
        XCTAssertEqual(harness.engine.upcoming, tracks[1])
    }
}
