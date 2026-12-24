import SwiftData
import XCTest
@testable import AURORAMusic

@MainActor
final class LibrarySyncTests: XCTestCase {
    private let http = FakeHTTPClient()
    private var directory: URL!
    private let place = "firestore.googleapis.com/v1/projects/p1/databases/(default)/documents/users/u1"

    override func setUp() async throws {
        directory = URL.temporaryDirectory.appending(path: "Sync-\(UUID().uuidString)", directoryHint: .isDirectory)
        http.answer("securetoken", #"{"user_id":"u1","id_token":"id","refresh_token":"r","expires_in":"3600"}"#)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: directory) }

    /// An iPhone with a library of its own.
    @MainActor
    private struct Phone {
        let container: ModelContainer
        let account: AuroraAccount
        let downloads: DownloadManager
        let stations: FavoriteStations
        let sync: LibrarySync

        init(http: FakeHTTPClient, directory: URL) throws {
            container = try ModelContainer(
                for: Track.self, Playlist.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
            )
            let suite = "sync-\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            account = AuroraAccount(
                service: FirebaseAuth(key: "K", http: http), google: nil, http: http, web: FakeWebSignIn(),
                keys: FakeKeyStore(key: "r"), defaults: defaults
            )
            downloads = DownloadManager(
                client: http, libraryStore: LibraryStore(musicDirectory: directory), context: container.mainContext,
                suite: suite
            )
            stations = FavoriteStations(defaults: defaults)
            sync = LibrarySync(
                account: account, backups: FirestoreBackups(project: "p1", http: http), http: http, downloads: downloads,
                stations: stations, context: container.mainContext, defaults: defaults
            )
        }

        func tracks() throws -> [Track] { try container.mainContext.fetch(FetchDescriptor<Track>()) }
        func playlists() throws -> [Playlist] { try container.mainContext.fetch(FetchDescriptor<Playlist>()) }
    }

    private func makePhone(_ name: String) throws -> Phone { try Phone(http: http, directory: directory.appending(path: name)) }

    private func document(_ backup: LibraryBackup) throws -> Data {
        let text = String(decoding: try JSONEncoder().encode(backup), as: UTF8.self)
        return try JSONSerialization.data(withJSONObject: [
            "fields": ["library": ["stringValue": text]], "updateTime": "2026-12-24T10:00:00.123456Z",
        ])
    }

    private func song(_ id: String, favorite: Bool = false) -> LibraryBackup.Song {
        LibraryBackup.Song(id: id, title: id, artist: "A", album: "B", duration: 100, isFavorite: favorite)
    }

    func testAnEmptyAccountReceivesTheLibrary() async throws {
        http.answer(place, #"{"error":{"code":404,"message":"none","status":"NOT_FOUND"}}"#)
        let phone = try makePhone("a")
        let context = phone.container.mainContext
        let online = Track(title: "Online", artist: "A", fileName: "1.mp3")
        online.onlineID = "audius:x"
        online.isFavorite = true
        let own = Track(title: "Own", fileName: "2.mp3")
        context.insert(online)
        context.insert(own)
        let list = Playlist(name: "Road")
        context.insert(list)
        list.add(own)
        list.add(online)
        context.insert(Playlist(name: "Empty"))
        let backup = try phone.sync.current()
        XCTAssertEqual(backup.songs.map(\.id), ["audius:x"])
        XCTAssertEqual(backup.songs.first?.isFavorite, true)
        XCTAssertEqual(backup.playlists, [LibraryBackup.List(name: "Road", songs: ["audius:x"])])

        // The write is refused by the same prepared answer; the account must not count as filled.
        await phone.sync.refresh()
        XCTAssertFalse(phone.sync.isLinked)
        XCTAssertNotNil(phone.sync.problem)
        XCTAssertEqual(http.sent.map(\.method), ["GET", "PATCH"])
        let sent = String(decoding: try XCTUnwrap(http.sent.last?.body), as: UTF8.self)
        XCTAssertTrue(sent.contains("audius:x"))
        XCTAssertFalse(sent.contains("Own"))
    }

    func testANewPhoneChoosesFirstAndThenGetsSongsFavoritesAndPlaylists() async throws {
        let mp3 = try Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: "tone-cbr", withExtension: "mp3")))
        let backup = LibraryBackup(
            songs: [song("audius:x", favorite: true), song("archive:al/dir/1.mp3"), song("audius:gone")],
            playlists: [.init(name: "Road", songs: ["archive:al/dir/1.mp3", "audius:gone", "audius:x"])],
            stations: [.sample("fm", source: .radio)]
        )
        http.answer(place, try document(backup))
        http.answer("audius.co/v1/tracks/x/stream", mp3)
        http.answer("archive.org/download/al/dir/1.mp3", mp3 + Data([1]))
        http.answer("audius.co/v1/tracks?id=x&id=gone", #"{"data":[{"id":"x","title":"X","user":{"name":"A"},"is_downloadable":true}]}"#)
        let phone = try makePhone("b")
        await phone.sync.refresh()
        XCTAssertEqual(phone.sync.stored, backup)
        XCTAssertNotNil(phone.sync.savedAt)
        XCTAssertFalse(phone.sync.isLinked)
        await phone.sync.saveIfLinked()
        XCTAssertFalse(http.sent.contains { $0.method == "PATCH" }, "Nothing is overwritten before the user has chosen")

        await phone.sync.restore()
        await phone.downloads.worker?.value
        XCTAssertNil(phone.sync.problem)
        XCTAssertEqual(Set(try phone.tracks().compactMap(\.onlineID)), ["audius:x", "archive:al/dir/1.mp3"])
        XCTAssertEqual(try phone.tracks().filter(\.isFavorite).map(\.onlineID), ["audius:x"])
        XCTAssertEqual(try phone.playlists().map(\.name), ["Road"])
        XCTAssertEqual(try phone.playlists().first?.orderedTracks.map(\.onlineID), ["archive:al/dir/1.mp3", "audius:x"])
        XCTAssertEqual(phone.stations.stations.map(\.title), ["fm"])

        // The song that could not be loaded is not lost from the account.
        await phone.sync.save()
        XCTAssertEqual(phone.sync.awaited, ["audius:gone"])
        XCTAssertEqual(Set(phone.sync.stored?.songs.map(\.id) ?? []), ["audius:x", "archive:al/dir/1.mp3", "audius:gone"])
        XCTAssertEqual(phone.sync.stored?.playlists.first?.songs.contains("audius:gone"), true)

        phone.account.signOut()
        XCTAssertFalse(phone.sync.isLinked)
        XCTAssertNil(phone.sync.stored)
        XCTAssertEqual(try phone.tracks().count, 2)
    }

    func testTheAccountStaysWhenItsDataCannotBeDeleted() async throws {
        http.answer(place, #"{"error":{"code":403,"message":"rules","status":"PERMISSION_DENIED"}}"#)
        http.answer("accounts:delete", "{}")
        let phone = try makePhone("c")
        await phone.account.deleteAccount()
        XCTAssertTrue(phone.account.isSignedIn)
        XCTAssertNotNil(phone.account.problem)
        http.removeAnswers(place)
        http.answer(place, "{}")
        await phone.account.deleteAccount()
        XCTAssertFalse(phone.account.isSignedIn)
        XCTAssertEqual(http.sent.map(\.method), ["DELETE", "DELETE"])
    }
}
