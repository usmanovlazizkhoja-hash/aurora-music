import Foundation

/// Keeps covers of online songs in the system's cache folder, which iOS empties when needed.
struct CoverFiles: Sendable {
    let client: any HTTPClient
    var directory = URL.cachesDirectory.appending(path: "OnlineCovers", directoryHint: .isDirectory)

    /// `nil` when the cover cannot be loaded: a missing cover is not worth an error.
    func file(for address: URL) async -> URL? {
        let name = LibraryStore.sha256(of: Data(address.absoluteString.utf8))
        let file = directory.appending(path: name, directoryHint: .notDirectory)
        if FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) { return file }
        guard let data = try? await client.data(from: address), !data.isEmpty else { return nil }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            return file
        } catch {
            AppLog.online.error("Could not keep a cover: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
