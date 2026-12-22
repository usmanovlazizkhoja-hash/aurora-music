import Foundation

enum ListenResult: Equatable, Sendable {
    /// Title and artist.
    case found(String)
    case nothing
    case microphoneDenied
    case microphoneBusy
    case noConnection
    /// Apple does not serve this copy of the app; the text says why.
    case unavailable(String)
    case cancelled
}

/// Listens through the microphone and names the song. Tests use a fake.
@MainActor
protocol SongListening: AnyObject {
    func listen() async -> ListenResult
    func cancel()
}
