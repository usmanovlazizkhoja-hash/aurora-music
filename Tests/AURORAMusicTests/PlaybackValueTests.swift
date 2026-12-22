import XCTest
@testable import AURORAMusic

final class PlayableTrackTests: XCTestCase {
    func testSnapshotCopiesLibraryMetadata() {
        let track = Track(
            title: "Aurora Demo",
            artist: "Artist",
            album: "Album",
            fileName: "id-demo.m4a",
            duration: 123
        )
        let url = URL(fileURLWithPath: "/tmp/id-demo.m4a")

        let snapshot = PlayableTrack(track: track, fileURL: url)

        XCTAssertEqual(snapshot.id, track.id)
        XCTAssertEqual(snapshot.title, "Aurora Demo")
        XCTAssertEqual(snapshot.artist, "Artist")
        XCTAssertEqual(snapshot.album, "Album")
        XCTAssertEqual(snapshot.duration, 123)
        XCTAssertEqual(snapshot.fileURL, url)
    }
}

final class PlaybackTimeFormatterTests: XCTestCase {
    func testFormatsMinutesAndSeconds() {
        XCTAssertEqual(PlaybackTimeFormatter.string(from: 0), "0:00")
        XCTAssertEqual(PlaybackTimeFormatter.string(from: 5.9), "0:05")
        XCTAssertEqual(PlaybackTimeFormatter.string(from: 65), "1:05")
        XCTAssertEqual(PlaybackTimeFormatter.string(from: 3599), "59:59")
    }

    func testFormatsHours() {
        XCTAssertEqual(PlaybackTimeFormatter.string(from: 3725), "1:02:05")
    }

    func testHandlesInvalidValues() {
        XCTAssertEqual(PlaybackTimeFormatter.string(from: -3), "0:00")
        XCTAssertEqual(PlaybackTimeFormatter.string(from: .nan), "--:--")
        XCTAssertEqual(PlaybackTimeFormatter.string(from: .infinity), "--:--")
        XCTAssertFalse(PlaybackTimeFormatter.string(from: 1e300).isEmpty, "Huge values must not trap")
    }
}

final class PlaybackErrorTests: XCTestCase {
    func testEveryErrorHasAUserFacingDescription() {
        let errors: [PlaybackError] = [
            .fileNotFound(fileName: "a.m4a"),
            .cannotOpenFile(fileName: "a.m4a", reason: "Reason."),
            .sessionActivationFailed(reason: "Busy."),
            .playbackStartFailed,
            .decodingFailed(reason: "Corrupt."),
        ]
        for error in errors {
            XCTAssertFalse(error.localizedDescription.isEmpty)
        }
    }
}
