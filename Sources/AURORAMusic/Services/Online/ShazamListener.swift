import Foundation
import ShazamKit

/// `SongListening` backed by ShazamKit. Only a fingerprint of the sound leaves the device, not
/// the recording.
///
/// Apple decides per developer account whether an app may use its catalogue. It refuses copies
/// signed with a free Apple ID (error 202), which is reported as `.unavailable`.
@MainActor
final class ShazamListener: SongListening {
    private let microphone: Microphone
    private var session: SHManagedSession?
    private var isCancelled = false
    private static let patience = Duration.seconds(20)

    init(microphone: Microphone) {
        self.microphone = microphone
    }

    func listen() async -> ListenResult {
        cancel()
        isCancelled = false
        do {
            try await microphone.open()
        } catch Microphone.Refusal.denied {
            return .microphoneDenied
        } catch {
            return error is CancellationError ? .cancelled : .microphoneBusy
        }
        defer { microphone.close() }
        guard !isCancelled else { return .cancelled }

        let session = SHManagedSession()
        self.session = session
        let limit = Task {
            try await Task.sleep(for: Self.patience)
            session.cancel()
        }
        let result = await session.result()
        limit.cancel()
        session.cancel()
        self.session = nil
        guard !isCancelled else { return .cancelled }

        switch result {
        case let .match(match):
            guard let item = match.mediaItems.first, let title = item.title else { return .nothing }
            return .found([title, item.artist ?? ""].filter { !$0.isEmpty }.joined(separator: " – "))
        case .noMatch:
            return .nothing
        case let .error(error, _):
            AppLog.online.error("Shazam: \(String(describing: error), privacy: .public)")
            return Self.result(of: error)
        @unknown default:
            return .nothing
        }
    }

    func cancel() {
        isCancelled = true
        session?.cancel()
        session = nil
    }

    /// Looks through the chain of causes for a missing connection.
    static func result(of error: any Error) -> ListenResult {
        if error is CancellationError { return .nothing }
        var next: NSError? = error as NSError
        while let current = next {
            if current.domain == NSURLErrorDomain {
                return current.code == NSURLErrorCancelled ? .nothing : .noConnection
            }
            next = current.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        let shown = error as NSError
        return .unavailable("\(shown.localizedDescription) (\(shown.domain) \(shown.code))")
    }
}
