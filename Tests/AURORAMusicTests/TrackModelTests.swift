import XCTest
@testable import AURORAMusic

final class TrackModelTests: XCTestCase {
    func testTrackInitializesWithExpectedMetadata() {
        let track = Track(
            title: "Aurora Demo",
            artist: "Unknown Artist",
            album: "Unknown Album",
            fileName: "demo.mp3"
        )

        XCTAssertEqual(track.title, "Aurora Demo")
        XCTAssertEqual(track.artist, "Unknown Artist")
        XCTAssertEqual(track.fileName, "demo.mp3")
    }
}
