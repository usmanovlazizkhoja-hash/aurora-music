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

    private func makeManager() -> DownloadManager {
        DownloadManager(client: client, libraryStore: LibraryStore(musicDirectory: directory), context: container.mainContext)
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
