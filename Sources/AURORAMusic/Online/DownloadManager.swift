import Foundation
import Observation
import SwiftData

/// Saves online songs into the library, one after another.
@MainActor
@Observable
final class DownloadManager {
    enum State: Equatable, Sendable {
        case waiting, downloading, finished
        case failed(String)
    }

    /// Songs saved, being saved or refused since the app started, by `OnlineTrack.id`.
    private(set) var states: [String: State] = [:]
    /// Called after a song was added to the library.
    @ObservationIgnored var onSaved: (@MainActor () -> Void)?

    @ObservationIgnored private var waiting: [OnlineTrack] = []
    /// The task working through the queue. Exposed for tests.
    @ObservationIgnored private(set) var worker: Task<Void, Never>?
    @ObservationIgnored private let client: any HTTPClient
    @ObservationIgnored private let libraryStore: LibraryStore
    @ObservationIgnored private let context: ModelContext

    init(client: any HTTPClient, libraryStore: LibraryStore, context: ModelContext) {
        self.client = client
        self.libraryStore = libraryStore
        self.context = context
    }

    /// Ignores songs that may not be kept, are already saved or are on their way.
    func save(_ tracks: [OnlineTrack]) {
        for track in tracks where track.downloadURL != nil {
            switch states[track.id] {
            case .waiting, .downloading: continue
            // A finished song may have been deleted from the library since.
            case .finished, .failed, nil: break
            }
            guard !isInLibrary(track) else { states[track.id] = .finished; continue }
            states[track.id] = .waiting
            waiting.append(track)
        }
        guard worker == nil, !waiting.isEmpty else { return }
        worker = Task { await work() }
    }

    private func isInLibrary(_ track: OnlineTrack) -> Bool {
        let id: String? = track.id
        let count = try? context.fetchCount(FetchDescriptor<Track>(predicate: #Predicate { $0.onlineID == id }))
        return (count ?? 0) > 0
    }

    private func work() async {
        while !waiting.isEmpty {
            let track = waiting.removeFirst()
            states[track.id] = .downloading
            do {
                try await download(track)
                states[track.id] = .finished
                onSaved?()
            } catch {
                AppLog.online.error("A song was not saved: \(error.localizedDescription, privacy: .public)")
                states[track.id] = .failed(error.localizedDescription)
            }
        }
        worker = nil
    }

    private func download(_ track: OnlineTrack) async throws {
        guard let address = track.downloadURL else { return }
        let download = try await client.download(from: address)
        defer { try? FileManager.default.removeItem(at: download.url) }
        let named = try Self.addExtension(to: download)
        defer { try? FileManager.default.removeItem(at: named) }
        var artwork: Data?
        if let cover = track.artworkURL { artwork = try? await client.data(from: cover) }

        let details = LibraryStore.OnlineDetails(
            onlineID: track.id,
            title: track.title,
            artist: track.artist,
            album: track.album,
            trackNumber: track.trackNumber,
            sourcePage: track.pageURL?.absoluteString,
            license: track.license,
            artwork: artwork
        )
        _ = try await libraryStore.importDownload(named, details: details, into: context)
    }

    /// iOS recognises audio by the file extension, which a downloaded file does not have.
    private static func addExtension(to download: DownloadedFile) throws -> URL {
        let name = "\(UUID().uuidString).\(fileExtension(mimeType: download.mimeType, name: download.suggestedName))"
        let target = URL.temporaryDirectory.appending(path: name, directoryHint: .notDirectory)
        try FileManager.default.moveItem(at: download.url, to: target)
        return target
    }

    static func fileExtension(mimeType: String?, name: String?) -> String {
        switch mimeType?.lowercased() {
        case "audio/mpeg", "audio/mp3": return "mp3"
        case "audio/mp4", "audio/x-m4a", "audio/aac", "audio/m4a": return "m4a"
        case "audio/wav", "audio/x-wav", "audio/vnd.wave", "audio/wave": return "wav"
        case "audio/flac", "audio/x-flac": return "flac"
        case "audio/aiff", "audio/x-aiff": return "aiff"
        default:
            let suffix = (name.map { $0 as NSString }?.pathExtension ?? "").lowercased()
            return ["mp3", "m4a", "wav", "flac", "aiff", "aif"].contains(suffix) ? suffix : "mp3"
        }
    }
}
