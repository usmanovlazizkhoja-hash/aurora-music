import SwiftData
import Foundation
@testable import AURORAMusic

/// Answers requests with prepared data. An address without an answer fails.
final class FakeHTTPClient: HTTPClient, FileDownloading, @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [(part: String, result: Result<Data, OnlineError>)] = []
    private var recorded: [URL] = []
    var mimeType: String? = "audio/mpeg"

    var requests: [URL] { lock.withLock { recorded } }

    /// The first answer whose `part` occurs in the address is used.
    func answer(_ part: String, _ text: String) { answer(part, Data(text.utf8)) }
    func answer(_ part: String, _ data: Data) { lock.withLock { answers.append((part, .success(data))) } }
    func fail(_ part: String, _ error: OnlineError) { lock.withLock { answers.append((part, .failure(error))) } }

    func data(from url: URL) async throws -> Data {
        try lock.withLock {
            recorded.append(url)
            guard let match = answers.first(where: { url.absoluteString.contains($0.part) }) else {
                throw OnlineError.unavailable(service: url.host() ?? "")
            }
            return try match.result.get()
        }
    }

    /// The bodies of posted requests.
    private(set) var posted: [Data] = []

    func post(_ body: Data, contentType: String, to url: URL) async throws -> Data {
        lock.withLock { posted.append(body) }
        return try await data(from: url)
    }

    /// Methods and bodies of prepared requests. The status is 200 unless the answer names an error.
    private(set) var sent: [(method: String, body: Data?)] = []

    func answer(to request: URLRequest) async throws -> (Data, Int) {
        lock.withLock { sent.append((request.httpMethod ?? "", request.httpBody)) }
        guard let url = request.url else { throw OnlineError.nothingPlayable }
        let data = try await data(from: url)
        let error = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? [String: Any]
        return (data, error?["code"] as? Int ?? 200)
    }

    func removeAnswers(_ part: String) { lock.withLock { answers.removeAll { $0.part == part } } }

    func download(from url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> DownloadedFile {
        progress(0.5)
        let data = try await data(from: url)
        let file = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).tmp")
        try data.write(to: file)
        return DownloadedFile(url: file, mimeType: mimeType, suggestedName: nil)
    }
}

@MainActor
final class FakeStreamEngine: StreamEngine {
    var onEvent: (@MainActor (StreamEvent) -> Void)?
    var currentTime: TimeInterval = 0
    var duration: TimeInterval = 0
    var audioSettings = AudioSettings()
    private(set) var loaded: [URL] = []
    private(set) var isPlaying = false
    private(set) var seeks: [TimeInterval] = []

    func load(_ url: URL) { loaded.append(url); isPlaying = false }
    func play() { isPlaying = true }
    func pause() { isPlaying = false }
    func seek(to time: TimeInterval) { seeks.append(time) }
    func stop() { isPlaying = false }
}

@MainActor
final class FakeSongListener: SongListening {
    var result = ListenResult.nothing
    private(set) var listens = 0
    func listen() async -> ListenResult { listens += 1; return result }
    func cancel() {}
}

extension DownloadManager {
    /// Remembers nothing for other tests.
    convenience init(
        client: FakeHTTPClient,
        libraryStore: LibraryStore,
        context: ModelContext,
        suite: String = "downloads-\(UUID().uuidString)"
    ) {
        self.init(
            downloader: client, client: client, libraryStore: libraryStore, context: context,
            defaults: UserDefaults(suiteName: suite) ?? .standard
        )
    }
}

@MainActor
final class FakeKeyStore: RecognitionKeyStoring {
    private(set) var key: String?
    init(key: String? = nil) { self.key = key }
    func save(_ key: String?) throws { self.key = key }
}

@MainActor
final class FakeRecorder: SoundRecording {
    var result: Result<Data, any Error> = .success(Data("sound".utf8))
    private(set) var lengths: [Duration] = []
    func record(for duration: Duration) async throws -> Data {
        lengths.append(duration)
        return try result.get()
    }
}

@MainActor
final class FakeWebSignIn: WebSignIn {
    /// Makes the address the page ends with from the address of the page.
    var answer: (URL, String) throws -> URL = { _, _ in throw CancellationError() }

    func open(_ page: URL, returningTo scheme: String) async throws -> URL { try answer(page, scheme) }
}

extension SongRecognition {
    /// Shazam only, without a key.
    convenience init(listener: any SongListening, defaults: UserDefaults) {
        self.init(shazam: listener, audD: FakeSongListener(), keys: FakeKeyStore(), defaults: defaults)
    }
}

extension OnlineTrack {
    static func sample(_ name: String, source: OnlineSource = .audius, download: Bool = false) -> OnlineTrack {
        OnlineTrack(
            id: "\(source.rawValue):\(name)",
            source: source,
            title: name,
            artist: "Artist",
            duration: source == .radio ? 0 : 100,
            streamURL: URL(string: "https://example.org/\(name)/stream")!,
            downloadURL: download ? URL(string: "https://example.org/\(name)/download") : nil
        )
    }
}
