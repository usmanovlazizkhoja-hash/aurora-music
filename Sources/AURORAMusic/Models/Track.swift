import Foundation
import SwiftData

@Model
final class Track {
    @Attribute(.unique) var id: UUID
    var title: String
    var artist: String
    var album: String
    var fileName: String
    var duration: Double
    var dateAdded: Date
    /// SHA-256 of the imported file. Optional to keep existing SwiftData stores migratable.
    var contentHash: String?

    // Properties below were added after the first schema. Each is optional or has a
    // default value so that existing stores can be migrated automatically.
    var trackNumber: Int?
    /// File name inside the library's `Artwork` folder.
    var artworkFileName: String?
    var isFavorite: Bool = false
    var playCount: Int = 0
    var lastPlayedAt: Date?
    /// Inverse of `Playlist.tracks`. Without it a track could belong to one playlist only.
    var playlists: [Playlist] = []

    init(
        id: UUID = UUID(),
        title: String,
        artist: String = "Unknown Artist",
        album: String = "Unknown Album",
        fileName: String,
        duration: Double = 0,
        dateAdded: Date = .now,
        contentHash: String? = nil,
        trackNumber: Int? = nil,
        artworkFileName: String? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.fileName = fileName
        self.duration = duration
        self.dateAdded = dateAdded
        self.contentHash = contentHash
        self.trackNumber = trackNumber
        self.artworkFileName = artworkFileName
    }
}
