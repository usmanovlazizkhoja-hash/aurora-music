import AVFoundation
import CryptoKit
import Foundation
import ImageIO
import SwiftData
import UniformTypeIdentifiers

/// Owns the app-managed audio directory and the complete local import lifecycle.
/// File I/O and media inspection run away from the main actor; SwiftData mutations
/// remain on the main actor.
struct LibraryStore: Sendable {
    struct ImportedFile: Equatable, Sendable {
        let fileName: String
        let title: String
        var artist: String = Track.unknownArtist
        var album: String = Track.unknownAlbum
        var duration: Double = 0
        var contentHash: String? = nil
        var trackNumber: Int? = nil
        var artworkFileName: String? = nil
    }

    /// What an online catalogue says about a downloaded song. It takes precedence over the
    /// file's own tags, which are often missing.
    struct OnlineDetails: Sendable {
        let onlineID: String
        let title: String
        let artist: String
        let album: String?
        let trackNumber: Int?
        let sourcePage: String?
        let license: String?
        let artwork: Data?
    }

    /// What happened to each file of an import. One bad file does not affect the others.
    struct ImportSummary: Equatable, Sendable {
        var importedCount = 0
        var duplicateCount = 0
        var failedFileNames: [String] = []
    }

    private struct ImportBatch: Sendable {
        var files: [ImportedFile] = []
        var duplicateCount = 0
        var failedFileNames: [String] = []
    }

    enum ImportError: LocalizedError {
        case unreadableAudio(String)

        var errorDescription: String? {
            switch self {
            case let .unreadableAudio(name):
                return String(localized: "\(name) could not be read as a playable audio file.")
            }
        }
    }

    let musicDirectory: URL

    init(musicDirectory: URL) {
        self.musicDirectory = musicDirectory
    }

    static let live = LibraryStore(
        musicDirectory: URL.documentsDirectory.appending(path: "AURORAMusic", directoryHint: .isDirectory)
    )

    func url(for track: Track) -> URL { url(forFileName: track.fileName) }

    func url(forFileName fileName: String) -> URL {
        musicDirectory.appending(path: fileName, directoryHint: .notDirectory)
    }

    static func artworkDirectory(in musicDirectory: URL) -> URL {
        musicDirectory.appending(path: "Artwork", directoryHint: .isDirectory)
    }

    func artworkURL(for track: Track) -> URL? {
        track.artworkFileName.map {
            Self.artworkDirectory(in: musicDirectory).appending(path: $0, directoryHint: .notDirectory)
        }
    }

    func playable(_ track: Track) -> PlayableTrack {
        PlayableTrack(track: track, fileURL: url(for: track), artworkURL: artworkURL(for: track))
    }

