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
    /// Integrated loudness in LUFS and sample peak (1 is full scale); `nil` until measured.
    var loudness: Double?
    var peak: Double?
    /// For songs saved from the internet: `OnlineTrack.id`, the song's page and its licence.
    var onlineID: String?
    var sourcePage: String?
    var license: String?
    /// Inverse of `Playlist.tracks`. Without it a track could belong to one playlist only.
    var playlists: [Playlist] = []

    init(
        id: UUID = UUID(),
        title: String,
        artist: String = Track.unknownArtist,
        album: String = Track.unknownAlbum,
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

extension Track {
    /// Stored when a file has no tag. Views show the translated `displayArtist` and
    /// `displayAlbum` instead.
    static let unknownArtist = "Unknown Artist"
    static let unknownAlbum = "Unknown Album"

    static var localizedUnknownAlbum: String { String(localized: "Unknown Album") }

    var displayArtist: String {
        artist == Self.unknownArtist ? String(localized: "Unknown Artist") : artist
    }

    var displayAlbum: String {
        album == Self.unknownAlbum ? Self.localizedUnknownAlbum : album
    }

    /// Loudness every track is brought to, in LUFS.
    static let targetLoudness = -14.0

    /// Decibels that bring the track to `targetLoudness`. Quiet tracks are raised only as
    /// far as their loudest sample allows, so normalisation never causes clipping.
    var normalizationGain: Double? {
        guard let loudness, let peak, peak > 0 else { return nil }
        return min(Self.targetLoudness - loudness, max(-20 * log10(peak), 0))
    }
}
