import Foundation

/// `SongListening` backed by AudD: a short recording is sent there and deleted at once.
@MainActor
final class AudDListener: SongListening {
    /// The service compares at most the first 12 seconds; a few are usually enough.
    static let length = Duration.seconds(8)

    private let recorder: any SoundRecording
    private let catalog: AudDCatalog
    private let keys: any RecognitionKeyStoring
    private var work: Task<ListenResult, Never>?

    init(recorder: any SoundRecording, client: any HTTPClient, keys: any RecognitionKeyStoring) {
        self.recorder = recorder
        catalog = AudDCatalog(client: client)
        self.keys = keys
    }

    func listen() async -> ListenResult {
        cancel()
        guard let key = keys.key else { return .keyRejected }
        let work = Task { [recorder, catalog] () -> ListenResult in
            do {
                let recording = try await recorder.record(for: Self.length)
                return try await catalog.song(in: recording, key: key)
            } catch is CancellationError {
                return .cancelled
            } catch Microphone.Refusal.denied {
                return .microphoneDenied
            } catch Microphone.Refusal.busy {
                return .microphoneBusy
            } catch OnlineError.noConnection {
                return .noConnection
            } catch {
                return .unavailable(error.localizedDescription)
            }
        }
        self.work = work
        let result = await work.value
        return work.isCancelled ? .cancelled : result
    }

    func cancel() {
        work?.cancel()
        work = nil
    }
}
