import XCTest
@testable import AURORAMusic

@MainActor
final class YouTubeTests: XCTestCase {
    private let http = FakeHTTPClient()
    private let web = FakeWebSignIn()
    private let keys = FakeKeyStore()
    private let scope = GoogleAuthorization.scope

    private func query(_ url: URL) -> [String: String] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }) { $1 }
    }

    private func acceptSignIn() {
        web.answer = { page, scheme in
            let state = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value
            return try XCTUnwrap(URL(string: "\(scheme):/oauth2redirect?state=\(state ?? "")&code=4/abc"))
        }
    }

    private func video(_ id: String, category: String = "10", embeddable: Bool = true) -> String {
        #"{"id":"\#(id)","snippet":{"title":"Title \#(id)","channelTitle":"Channel","categoryId":"\#(category)","thumbnails":{"medium":{"url":"https://i.ytimg.com/\#(id).jpg"}}},"contentDetails":{"duration":"PT3M5S"},"status":{"embeddable":\#(embeddable)}}"#
    }

    private func sample(_ id: String, embeddable: Bool = true) -> YouTubeVideo {
        YouTubeVideo(id: id, title: id, channel: "", artworkURL: nil, duration: 1, isEmbeddable: embeddable, isMusic: true)
    }

    func testTheIdentifierGivesTheAddressToReturnTo() throws {
        let client = try XCTUnwrap(GoogleClient(id: "123-abc.apps.googleusercontent.com"))
        XCTAssertEqual(client.redirect, "com.googleusercontent.apps.123-abc:/oauth2redirect")
        XCTAssertNil(GoogleClient(id: ""))
        XCTAssertNil(GoogleClient(id: nil))
        XCTAssertNil(GoogleClient(id: ".apps.googleusercontent.com"))
        XCTAssertFalse(YouTubeAccount(client: nil, http: http, web: web, keys: keys).isAvailable)
    }

    /// Without the identifier the feature would silently be missing.
    func testThisCopyKnowsItsIdentifier() throws {
        XCTAssertTrue(try XCTUnwrap(GoogleClient.bundled).scheme.hasPrefix("com.googleusercontent.apps."))
    }

    func testTheSignInPageAsksOnlyToReadAndProvesWhoAsks() throws {
        // The example of RFC 7636.
        XCTAssertEqual(
            GoogleAuthorization.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
            "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        )
        let client = try XCTUnwrap(GoogleClient(id: "123-abc.apps.googleusercontent.com"))
        let attempt = GoogleAuthorization(client: client)
        XCTAssertGreaterThanOrEqual(attempt.verifier.count, 43)
        XCTAssertNotEqual(attempt.verifier, GoogleAuthorization(client: client).verifier)
        let page = query(try XCTUnwrap(attempt.page))
        XCTAssertEqual(page["scope"], "https://www.googleapis.com/auth/youtube.readonly")
        XCTAssertEqual(page["code_challenge"], GoogleAuthorization.challenge(for: attempt.verifier))
        XCTAssertEqual(page["code_challenge_method"], "S256")

        let start = "\(client.redirect)?state="
        XCTAssertEqual(try attempt.code(from: XCTUnwrap(URL(string: "\(start)\(attempt.state)&code=4/x"))), "4/x")
        XCTAssertThrowsError(try attempt.code(from: XCTUnwrap(URL(string: "\(start)other&code=4/x"))))
        XCTAssertThrowsError(try attempt.code(from: XCTUnwrap(URL(string: "\(start)\(attempt.state)&error=access_denied")))) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    func testConnectingKeepsTheTokenAndDisconnectingReturnsIt() async throws {
        acceptSignIn()
        http.answer("oauth2.googleapis.com/token", #"{"access_token":"access","expires_in":3599,"refresh_token":"1//re+new","scope":"\#(scope)"}"#)
        http.answer("oauth2.googleapis.com/revoke", "{}")
        http.answer("/playlists", #"{"items":[{"id":"PL1","snippet":{"title":"Road"},"contentDetails":{"itemCount":7}}]}"#)
        let account = YouTubeAccount(http: http, web: web, keys: keys)
        XCTAssertFalse(account.isConnected)
        await account.connect()
        XCTAssertNil(account.problem)
        XCTAssertTrue(account.isConnected)
        XCTAssertEqual(keys.key, "1//re+new")
        let sent = String(decoding: try XCTUnwrap(http.posted.first), as: UTF8.self)
        XCTAssertTrue(sent.contains("code=4%2Fabc&code_verifier="), sent)
        XCTAssertTrue(sent.contains("grant_type=authorization_code"), sent)

        await account.loadPlaylists()
        XCTAssertEqual(account.playlists.items, [YouTubePlaylist(id: "PL1", title: "Road", count: 7, artworkURL: nil)])
        XCTAssertEqual(http.tokens, ["access"])
        // The account is still there after a restart.
        XCTAssertTrue(YouTubeAccount(http: http, web: web, keys: keys).isConnected)

        await account.disconnect()
        XCTAssertFalse(account.isConnected)
        XCTAssertNil(keys.key)
        XCTAssertEqual(account.playlists, .loading)
        XCTAssertEqual(http.posted.last.map { String(decoding: $0, as: UTF8.self) }, "token=1%2F%2Fre%2Bnew")
        XCTAssertNil(account.problem)
    }

    func testClosingThePageOrRefusingThePlaylistsDoesNotConnect() async throws {
        let account = YouTubeAccount(http: http, web: web, keys: keys)
        await account.connect()
        XCTAssertFalse(account.isConnected)
        XCTAssertNil(account.problem)

        acceptSignIn()
        http.answer("oauth2.googleapis.com/token", #"{"access_token":"a","refresh_token":"r","scope":"openid"}"#)
        await account.connect()
        XCTAssertFalse(account.isConnected)
        XCTAssertNil(keys.key)
        XCTAssertEqual(account.problem, YouTubeError.accessNotGranted.localizedDescription)
    }

    func testAnEndedPermissionDisconnectsButNoInternetDoesNot() async throws {
        try keys.save("old")
        let offline = FakeHTTPClient()
        offline.fail("oauth2.googleapis.com", .noConnection)
        let waiting = YouTubeAccount(http: offline, web: web, keys: keys)
        await waiting.loadPlaylists()
        XCTAssertTrue(waiting.isConnected)
        XCTAssertEqual(waiting.playlists, .failed(OnlineError.noConnection.localizedDescription))

        http.answer("oauth2.googleapis.com/token", #"{"error":"invalid_grant"}"#)
        let account = YouTubeAccount(http: http, web: web, keys: keys)
        await account.loadPlaylists()
        XCTAssertFalse(account.isConnected)
        XCTAssertNil(keys.key)
        XCTAssertEqual(account.playlists, .failed(YouTubeError.signInNeeded.localizedDescription))
    }

    func testLikedVideosAreReadInTheirOrderAndOnlyMusicIsShown() async throws {
        http.answer("pageToken=next", #"{"items":[{"contentDetails":{"videoId":"c"}},{"contentDetails":{"videoId":"gone"}}]}"#)
        http.answer("playlistItems", #"{"nextPageToken":"next","items":[{"contentDetails":{"videoId":"a"}},{"contentDetails":{"videoId":"b"}},{"odd":1}]}"#)
        http.answer("/videos", #"{"items":[\#(video("c")),\#(video("b", category: "22")),\#(video("a", embeddable: false))]}"#)
        let catalog = YouTubeCatalog(http: http)
        let liked = try await catalog.videos(in: .liked, token: "t")
        XCTAssertEqual(liked.map(\.id), ["a", "c"])
        XCTAssertEqual(liked.map(\.isEmbeddable), [false, true])
        XCTAssertEqual(liked.first?.duration, 185)
        XCTAssertEqual(http.requests.last.map(query)?["id"], "a,b,c,gone")
        let own = try await catalog.videos(in: YouTubePlaylist(id: "PL", title: "", count: nil, artworkURL: nil), token: "t")
        XCTAssertEqual(own.map(\.id), ["a", "b", "c"])
    }

    func testASongIsFoundWithOneSearch() async throws {
        http.answer("/search", #"{"items":[{"id":{"videoId":"b"}},{"id":{"channelId":"x"}},{"id":{"videoId":"a"}}]}"#)
        http.answer("/videos", #"{"items":[\#(video("a")),\#(video("b"))]}"#)
        let found = try await YouTubeCatalog(http: http).videos(for: "Sia Cheap Thrills", token: "t")
        XCTAssertEqual(found.map(\.id), ["b", "a"])
        XCTAssertEqual(http.requests.count, 2)
    }

    func testRefusalsOfYouTubeAreExplained() async throws {
        func error(for answer: String) async -> YouTubeError? {
            let http = FakeHTTPClient()
            http.answer("youtube", answer)
            do { _ = try await YouTubeCatalog(http: http).playlists(token: "t"); return nil } catch { return error as? YouTubeError }
        }
        let limit = await error(for: #"{"error":{"code":403,"message":"m","errors":[{"reason":"quotaExceeded"}]}}"#)
        XCTAssertEqual(limit, .limitReached)
        let ended = await error(for: #"{"error":{"code":401,"message":"m"}}"#)
        XCTAssertEqual(ended, .signInNeeded)
        let other = await error(for: #"{"error":{"code":403,"message":"Not enabled","errors":[{"reason":"accessNotConfigured"}]}}"#)
        XCTAssertEqual(other, .refused("Not enabled"))
        let none = await error(for: #"{"error":{"code":404,"message":"m","errors":[{"reason":"channelNotFound"}]}}"#)
        XCTAssertNil(none)
        XCTAssertEqual(YouTubeCatalog.seconds("PT1H2M3S"), 3723)
        XCTAssertEqual(YouTubeCatalog.seconds("P0D"), 0)
    }

    func testTheNextVideoFollowsAndForbiddenOnesAreSkipped() {
        let videos = [sample("a"), sample("b", embeddable: false), sample("c")]
        let queue = YouTubeQueue(videos: videos)
        XCTAssertFalse(queue.canGoBack)
        queue.handle(.ready)
        queue.handle(.state(1))
        XCTAssertEqual(queue.current?.id, "a")
        queue.handle(.state(0))
        XCTAssertEqual(queue.current?.id, "c")
        XCTAssertFalse(queue.canGoForward)
        queue.handle(.state(0))
        XCTAssertEqual(queue.current?.id, "c")
        queue.handle(.error(150))
        // YouTube's own explanation stays visible.
        XCTAssertTrue(queue.hasFailed)
        XCTAssertFalse(queue.isRefused)
        queue.previous()
        XCTAssertFalse(queue.hasFailed)
        XCTAssertEqual(queue.current?.id, "a")
        XCTAssertFalse(queue.isRefused)
        XCTAssertTrue(YouTubeQueue(videos: videos, startingAt: videos[1]).isRefused)
    }

    func testThePageOfThePlayerNamesTheAppAndTakesNoForeignText() {
        let page = YouTubePlayerView.page(videoID: "dQw4w9WgXcQ", origin: "https://app.example")
        XCTAssertTrue(page.contains("videoId: 'dQw4w9WgXcQ'"))
        XCTAssertTrue(page.contains("origin: 'https://app.example'"))
        XCTAssertEqual(YouTubePlayerView.page(videoID: "x'); alert('", origin: ""), "")
        XCTAssertFalse(YouTubeVideo.isValid(id: ""))
    }
}
