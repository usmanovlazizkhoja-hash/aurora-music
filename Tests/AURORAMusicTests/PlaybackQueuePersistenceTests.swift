import XCTest
@testable import AURORAMusic

@MainActor
final class PlaybackQueuePersistenceTests: XCTestCase {
    func testUserDefaultsPersistenceRoundTripsSnapshot() throws {
        let suiteName = "AURORA.PlaybackQueueTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let persistence = UserDefaultsPlaybackQueuePersistence(defaults: defaults)
        let track = PlayableTrack.fixture(title: "Persisted track")
        let snapshot = PlaybackQueueSnapshot(
            tracks: [track],
            currentTrackID: track.id,
            queueIndex: 0,
            shuffleEnabled: true,
            repeatMode: .one,
            currentTime: 24.5
        )

        persistence.save(snapshot)

        XCTAssertEqual(persistence.load(), snapshot)
        persistence.clear()
        XCTAssertNil(persistence.load())
    }

    func testSavedTracksAreResolvedInsideTheCurrentMusicDirectory() throws {
        let suiteName = "AURORA.PlaybackQueueTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let track = PlayableTrack(
            id: UUID(), title: "Moved", artist: "Artist", album: "Album",
            fileURL: URL(fileURLWithPath: "/old-container/Documents/AURORAMusic/song.m4a"),
            duration: 10,
            artworkURL: URL(fileURLWithPath: "/old-container/Documents/AURORAMusic/Artwork/cover.jpg")
        )
        UserDefaultsPlaybackQueuePersistence(defaults: defaults).save(PlaybackQueueSnapshot(
            tracks: [track], currentTrackID: track.id, queueIndex: 0,
            shuffleEnabled: false, repeatMode: .off, currentTime: 0
        ))

        let persistence = UserDefaultsPlaybackQueuePersistence(
            defaults: defaults,
            musicDirectory: URL(fileURLWithPath: "/new-container/Documents/AURORAMusic", isDirectory: true)
        )

        let restored = try XCTUnwrap(persistence.load()?.tracks.first)
        XCTAssertEqual(restored.fileURL.path, "/new-container/Documents/AURORAMusic/song.m4a")
        XCTAssertEqual(restored.artworkURL?.path, "/new-container/Documents/AURORAMusic/Artwork/cover.jpg")
    }
}
