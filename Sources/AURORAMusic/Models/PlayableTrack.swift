import Foundation

/// Immutable, `Sendable` snapshot of everything playback needs to know about a track.
///
/// The playback layer never receives SwiftData `Track` objects: those are bound to a
/// `ModelContext` and are not safe to share across concurrency domains. Views create a
/// snapshot at the moment the user asks to play something.
struct PlayableTrack: Identifiable, Equatable, Codable, Sendable {
    let id: UUID
    var title: String
    var artist: String
    let album: String
    let fileURL: URL
    /// Duration from library metadata. May be 0 when unknown; the engine's reported
    /// duration takes precedence once the file is loaded.
    let duration: TimeInterval
    let artworkURL: URL?
    /// Decibels that bring the track to the common loudness; `nil` until it was measured.
    var normalizationGain: Double?

    init(
        id: UUID,
        title: String,
        artist: String,
        album: String,
        fileURL: URL,
        duration: TimeInterval,
        artworkURL: URL? = nil,
        normalizationGain: Double? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.fileURL = fileURL
        self.duration = duration
        self.artworkURL = artworkURL
        self.normalizationGain = normalizationGain
    }

    /// Creates a snapshot from a library record. Call this on the actor that owns the
    /// record's `ModelContext` (the main actor for the app's main context).
    init(track: Track, fileURL: URL, artworkURL: URL? = nil) {
        self.init(
            id: track.id,
            title: track.title,
            artist: track.displayArtist,
            album: track.displayAlbum,
            fileURL: fileURL,
            duration: track.duration,
            artworkURL: artworkURL,
            normalizationGain: track.normalizationGain
        )
    }

    /// The same track with its files looked up in `musicDirectory` by name.
    func relocated(to musicDirectory: URL) -> PlayableTrack {
        PlayableTrack(
            id: id,
            title: title,
            artist: artist,
            album: album,
            fileURL: musicDirectory.appending(path: fileURL.lastPathComponent, directoryHint: .notDirectory),
            duration: duration,
            artworkURL: artworkURL.map {
                LibraryStore.artworkDirectory(in: musicDirectory)
                    .appending(path: $0.lastPathComponent, directoryHint: .notDirectory)
            },
            normalizationGain: normalizationGain
        )
    }
}
