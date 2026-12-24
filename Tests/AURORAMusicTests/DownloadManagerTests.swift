import SwiftData
import XCTest
@testable import AURORAMusic

@MainActor
final class DownloadManagerTests: XCTestCase {
    private var directory: URL!
    private var container: ModelContainer!
    private let client = FakeHTTPClient()

    override func setUp() async throws {
        directory = URL.temporaryDirectory.appending(path: "Downloads-\(UUID().uuidString)", directoryHint: .isDirectory)
        container = try ModelContainer(
            for: Track.self, Playlist.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private let suite = "downloads-\(UUID().uuidString)"

    /// Managers of one test share what they remember, as after a restart.
    private func makeManager() -> DownloadManager {
        DownloadManager(
            client: client, libraryStore: LibraryStore(musicDirectory: directory), context: container.mainContext, suite: suite
        )
    }

    private func song() throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: "tone-cbr", withExtension: "mp3")))
    }

    private func savedTracks() throws -> [Track] { try container.mainContext.fetch(FetchDescriptor<Track>()) }

    func testASavedSongPlaysOfflineAndKeepsItsSource() async throws {
        client.answer("one/download", try song())
        var track = OnlineTrack.sample("one", download: true)
        track.pageURL = URL(string: "https://example.org/page")
        track.license = "CC BY"
        let manager = makeManager()
        manager.save([track])
        XCTAssertEqual(manager.states[track.id], .waiting)
        await manager.worker?.value

        XCTAssertEqual(manager.states[track.id], .finished)
        let saved = try XCTUnwrap(savedTracks().first)
        XCTAssertEqual(saved.title, "one")
        XCTAssertEqual(saved.artist, "Artist")
        XCTAssertEqual(saved.onlineID, track.id)
        XCTAssertEqual(saved.sourcePage, "https://example.org/page")
        XCTAssertEqual(saved.license, "CC BY")
        XCTAssertGreaterThan(saved.duration, 0.5)

        // The saved file is played by the library's own engine.
        XCTAssertNoThrow(try PCMFileReader(url: directory.appending(path: saved.fileName), sampleRate: 44_100))

        // Another manager, as after a restart, knows the song is there.
        let later = makeManager()
        later.save([track])
        XCTAssertEqual(later.states[track.id], .finished)
        XCTAssertNil(later.worker)
        XCTAssertEqual(try savedTracks().count, 1)
    }

    func testDownloadedSongsBecomeAPlaylistInTheirOrderAlsoAfterARestart() async throws {
        client.answer("two/download", try song())
        let tracks = ["one", "two", "three"].map { OnlineTrack.sample($0, download: true) } + [OnlineTrack.sample("locked")]
        let first = makeManager()
        first.save(tracks, asPlaylist: "Chill")
        await first.worker?.value
        let playlists = { try self.container.mainContext.fetch(FetchDescriptor<Playlist>()) }
        XCTAssertEqual(try playlists().map(\.name), ["Chill"])
        XCTAssertEqual(try playlists().first?.orderedTracks.map(\.title), ["two"])

        // The songs that failed are asked for again after a restart.
        var other = try song()
        other.append(1)
        client.answer("one/download", other)
        other.append(2)
        client.answer("three/download", other)
        let later = makeManager()
        later.save(tracks)
        await later.worker?.value
        XCTAssertEqual(try playlists().first?.orderedTracks.map(\.title), ["one", "two", "three"])

        // The same playlist again does not become a second one.
        later.save(tracks, asPlaylist: "Chill")
        XCTAssertEqual(try playlists().count, 1)
        XCTAssertEqual(try playlists().first?.tracks.count, 3)
    }

    func testSavedSongsAreKnownAfterARestartUntilTheyAreDeleted() async throws {
        client.answer("one/download", try song())
        let track = OnlineTrack.sample("one", download: true)
        let manager = makeManager()
        manager.save([track])
        await manager.worker?.value

        let later = makeManager()
        XCTAssertEqual(later.states[track.id], .finished)
        try LibraryStore(musicDirectory: directory).deleteTrack(XCTUnwrap(savedTracks().first), from: container.mainContext)
        later.refresh()
        XCTAssertNil(later.states[track.id])
    }

    func testTheClientReportsProgress() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SlowServer.self]
        let shares = Shares()
        let file = try await BackgroundDownloads(configuration: configuration)
            .download(from: XCTUnwrap(URL(string: "https://slow.example/song.mp3"))) { shares.add($0) }
        defer { try? FileManager.default.removeItem(at: file.url) }
        XCTAssertEqual(try Data(contentsOf: file.url).count, SlowServer.size)
        XCTAssertEqual(file.mimeType, "audio/mpeg")
        let seen = shares.all
        XCTAssertTrue(seen.contains { $0 > 0.05 && $0 < 0.95 }, "\(seen)")
    }

    func testAnAbsentFileIsAnError() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SlowServer.self]
        let downloads = BackgroundDownloads(configuration: configuration)
        do {
            _ = try await downloads.download(from: XCTUnwrap(URL(string: "https://slow.example/absent"))) { _ in }
            XCTFail("An error was expected")
        } catch {
            XCTAssertEqual(error as? OnlineError, .unavailable(service: "slow.example"))
        }
    }

    func testSongsOnTheirWayAreRememberedAfterARestart() async throws {
        client.answer("/download", try song())
        let first = makeManager()
        first.save([.sample("one", download: true), .sample("two", download: true)])
        first.cancelWaiting([.sample("two", download: true)])
        // The app ends before anything has arrived.
        let later = makeManager()
        XCTAssertEqual(later.states["audius:one"], .waiting)
        XCTAssertNil(later.states["audius:two"])
        await later.worker?.value
        XCTAssertEqual(later.states["audius:one"], .finished)
        XCTAssertNil(makeManager().worker)
        await first.worker?.value
    }

    func testASongTheUserAlreadyHasIsMarkedAsSaved() async throws {
        client.answer("one/download", try song())
        let own = directory.deletingLastPathComponent().appending(path: "\(UUID().uuidString).mp3")
        try song().write(to: own)
        defer { try? FileManager.default.removeItem(at: own) }
        _ = try await LibraryStore(musicDirectory: directory).importFiles(from: [own], into: container.mainContext)

        let manager = makeManager()
        manager.save([.sample("one", download: true)])
        await manager.worker?.value
        XCTAssertEqual(try savedTracks().map(\.onlineID), ["audius:one"])
        manager.refresh()
        XCTAssertEqual(manager.states["audius:one"], .finished)
    }

    func testAPageInsteadOfMusicIsNotSaved() async throws {
        client.answer("one/download", "<html>Sorry</html>")
        let manager = makeManager()
        manager.save([.sample("one", download: true)])
        await manager.worker?.value
        XCTAssertEqual(manager.states["audius:one"], .failed(OnlineError.notAudio.localizedDescription))
        XCTAssertTrue(try savedTracks().isEmpty)
    }

    func testAFailureDoesNotStopTheOthersAndCanBeRepeated() async throws {
        client.fail("one/download", .noConnection)
        client.answer("two/download", try song())
        let manager = makeManager()
        manager.save([.sample("one", download: true), .sample("two", download: true)])
        await manager.worker?.value
        guard case .failed = manager.states["audius:one"] else { return XCTFail("The error must be shown") }
        XCTAssertEqual(manager.states["audius:two"], .finished)
        manager.save([.sample("one", download: true)])
        XCTAssertEqual(manager.states["audius:one"], .waiting)
        await manager.worker?.value
    }

    func testWaitingSongsCanBeTakenBack() async throws {
        client.answer("/download", try song())
        let songs = ["one", "two", "three"].map { OnlineTrack.sample($0, download: true) }
        let manager = makeManager()
        manager.save(songs)
        manager.cancelWaiting(Array(songs.dropFirst()))
        await manager.worker?.value
        XCTAssertEqual(try savedTracks().map(\.title), ["one"])
        XCTAssertNil(manager.states[songs[1].id])
    }

    func testSongsWithoutPermissionAreNeverDownloaded() {
        let manager = makeManager()
        manager.save([.sample("one")])
        XCTAssertTrue(manager.states.isEmpty)
        XCTAssertNil(manager.worker)
    }

    func testFileExtensions() {
        XCTAssertEqual(DownloadManager.fileExtension(mimeType: "audio/x-wav", name: nil), "wav")
        XCTAssertEqual(DownloadManager.fileExtension(mimeType: "application/octet-stream", name: "a.FLAC"), "flac")
        XCTAssertEqual(DownloadManager.fileExtension(mimeType: nil, name: nil), "mp3")
    }
}

private final class Shares: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Double] = []
    var all: [Double] { lock.withLock { values } }
    func add(_ value: Double) { lock.withLock { values.append(value) } }
}

/// Sends a file in four parts with a pause between them.
private final class SlowServer: URLProtocol {
    static let size = 400_000

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let response = HTTPURLResponse(
            url: url, statusCode: url.lastPathComponent == "absent" ? 404 : 200, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "audio/mpeg", "Content-Length": "\(Self.size)"]
        ) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for _ in 0..<4 {
            client?.urlProtocol(self, didLoad: Data(count: Self.size / 4))
            Thread.sleep(forTimeInterval: 0.1)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
