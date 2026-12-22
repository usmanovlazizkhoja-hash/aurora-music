import AVFAudio
import ShazamKit

/// `SongListening` backed by ShazamKit. Only a fingerprint of the sound leaves the device, not
/// the recording.
///
/// Apple decides per developer account whether an app may use its catalogue. With a free Apple
/// ID that is not certain, so a refusal is reported as `.unavailable` and the interface offers
/// the Shortcuts app instead.
@MainActor
final class ShazamListener: SongListening {
    private let audioSession: any AudioSessionControlling
    private var session: SHManagedSession?
    private var isCancelled = false
    private static let patience = Duration.seconds(20)

    init(audioSession: any AudioSessionControlling) {
        self.audioSession = audioSession
    }

    func listen() async -> ListenResult {
        cancel()
        isCancelled = false
        guard await AVAudioApplication.requestRecordPermission() else { return .microphoneDenied }
        guard !isCancelled else { return .cancelled }

        let system = AVAudioSession.sharedInstance()
        do {
            try system.setCategory(.record)
            try system.setActive(true)
        } catch {
            AppLog.audioSession.error("The microphone could not be used: \(error.localizedDescription, privacy: .public)")
            audioSession.invalidateConfiguration()
            return .microphoneBusy
        }
        defer {
            // Playback sets its own category again before the next song.
            audioSession.invalidateConfiguration()
            audioSession.deactivate()
        }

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
