import SwiftData
import XCTest
@testable import AURORAMusic

@MainActor
final class PlaylistModelTests: XCTestCase {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Track.self, Playlist.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    private func insertTracks(_ titles: [String], into context: ModelContext) -> [Track] {
        titles.map { title in
            let track = Track(title: title, fileName: "\(title).m4a")
            context.insert(track)
            return track
        }
    }

    func testPlaylistTrimsNameAndStartsEmpty() {
        let playlist = Playlist(name: "  Night Drive  ")
        XCTAssertEqual(playlist.name, "Night Drive")
        XCTAssertTrue(playlist.tracks.isEmpty)
    }

    func testPlaylistCanBeCreatedWithTracks() {
        let track = Track(title: "Midnight City", artist: "M83", fileName: "midnight-city.m4a")
        let playlist = Playlist(name: "Electronic", tracks: [track])
        XCTAssertEqual(playlist.tracks.map(\.id), [track.id])
    }

    func testTrackCanBelongToSeveralPlaylists() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let track = insertTracks(["Shared"], into: context)[0]
        let first = Playlist(name: "First")
        let second = Playlist(name: "Second")
        context.insert(first)
        context.insert(second)

        first.add(track)
        try context.save()
        second.add(track)
        try context.save()

        XCTAssertTrue(first.contains(track))
        XCTAssertTrue(second.contains(track))
    }

    func testOrderSurvivesSavingAndEditing() throws {
        let container = try makeContainer()
        let tracks = insertTracks(["C", "A", "D", "B"], into: container.mainContext)
        let playlist = Playlist(name: "Ordered")
        container.mainContext.insert(playlist)
        tracks.forEach(playlist.add)
        try container.mainContext.save()

        let reloaded = try XCTUnwrap(ModelContext(container).fetch(FetchDescriptor<Playlist>()).first)
        XCTAssertEqual(reloaded.orderedTracks.map(\.title), ["C", "A", "D", "B"])

        playlist.moveTracks(from: IndexSet(integer: 0), to: 3)
        XCTAssertEqual(playlist.orderedTracks.map(\.title), ["A", "D", "C", "B"])

        playlist.removeTracks(at: IndexSet(integer: 1))
        XCTAssertEqual(playlist.orderedTracks.map(\.title), ["A", "C", "B"])
    }
}
