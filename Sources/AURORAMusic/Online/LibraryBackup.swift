import Foundation

/// What an account keeps of the library: which songs from the internet there are, the favourites
/// and the playlists. The music itself is downloaded again from its source. Songs imported from
/// the user's own files cannot be found again anywhere, so they are not part of it.
struct LibraryBackup: Codable, Equatable, Sendable {
    struct Song: Codable, Equatable, Sendable {
        /// `OnlineTrack.id`.
        let id: String
        let title: String
        let artist: String
        let album: String
        let duration: Double
        var page: String?
        var license: String?
        var isFavorite = false
    }

    struct List: Codable, Equatable, Sendable {
        let name: String
        /// `Song.id`s in the user's order.
        var songs: [String]
    }

    var songs: [Song] = []
    var playlists: [List] = []
    var stations: [OnlineTrack] = []

    var isEmpty: Bool { songs.isEmpty && playlists.isEmpty && stations.isEmpty }

    /// Songs that have not come back from the account yet stay in it, in their playlists too.
    /// Without this, saving in the middle of a restoration would lose them.
    func keeping(_ awaited: Set<String>, of earlier: LibraryBackup) -> LibraryBackup {
        let present = Set(songs.map(\.id))
        let missing = awaited.subtracting(present)
        guard !missing.isEmpty else { return self }
        var result = self
        result.songs += earlier.songs.filter { missing.contains($0.id) }
        for list in earlier.playlists {
            let lost = list.songs.filter(missing.contains)
            guard !lost.isEmpty else { continue }
            if let index = result.playlists.firstIndex(where: { $0.name == list.name }) {
                result.playlists[index].songs += lost.filter { !result.playlists[index].songs.contains($0) }
            } else {
                result.playlists.append(List(name: list.name, songs: lost))
            }
        }
        return result
    }
}

extension LibraryBackup.Song {
    /// The song at the Internet Archive; its address follows from its identifier.
    var archiveTrack: OnlineTrack? {
        guard id.hasPrefix("archive:") else { return nil }
        let path = String(id.dropFirst("archive:".count))
        guard let album = path.split(separator: "/").first.map(String.init), path.count > album.count + 1,
              let address = URL(string: "https://archive.org/download")?.appending(path: path) else { return nil }
        return OnlineTrack(
            id: id, source: .internetArchive, title: title, artist: artist, album: self.album, duration: duration,
            artworkURL: URL(string: "https://archive.org/services/img")?.appending(path: album),
            streamURL: address, downloadURL: address, pageURL: page.flatMap { URL(string: $0) }, license: license
        )
    }
}
