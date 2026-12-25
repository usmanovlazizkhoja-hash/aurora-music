import SwiftData
import UIKit
import XCTest
@testable import AURORAMusic

@MainActor
final class LibraryTidyTests: XCTestCase {
    private var container: ModelContainer!
    private var store: LibraryStore!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        store = LibraryStore(musicDirectory: URL.temporaryDirectory.appending(path: "Tidy-\(UUID().uuidString)", directoryHint: .isDirectory))
        try FileManager.default.createDirectory(at: store.musicDirectory, withIntermediateDirectories: true)
        container = try ModelContainer(for: Track.self, Playlist.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: store.musicDirectory) }

    private func add(_ title: String, _ artist: String = "Artist", album: String = "Album", duration: Double = 200) throws -> Track {
        let track = Track(title: title, artist: artist, album: album, fileName: "\(UUID().uuidString).mp3", duration: duration)
        try Data([1]).write(to: store.url(for: track))
        context.insert(track)
        return track
    }

    private func picture() throws -> Data {
        try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { $0.fill(CGRect(x: 0, y: 0, width: 20, height: 20)) }.pngData())
    }

    func testFindsTheSameSongButNotOtherVersions() throws {
        let tracks = try [
            add("Song"), add("song!", "ARTIST", duration: 202), add("Song", duration: 260), add("Song (Remix)"), add("Song", "Other"), add("Alone"),
        ]
        tracks[1].playCount = 3
        let groups = DuplicateFinder.groups(in: tracks)
        XCTAssertEqual(groups.map { $0.tracks.map(\.id) }, [[tracks[1].id, tracks[0].id]])
    }

    func testMergingKeepsPlaylistsHeartsAndPlays() throws {
        let (kept, copy, other) = try (add("Song"), add("Song"), add("Other"))
        copy.isFavorite = true
        copy.playCount = 4
        kept.playCount = 1
        let first = Playlist(name: "First")
        let both = Playlist(name: "Both")
        context.insert(first)
        context.insert(both)
        [copy, other].forEach(first.add)
        [copy, other, kept].forEach(both.add)
        try context.save()
        let file = store.url(for: copy)
        try store.merge([kept, copy], into: kept, context: context)
        XCTAssertTrue(kept.isFavorite)
        XCTAssertEqual(kept.playCount, 5)
        XCTAssertEqual(first.orderedTracks.map(\.id), [kept.id, other.id])
        XCTAssertEqual(both.orderedTracks.map(\.id), [other.id, kept.id])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Track>()), 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.url(for: kept).path))
    }

    func testEditingNamesAndTheCoverOfAnAlbum() throws {
        let (one, two, other) = try (add("One"), add("Two"), add("Three", album: "Else"))
        try context.save()
        var changed = try store.edit(one, title: " New ", artist: "", album: "Album", cover: picture(), forWholeAlbum: true, context: context)
        XCTAssertEqual(Set(changed.map(\.id)), [one.id, two.id])
        XCTAssertEqual(one.title, "New")
        XCTAssertEqual(one.artist, Track.unknownArtist)
        let old = try XCTUnwrap(store.artworkURL(for: one))
        XCTAssertNotEqual(old, store.artworkURL(for: two))
        XCTAssertNil(other.artworkFileName)

        changed = try store.edit(one, title: "New", artist: "X", album: "Album", cover: picture(), forWholeAlbum: false, context: context)
        XCTAssertEqual(changed.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        let new = try XCTUnwrap(store.artworkURL(for: one))
        XCTAssertTrue(FileManager.default.fileExists(atPath: new.path))

        XCTAssertThrowsError(try store.edit(one, title: "Bad", artist: "X", album: "Album", cover: Data([1, 2]), forWholeAlbum: false, context: context))
        XCTAssertEqual(one.title, "New")
        XCTAssertTrue(FileManager.default.fileExists(atPath: new.path))
    }
}
