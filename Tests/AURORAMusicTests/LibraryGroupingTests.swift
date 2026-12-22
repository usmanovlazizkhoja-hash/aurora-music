import XCTest
@testable import AURORAMusic

final class LibraryGroupingTests: XCTestCase {
    func testAlbumTracksFollowTrackNumbers() {
        let tracks = [
            Track(title: "Bonus", artist: "A", album: "Album", fileName: "0"),
            Track(title: "Second", artist: "A", album: "Album", fileName: "2", trackNumber: 2),
            Track(title: "First", artist: "A", album: "Album", fileName: "1", trackNumber: 1),
        ]

        let albums = TrackGroup.albums(from: tracks)

        XCTAssertEqual(albums.map(\.title), ["Album"])
        XCTAssertEqual(albums[0].tracks.map(\.title), ["First", "Second", "Bonus"])
        XCTAssertEqual(albums[0].subtitle, "A")
    }

    func testCompilationIsCreditedToVariousArtists() {
        let tracks = [
            Track(title: "One", artist: "A", album: "Hits", fileName: "1"),
            Track(title: "Two", artist: "B", album: "Hits", fileName: "2"),
        ]

        XCTAssertEqual(TrackGroup.albums(from: tracks).map(\.subtitle), ["Various Artists"])
        XCTAssertEqual(TrackGroup.artists(from: tracks).map(\.title), ["A", "B"])
    }
}
