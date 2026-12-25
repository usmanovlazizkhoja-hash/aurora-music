import SwiftData
import XCTest
@testable import AURORAMusic

/// The models exactly as version 0.1.0 (1) stored them.
private enum FirstReleaseSchema: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] { [Track.self, Playlist.self] }

    @Model
    final class Track {
        @Attribute(.unique) var id: UUID
        var title: String
        var artist: String
        var album: String
        var fileName: String
        var duration: Double
        var dateAdded: Date
        var contentHash: String?
        var trackNumber: Int?
        var artworkFileName: String?
        var isFavorite: Bool = false
        var playCount: Int = 0
        var lastPlayedAt: Date?
        var playlists: [Playlist] = []

        init(title: String) {
            id = UUID()
            self.title = title
            artist = "Artist"
            album = "Album"
            fileName = "song.mp3"
            duration = 60
            dateAdded = .now
        }
    }

    @Model
    final class Playlist {
        @Attribute(.unique) var id: UUID
        var name: String
        var createdAt: Date
        @Relationship(deleteRule: .nullify, inverse: \Track.playlists) var tracks: [Track]
        var trackOrder: [UUID] = []

        init(name: String, tracks: [Track]) {
            id = UUID()
            self.name = name
            createdAt = .now
            self.tracks = tracks
            trackOrder = tracks.map(\.id)
        }
    }
}

@MainActor
final class LibraryMigrationTests: XCTestCase {
    func testALibraryFromTheFirstReleaseSurvivesTheUpdate() throws {
        let directory = URL.temporaryDirectory.appending(path: "Migration-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appending(path: "library.store")

        try autoreleasepool {
            let old = try ModelContainer(
                for: Schema(versionedSchema: FirstReleaseSchema.self),
                configurations: ModelConfiguration(schema: Schema(versionedSchema: FirstReleaseSchema.self), url: store)
            )
            let song = FirstReleaseSchema.Track(title: "Song")
            song.isFavorite = true
            song.playCount = 7
            old.mainContext.insert(song)
            old.mainContext.insert(FirstReleaseSchema.Playlist(name: "Evening", tracks: [song]))
            try old.mainContext.save()
        }

        let updated = try ModelContainer(
            for: Track.self, Playlist.self, ListeningEntry.self,
            configurations: ModelConfiguration(url: store)
        )
        let song = try XCTUnwrap(updated.mainContext.fetch(FetchDescriptor<Track>()).first)
        XCTAssertEqual(song.title, "Song")
        XCTAssertTrue(song.isFavorite)
        XCTAssertEqual(song.playCount, 7)
        XCTAssertNil(song.loudness)
        let playlist = try XCTUnwrap(updated.mainContext.fetch(FetchDescriptor<Playlist>()).first)
        XCTAssertEqual(playlist.orderedTracks.map(\.title), ["Song"])
        song.loudness = -10
        try updated.mainContext.save()
    }
}
