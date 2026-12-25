import SwiftData
import SwiftUI
import XCTest
@testable import AURORAMusic

/// Shows the real screen in a window: a recognised song must start a search both when the
/// screen is open and when it appears afterwards.
@MainActor
final class OnlineViewTests: XCTestCase {
    private let client = FakeHTTPClient()
    private var window: UIWindow!
    private var recognition: SongRecognition!
    private var browser: OnlineBrowser!

    override func setUp() async throws {
        let popular = #"{"data":[{"id":"2","title":"Popular","user":{"name":"U"},"is_downloadable":true}]}"#
        client.answer("sort_method=popular", popular)
        client.answer("audius.co/v1/tracks/trending", popular)
        client.answer("audius.co/v1/tracks/search", #"{"data":[{"id":"1","title":"Found","user":{"name":"U"},"is_downloadable":true}]}"#)
        client.answer("archive.org", #"{"response":{"docs":[]}}"#)
        client.answer("itunes.apple.com", #"{"results":[]}"#)
        recognition = SongRecognition(listener: FakeSongListener(), defaults: try XCTUnwrap(UserDefaults(suiteName: "view-\(UUID().uuidString)")))
        browser = OnlineBrowser(client: client)
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
    }

    private func showScreen() throws {
        let container = try ModelContainer(
            for: Track.self, Playlist.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let focus = PlaybackFocus(
            session: FakeAudioSession(), nowPlaying: FakeNowPlaying(), remoteCommands: FakeRemoteCommands()
        )
        let view = OnlineView(requestedSearch: .constant(nil))
            .environment(browser)
            .environment(recognition)
            .environment(PlayerHarness().controller)
            .environment(OnlinePlayer(
                engine: FakeStreamEngine(), focus: focus, sessionEvents: FakeAudioSessionEvents(), loadArtwork: { _ in nil }
            ))
            .environment(FavoriteStations(defaults: try XCTUnwrap(UserDefaults(suiteName: "v-\(UUID().uuidString)"))))
            .environment(ProAccess(defaults: try XCTUnwrap(UserDefaults(suiteName: "p-\(UUID().uuidString)"))))
            .environment(DownloadManager(
                client: client, libraryStore: LibraryStore(musicDirectory: .temporaryDirectory), context: container.mainContext
            ))
            .modelContainer(container)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
    }

    private func assertSearchIsShown() async throws {
        let isShown = await waitUntil(timeout: .seconds(10)) { browser.songs.items.first?.title == "Found" }
        XCTAssertTrue(isShown, "Requests: \(client.requests)")
        // Nothing may replace the results with suggestions afterwards.
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(browser.songs.items.first?.title, "Found", "Requests: \(client.requests)")
        XCTAssertNil(recognition.outcome)
    }

    func testARecognizedSongIsSearchedWhileTheScreenIsOpen() async throws {
        try showScreen()
        let isReady = await waitUntil(timeout: .seconds(10)) { browser.songs.items.first?.title == "Popular" }
        XCTAssertTrue(isReady)
        recognition.accept("Song")
        try await assertSearchIsShown()
    }

    func testARecognizedSongIsSearchedWhenTheScreenAppearsLater() async throws {
        recognition.accept("Song")
        try showScreen()
        try await assertSearchIsShown()
    }
}
