import Foundation

enum ListenResult: Equatable, Sendable {
    /// Title and artist, and the page that leads to the song in other services if there is one.
    case found(String, link: URL? = nil)
    case nothing
    case microphoneDenied
    case microphoneBusy
    case noConnection
    /// The service does not know the user's key.
    case keyRejected
    /// The searches the user's plan includes are used up.
    case limitReached
    /// The service refuses to answer; the text says why.
    case unavailable(String)
    case cancelled
}

/// Listens through the microphone and names the song. Tests use a fake.
@MainActor
protocol SongListening: AnyObject {
    func listen() async -> ListenResult
    func cancel()
}

/// Keeps the user's key of the recognition service. It is the user's own: AURORA contains none.
@MainActor
protocol RecognitionKeyStoring: AnyObject {
    var key: String? { get }
    /// `nil` removes the key.
    func save(_ key: String?) throws
}
