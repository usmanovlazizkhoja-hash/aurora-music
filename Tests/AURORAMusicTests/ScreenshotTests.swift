import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import AURORAMusic

@MainActor
final class ScreenshotTests: XCTestCase {
    private let output = URL(fileURLWithPath: "/tmp/aurora-screens", isDirectory: true)

    func testCaptureScreens() async throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let music = FileManager.default.temporaryDirectory.appending(path: "shots-\(UUID().uuidString)")
        let store = LibraryStore(musicDirectory: music)
        let art = LibraryStore.artworkDirectory(in: music)
        try FileManager.default.createDirectory(at: art, withIntermediateDirectories: true)
        let container = try ModelContainer(
            for: Track.self, Playlist.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let names = ["Northern Lights", "Glass Rivers", "Midnight Drive", "Paper Moons", "Slow Tide",
                     "A Very Long Song Title That Does Not Fit On One Line", "Ember", "Satellite"]
        let artists = ["Sample Artist", "Demo Band", "Test Ensemble"]
        var tracks: [Track] = []
        for (i, name) in names.enumerated() {
            var file: String?
            if i % 4 != 3 {
                let color = UIColor(hue: CGFloat(i) / 8, saturation: 0.7, brightness: 0.8, alpha: 1)
                let image = UIGraphicsImageRenderer(size: .init(width: 600, height: 600)).image { c in
                    color.setFill(); c.fill(.init(x: 0, y: 0, width: 600, height: 600))
                    UIColor.white.withAlphaComponent(0.4).setFill()
                    c.cgContext.fillEllipse(in: .init(x: 120, y: 160, width: 360, height: 360))
                }
                file = "\(i).jpg"
                try XCTUnwrap(image.jpegData(compressionQuality: 0.9)).write(to: art.appending(path: file!))
            }
            let t = Track(title: name, artist: artists[i % 3], album: "Album \(i % 4 + 1)", fileName: "\(i).m4a",
                          duration: 180 + Double(i * 13), trackNumber: i + 1, artworkFileName: file)
            t.isFavorite = i % 3 == 0; t.playCount = i; t.lastPlayedAt = i > 2 ? .now : nil
            if i % 3 == 1 { t.onlineID = "audius:x\(i)" }
            context.insert(t); tracks.append(t)
        }
        for name in ["Evening", "Workout"] {
            let p = Playlist(name: name); context.insert(p); tracks.prefix(5).forEach(p.add)
        }
        try context.save()
        let h = PlayerHarness()
        await h.controller.playQueue(tracks.map(store.playable), startingAt: 1)
        h.engine.currentTime = 74; h.controller.refreshProgress()

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = .dark
        let sound = AudioSettingsStore(defaults: try XCTUnwrap(UserDefaults(suiteName: "shots-\(UUID().uuidString)")))
        sound.settings.isEqualizerEnabled = true
        sound.settings.bandGains = EqualizerPreset.bass.bandGains
        sound.settings.crossfadeSeconds = 4
        let analyzer = LoudnessAnalyzer(context: context, libraryStore: store)
        let net = FakeHTTPClient()
        net.answer("api.audius.co", #"{"data":[{"id":"1","title":"Night Walk","user":{"name":"Sample Artist"},"duration":201,"is_downloadable":true},{"id":"2","title":"Blue Hour With a Rather Long Title","user":{"name":"Demo Band"},"duration":184},{"id":"3","title":"Echoes","user":{"name":"Test Ensemble"},"duration":242,"is_downloadable":true}]}"#)
        net.answer("advancedsearch", #"{"response":{"docs":[{"identifier":"x1","title":"Sample Album","creator":"Demo Label","licenseurl":"https://creativecommons.org/licenses/by/3.0/"},{"identifier":"x2","title":"Second Album","creator":"Demo Label"}]}}"#)
        net.answer("metadata", #"{"files":[{"name":"1.mp3","format":"VBR MP3","title":"Opening","track":"1","length":"3:12"},{"name":"2.mp3","format":"VBR MP3","title":"Closing","track":"2","length":"4:05"}]}"#)
        net.answer("radio-browser", #"[{"stationuuid":"1","name":"Sample FM","url_resolved":"https://r.example/1","country":"Uzbekistan","codec":"MP3","bitrate":128},{"stationuuid":"2","name":"Demo Jazz","url_resolved":"https://r.example/2","country":"France","codec":"AAC","bitrate":64}]"#)
        net.answer("itunes", #"{"results":[{"trackId":1,"trackName":"Sample Hit","artistName":"Demo Star","trackViewUrl":"https://music.apple.com/x","previewUrl":"https://a.example/p.m4a"}]}"#)
        let focus = PlaybackFocus(session: FakeAudioSession(), nowPlaying: FakeNowPlaying(), remoteCommands: FakeRemoteCommands())
        let stream = FakeStreamEngine()
        let online = OnlinePlayer(engine: stream, focus: focus, sessionEvents: FakeAudioSessionEvents(), loadArtwork: { _ in nil })
        let browser = OnlineBrowser(client: net)
        let downloads = DownloadManager(client: net, libraryStore: store, context: context)
        let recognition = SongRecognition(listener: FakeSongListener(), defaults: try XCTUnwrap(UserDefaults(suiteName: "r-\(UUID().uuidString)")))
        let stations = FavoriteStations(defaults: try XCTUnwrap(UserDefaults(suiteName: "s-\(UUID().uuidString)")))
        net.answer("oauth2.googleapis.com", #"{"access_token":"a","expires_in":3600}"#)
        net.answer("youtube/v3/playlists", #"{"items":[{"id":"PL1","snippet":{"title":"Road trip"},"contentDetails":{"itemCount":23}},{"id":"PL2","snippet":{"title":"Evening"},"contentDetails":{"itemCount":1}}]}"#)
        let youTube = YouTubeAccount(http: net, keys: FakeKeyStore(key: "k"))
        func show(_ view: some View) {
            window.rootViewController = UIHostingController(rootView: view.preferredColorScheme(.dark)
                .environment(h.controller).environment(sound).environment(analyzer).environment(online).environment(browser).environment(downloads).environment(recognition).environment(youTube).environment(stations).environment(\.libraryStore, store).modelContainer(container))
            window.makeKeyAndVisible()
        }
        func shoot(_ name: String) async throws {
            try await Task.sleep(for: .seconds(2))
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            try XCTUnwrap(image.jpegData(compressionQuality: 0.85)).write(to: output.appending(path: name + ".jpg"))
        }
        func tabs(_ c: UIViewController) -> UITabBarController? {
            (c as? UITabBarController) ?? c.children.lazy.compactMap(tabs).first
        }
        show(RootTabView())
        for (i, name) in ["1-home", "2-online", "3-library", "4-playlists"].enumerated() {
            try await Task.sleep(for: .seconds(1))
            tabs(try XCTUnwrap(window.rootViewController))?.selectedIndex = i
            try await shoot(name)
        }
        let answer = SongRecognition(listener: FakeSongListener(), defaults: try XCTUnwrap(UserDefaults(suiteName: "a-\(UUID().uuidString)")))
        window.rootViewController = UIHostingController(rootView: OnlineView(requestedSearch: .constant(nil)).preferredColorScheme(.dark)
            .environment(h.controller).environment(online).environment(browser).environment(downloads).environment(answer).environment(youTube).environment(stations).modelContainer(container))
        answer.outcome = .found("Demo Star – Sample Hit")
        try await Task.sleep(for: .seconds(2))
        try await Task.sleep(for: .seconds(2))
        if let excerpt = browser.famousSongs.items.first?.excerpt { online.play([excerpt]); stream.onEvent?(.playing) }
        try await shoot("5-search")
        let listener = FakeSongListener(); listener.result = .unavailable("The operation couldn’t be completed. (com.apple.ShazamKit 202)")
        let refused = SongRecognition(listener: listener, defaults: try XCTUnwrap(UserDefaults(suiteName: "q-\(UUID().uuidString)")))
        await refused.listen()
        show(SoundSearchView().environment(refused)); try await shoot("6-sound")
        let album = OnlineAlbum(id: "x1", title: "Sample Album", artist: "Demo Label", artworkURL: nil, license: "https://creativecommons.org/licenses/by/3.0/")
        show(NavigationStack { OnlineAlbumView(album: album) }); try await shoot("7-album")
        let songs = try await browser.tracks(of: album)
        online.play(songs); stream.duration = 192; stream.onEvent?(.playing); stream.onEvent?(.progress(64))
        show(OnlineNowPlayingView()); try await shoot("8-player")
        show(NavigationStack { YouTubeLibraryView() }); try await shoot("9-youtube")
        show(NavigationStack { List { YouTubeSettingsSection() } }); try await shoot("9b-settings")
        show(NavigationStack { List { YouTubeSettingsSection() } }.environment(YouTubeAccount(http: net))); try await shoot("9c-settings")
        func video(_ id: String, _ title: String) -> YouTubeVideo {
            YouTubeVideo(id: id, title: title, channel: "Sample channel", artworkURL: nil, duration: 212, isEmbeddable: true, isMusic: true)
        }
        // The real player with real videos: does YouTube accept the page of the app?
        var reports: [String] = []
        let queue = YouTubeQueue(videos: [video("M7lc1UVf-VE", "First video"), video("aqz-KE-bpKQ", "Second video")])
        window.rootViewController = UIHostingController(rootView: YouTubePlayerView(videoID: "M7lc1UVf-VE", isActive: true) { reports.append("\($0)") }.frame(height: 220))
        for _ in 0..<40 where !reports.contains("state(1)") { try await Task.sleep(for: .milliseconds(500)) }
        print("YOUTUBE REPORTS", reports)
        show(YouTubeScreen(queue: queue)); try await Task.sleep(for: .seconds(10)); try await shoot("9d-video")
        queue.next(); try await Task.sleep(for: .seconds(8)); print("YOUTUBE REFUSED", queue.hasFailed); try await shoot("9e-next")
    }
}