    @MainActor
    func deleteTrack(_ track: Track, from context: ModelContext) throws {
        let fileURL = url(for: track)
        let artworkURL = self.artworkURL(for: track)
        context.delete(track)
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        if let artworkURL { try? FileManager.default.removeItem(at: artworkURL) }
        do {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
            }
        } catch {
            AppLog.library.error("Track record deleted but audio file cleanup failed: \(error.localizedDescription, privacy: .public)")
            throw error
        }
    }

    enum EditError: LocalizedError {
        case unreadableCover
        var errorDescription: String? { String(localized: "This picture could not be opened.") }
    }

    /// Changes what the library shows for a song; the file stays as it is. Returns the changed songs.
    @MainActor
    func edit(
        _ track: Track, title: String, artist: String, album: String, cover: Data?, forWholeAlbum: Bool, context: ModelContext
    ) throws -> [Track] {
        func text(_ value: String, or fallback: String) -> String {
            let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? fallback : value
        }
        var changed = [track]
        if cover != nil, forWholeAlbum {
            let (album, artist, id) = (track.album, track.artist, track.id)
            changed += try context.fetch(FetchDescriptor<Track>(
                predicate: #Predicate { $0.album == album && $0.artist == artist && $0.id != id }
            ))
        }
        // Covers come first: nothing is changed if the picture cannot be read. Every song has
        // its own copy, because deleting a song deletes its cover.
        var covers: [String] = []
        func remove(_ names: [String]) {
            let directory = Self.artworkDirectory(in: musicDirectory)
            for name in names { try? FileManager.default.removeItem(at: directory.appending(path: name, directoryHint: .notDirectory)) }
        }
        if let cover {
            for _ in changed {
                guard let name = Self.saveArtwork(cover, in: musicDirectory) else {
                    remove(covers)
                    throw EditError.unreadableCover
                }
                covers.append(name)
            }
        }
        let before = (track.title, track.artist, track.album, changed.map(\.artworkFileName))
        track.title = text(title, or: track.title)
        track.artist = text(artist, or: Track.unknownArtist)
        track.album = text(album, or: Track.unknownAlbum)
        for (song, name) in zip(changed, covers) { song.artworkFileName = name }
        do {
            try context.save()
        } catch {
            (track.title, track.artist, track.album) = (before.0, before.1, before.2)
            for (song, name) in zip(changed, before.3) { song.artworkFileName = name }
            remove(covers)
            throw error
        }
        if cover != nil { remove(before.3.compactMap { $0 }) }
        return changed
    }

    /// Imports only playable files, extracts embedded tags, and suppresses exact
    /// duplicates by SHA-256. Files that cannot be read are reported in the summary and
    /// the rest are imported. If persistence fails, every copied file is rolled back.
    /// - Parameter complete: Adds what is known about a new song before it is saved.
    @MainActor
    func importFiles(
        from urls: [URL],
        into context: ModelContext,
        completing complete: (Track) -> Void = { _ in }
    ) async throws -> ImportSummary {
        guard !urls.isEmpty else { return ImportSummary() }
        let existing = try context.fetch(FetchDescriptor<Track>())
        let knownHashes = Set(existing.compactMap(\.contentHash))
        let directory = musicDirectory

        let batch = try await Task.detached(priority: .userInitiated) {
            try await Self.inspectAndCopyFiles(urls, into: directory, excludingHashes: knownHashes)
        }.value

        let imported = batch.files
        let summary = ImportSummary(
            importedCount: imported.count,
            duplicateCount: batch.duplicateCount,
            failedFileNames: batch.failedFileNames
        )
        guard !imported.isEmpty else { return summary }

        let tracks = imported.map {
            Track(
                title: $0.title,
                artist: $0.artist,
                album: $0.album,
                fileName: $0.fileName,
                duration: $0.duration,
                contentHash: $0.contentHash,
                trackNumber: $0.trackNumber,
                artworkFileName: $0.artworkFileName
            )
        }
        for track in tracks {
            complete(track)
            context.insert(track)
        }
        do {
            try context.save()
        } catch {
            for track in tracks { context.delete(track) }
            await Task.detached(priority: .utility) {
                Self.removeFiles(imported, from: directory)
            }.value
            throw error
        }
        return summary
    }

    /// Adds one downloaded song. The caller deletes `file` afterwards. When the same recording was
    /// in the library already, that one is marked as the saved song instead.
    @MainActor
    func importDownload(_ file: URL, details: OnlineDetails, into context: ModelContext) async throws {
        let summary = try await importFiles(from: [file], into: context) { imported in
            imported.title = details.title
            imported.artist = details.artist
            imported.album = details.album ?? imported.album
            imported.trackNumber = details.trackNumber ?? imported.trackNumber
            if imported.artworkFileName == nil {
                imported.artworkFileName = details.artwork.flatMap { Self.saveArtwork($0, in: musicDirectory) }
            }
            imported.onlineID = details.onlineID
            imported.sourcePage = details.sourcePage
            imported.license = details.license
        }
        if !summary.failedFileNames.isEmpty { throw OnlineError.notAudio }
        guard summary.importedCount == 0 else { return }

        let hash: String? = try await Task.detached(priority: .userInitiated) { try Self.sha256(of: file) }.value
        let same = try context.fetch(FetchDescriptor<Track>(predicate: #Predicate { $0.contentHash == hash })).first
        guard let same, same.onlineID == nil else { return }
        same.onlineID = details.onlineID
        same.sourcePage = details.sourcePage
        same.license = details.license
        try context.save()
    }

    /// Compatibility helper retained for deterministic file-system tests. Production
    /// imports use `inspectAndCopyFiles`, which also validates and reads metadata.
    static func copyFiles(_ urls: [URL], into directory: URL) throws -> [ImportedFile] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var imported: [ImportedFile] = []
        do {
            for sourceURL in urls {
                let destinationName = "\(UUID().uuidString)-\(sourceURL.lastPathComponent)"
                let destination = directory.appending(path: destinationName, directoryHint: .notDirectory)
                try coordinatedCopy(from: sourceURL, to: destination)
                imported.append(ImportedFile(
                    fileName: destinationName,
                    title: sourceURL.deletingPathExtension().lastPathComponent
                ))
            }
            return imported
        } catch {
            removeFiles(imported, from: directory)
            throw error
        }
    }

    private static func inspectAndCopyFiles(
        _ urls: [URL],
        into directory: URL,
        excludingHashes: Set<String>
    ) async throws -> ImportBatch {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var batch = ImportBatch()
        var seenHashes = excludingHashes
        do {
            for sourceURL in urls {
                try Task.checkCancellation()
                do {
                    let hash = try sha256(of: sourceURL)
                    guard !seenHashes.contains(hash) else {
                        batch.duplicateCount += 1
                        continue
                    }
                    let file = try await importFile(sourceURL, hash: hash, into: directory)
                    batch.files.append(file)
                    seenHashes.insert(hash)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    AppLog.library.error("Import of one file failed: \(error.localizedDescription, privacy: .public)")
                    batch.failedFileNames.append(sourceURL.lastPathComponent)
                }
            }
            return batch
        } catch {
            removeFiles(batch.files, from: directory)
            throw error
        }
    }

    /// Copies one file, then validates the copy. Nothing is left behind on failure.
    private static func importFile(_ sourceURL: URL, hash: String, into directory: URL) async throws -> ImportedFile {
        let destinationName = "\(UUID().uuidString)-\(sourceURL.lastPathComponent)"
        let destination = directory.appending(path: destinationName, directoryHint: .notDirectory)
        do {
            try coordinatedCopy(from: sourceURL, to: destination)
            let metadata = try await readMetadata(from: destination)
            return ImportedFile(
                fileName: destinationName,
                title: metadata.title?.nonEmpty ?? sourceURL.deletingPathExtension().lastPathComponent,
                artist: metadata.artist?.nonEmpty ?? Track.unknownArtist,
                album: metadata.album?.nonEmpty ?? Track.unknownAlbum,
                duration: metadata.duration,
                contentHash: hash,
                trackNumber: metadata.trackNumber,
                artworkFileName: metadata.artwork.flatMap { saveArtwork($0, in: directory) }
            )
        } catch {
            // The copy may not exist if copying itself failed.
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    private struct AudioMetadata: Sendable {
        let title: String?
        let artist: String?
        let album: String?
        let duration: Double
        let trackNumber: Int?
        let artwork: Data?
    }

    private static func readMetadata(from url: URL) async throws -> AudioMetadata {
        let asset = AVURLAsset(url: url)
        let playable = try await asset.load(.isPlayable)
        guard playable else { throw ImportError.unreadableAudio(url.lastPathComponent) }

        let common = try await asset.load(.commonMetadata)
        let seconds = CMTimeGetSeconds(try await asset.load(.duration))
        // A missing track number or cover must not prevent the import.
        let all = (try? await asset.load(.metadata)) ?? []
        // The system does not reliably expose the tags of FLAC files, so they are read directly.
        let flac = FLACTags(contentsOf: url)
        let title = await stringValue(for: .commonKeyTitle, in: common)
        let artist = await stringValue(for: .commonKeyArtist, in: common)
        let album = await stringValue(for: .commonKeyAlbumName, in: common)
        let number = await trackNumber(in: all)
        let artwork = await artworkData(in: common)
        return AudioMetadata(
            title: title ?? flac?.comments["TITLE"],
            artist: artist ?? flac?.comments["ARTIST"],
            album: album ?? flac?.comments["ALBUM"],
            duration: seconds.isFinite && seconds >= 0 ? seconds : 0,
            trackNumber: number ?? flac?.comments["TRACKNUMBER"].flatMap(parseTrackNumber),
            artwork: artwork ?? flac?.picture
        )
    }

    private static func stringValue(for key: AVMetadataKey, in items: [AVMetadataItem]) async -> String? {
        guard let item = items.first(where: { $0.commonKey == key }) else { return nil }
        return try? await item.load(.stringValue)
    }

    private static func artworkData(in items: [AVMetadataItem]) async -> Data? {
        guard let item = items.first(where: { $0.commonKey == .commonKeyArtwork }) else { return nil }
        return try? await item.load(.dataValue)
    }

    private static func trackNumber(in items: [AVMetadataItem]) async -> Int? {
        if let item = items.first(where: { $0.identifier == .id3MetadataTrackNumber }) {
            let text = try? await item.load(.stringValue)
            return text.flatMap(parseTrackNumber)
        }
        if let item = items.first(where: { $0.identifier == .iTunesMetadataTrackNumber }) {
            let data = try? await item.load(.dataValue)
            return data.flatMap(parseTrackNumber)
        }
        return nil
    }

    /// ID3 stores the track number as "3" or "3/12".
    static func parseTrackNumber(_ text: String) -> Int? {
        guard let first = text.split(separator: "/").first,
              let number = Int(first.trimmingCharacters(in: .whitespaces)), number > 0 else { return nil }
        return number
    }

    /// iTunes stores the track number as the big-endian 16-bit integer at bytes 2 and 3.
    static func parseTrackNumber(_ data: Data) -> Int? {
        let bytes = [UInt8](data)
        guard bytes.count >= 4 else { return nil }
        let number = Int(bytes[2]) << 8 | Int(bytes[3])
        return number > 0 ? number : nil
    }

    /// Saves a cover as a JPEG of at most 800 pixels and returns its file name, or `nil`
    /// if the data is not a readable image.
    private static func saveArtwork(_ data: Data, in musicDirectory: URL) -> String? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 800,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }

        let directory = artworkDirectory(in: musicDirectory)
        let fileName = "\(UUID().uuidString).jpg"
        let url = directory.appending(path: fileName, directoryHint: .notDirectory)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            AppLog.library.error("Could not create the artwork folder: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.jpeg.identifier as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? fileName : nil
    }

    private static func coordinatedCopy(from source: URL, to destination: URL) throws {
        let hasAccess = source.startAccessingSecurityScopedResource()
        defer { if hasAccess { source.stopAccessingSecurityScopedResource() } }

        var coordinationError: NSError?
        var copyError: Error?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(readingItemAt: source, options: [], error: &coordinationError) { coordinatedURL in
            do {
                try FileManager.default.copyItem(at: coordinatedURL, to: destination)
            } catch {
                copyError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let copyError { throw copyError }
    }

    static func sha256(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func sha256(of url: URL) throws -> String {
        let hasAccess = url.startAccessingSecurityScopedResource()
        defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }

        var coordinationError: NSError?
        var hashResult: String?
        var readError: Error?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { coordinatedURL in
            do {
                let handle = try FileHandle(forReadingFrom: coordinatedURL)
                defer { try? handle.close() }
                var hasher = SHA256()
                while true {
                    let chunk = try handle.read(upToCount: 1_048_576) ?? Data()
                    if chunk.isEmpty { break }
                    hasher.update(data: chunk)
                }
                hashResult = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            } catch {
                readError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let readError { throw readError }
        guard let hashResult else { throw CocoaError(.fileReadUnknown) }
        return hashResult
    }

    /// Total size of the imported audio and covers, in bytes. Reads the disk; call it off
    /// the main actor.
    func storageUsed() -> Int64 {
        guard let files = FileManager.default.enumerator(
            at: musicDirectory,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in files {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        return total
    }

    static func removeFiles(_ files: [ImportedFile], from directory: URL) {
        for file in files {
            if let artwork = file.artworkFileName {
                try? FileManager.default.removeItem(
                    at: artworkDirectory(in: directory).appending(path: artwork, directoryHint: .notDirectory)
                )
            }
            let url = directory.appending(path: file.fileName, directoryHint: .notDirectory)
            do {
                try FileManager.default.removeItem(at: url)
            } catch {
                AppLog.library.error("Could not remove partially imported file: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}

private extension String {
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
