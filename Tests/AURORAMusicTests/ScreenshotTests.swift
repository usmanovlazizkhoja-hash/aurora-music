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
            for: Track.self, Playlist.self, ListeningEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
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
        await h.controller.playQueue(tracks.map(store.playable), startingAt: 5)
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
        net.answer("SCL177", #"{"response":{"docs":[{"identifier":"SCL177","title":"[SCL177] Со мною вот что — Добро пожаловать в машину","creator":"Со мною вот что"},{"identifier":"EXT33","title":"Dis-Ney - Мир так прекрасен"},{"identifier":"MIXG034","title":"[MIXG034] VAD – Щедрый вечер"}]}}"#)
        net.answer("advancedsearch", #"{"response":{"docs":[{"identifier":"x1","title":"Sample Album","creator":"Demo Label","licenseurl":"https://creativecommons.org/licenses/by/3.0/"},{"identifier":"x2","title":"Second Album","creator":"Demo Label"}]}}"#)
        net.answer("metadata", #"{"files":[{"name":"1.mp3","format":"VBR MP3","title":"Opening","track":"1","length":"3:12"},{"name":"2.mp3","format":"VBR MP3","title":"Closing","track":"2","length":"4:05"}]}"#)
        net.answer("radio-browser", #"[{"stationuuid":"1","name":"Sample FM","url_resolved":"https://r.example/1","country":"Uzbekistan","codec":"MP3","bitrate":128},{"stationuuid":"2","name":"Demo Jazz","url_resolved":"https://r.example/2","country":"France","codec":"AAC","bitrate":64}]"#)
        net.answer("itunes.apple.com/search", #"{"results":[{"trackId":1,"trackName":"Sample Hit","artistName":"Demo Star","trackViewUrl":"https://music.apple.com/x","previewUrl":"https://a.example/p.m4a"}]}"#)
        let focus = PlaybackFocus(session: FakeAudioSession(), nowPlaying: FakeNowPlaying(), remoteCommands: FakeRemoteCommands())
        let stream = FakeStreamEngine()
        let online = OnlinePlayer(engine: stream, focus: focus, sessionEvents: FakeAudioSessionEvents(), loadArtwork: { _ in nil })
        let browser = OnlineBrowser(client: net)
        let downloads = DownloadManager(client: net, libraryStore: store, context: context)
        let recognition = SongRecognition(listener: FakeSongListener(), defaults: try XCTUnwrap(UserDefaults(suiteName: "r-\(UUID().uuidString)")))
        let stations = FavoriteStations(defaults: try XCTUnwrap(UserDefaults(suiteName: "s-\(UUID().uuidString)")))
        net.answer("rss/topsongs", #"{"feed":{"entry":[{"im:name":{"label":"World Hit"},"im:artist":{"label":"Demo Star"},"link":[{"attributes":{"rel":"alternate","href":"https://music.apple.com/x"}},{"attributes":{"rel":"enclosure","href":"https://a.example/p.m4a"}}],"id":{"attributes":{"im:id":"11"}}},{"im:name":{"label":"A Long Name of a Popular Song"},"im:artist":{"label":"Demo Star & Another Singer"},"link":[{"attributes":{"rel":"alternate","href":"https://music.apple.com/y"}}],"id":{"attributes":{"im:id":"12"}}}]}}"#)
        let guest = AuroraAccount(service: FirebaseAuth(key: "K", http: net), google: nil, http: net, web: FakeWebSignIn(), keys: FakeKeyStore(), defaults: try XCTUnwrap(UserDefaults(suiteName: "g-\(UUID().uuidString)")))
        let guestSync = LibrarySync(account: guest, backups: nil, http: net, downloads: downloads, stations: stations, context: context, defaults: try XCTUnwrap(UserDefaults(suiteName: "g-\(UUID().uuidString)")))
        let pro = ProAccess(defaults: try XCTUnwrap(UserDefaults(suiteName: "pro-\(UUID().uuidString)")))
        func show(_ view: some View) {
            window.rootViewController = UIHostingController(rootView: view.preferredColorScheme(.dark)
                .environment(h.controller).environment(sound).environment(analyzer).environment(online).environment(browser).environment(downloads).environment(recognition).environment(stations).environment(guest).environment(guestSync).environment(pro).environment(\.libraryStore, store).modelContainer(container))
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
        func find<V: UIView>(_ type: V.Type, in view: UIView) -> [V] {
            view.subviews.flatMap { ([$0 as? V].compactMap { $0 }) + find(type, in: $0) }
        }
        show(RootTabView())
        try await Task.sleep(for: .seconds(1))
        if let list = find(UIScrollView.self, in: window).first(where: { $0.contentSize.height > $0.bounds.height && $0.contentSize.width <= $0.bounds.width }) {
            list.setContentOffset(.init(x: 0, y: 200), animated: false); try await shoot("0-home-scrolled")
            list.setContentOffset(.init(x: 0, y: list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom), animated: false)
            try await shoot("0-home-end")
        }
        for (i, name) in [(2, "0-library-end"), (4, "0-settings-end")] {
            tabs(try XCTUnwrap(window.rootViewController))?.selectedIndex = i
            try await Task.sleep(for: .seconds(1))
            for list in find(UIScrollView.self, in: window) where list.window != nil && list.contentSize.width <= list.bounds.width && list.contentSize.height > list.bounds.height / 2 {
                list.setContentOffset(.init(x: 0, y: max(-list.adjustedContentInset.top, list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom)), animated: false)
            }
            try await shoot(name)
        }
        show(OnlineView(requestedSearch: .constant(nil)))
        try await Task.sleep(for: .seconds(1))
        for control in find(UISegmentedControl.self, in: window) { control.selectedSegmentIndex = 1; control.sendActions(for: .valueChanged) }
        try await shoot("0-radio-free")
        show(RootTabView())
        for (i, name) in ["1-home", "2-online", "3-library", "4-playlists"].enumerated() {
            try await Task.sleep(for: .seconds(1))
            tabs(try XCTUnwrap(window.rootViewController))?.selectedIndex = i
            try await shoot(name)
        }
        let answer = SongRecognition(listener: FakeSongListener(), defaults: try XCTUnwrap(UserDefaults(suiteName: "a-\(UUID().uuidString)")))
        window.rootViewController = UIHostingController(rootView: OnlineView(requestedSearch: .constant(nil)).preferredColorScheme(.dark)
            .environment(h.controller).environment(online).environment(browser).environment(downloads).environment(answer).environment(stations).environment(pro).modelContainer(container))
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
        show(NavigationStack { CollectionView(collection: .mood(.chill)) }); try await shoot("9-collection")
        show(NavigationStack { ChartView() }); try await shoot("9b-chart")
        net.answer("lookup", #"{"results":[{"wrapperType":"artist"},{"wrapperType":"track","trackId":31,"trackName":"Sample Hit","artistName":"Demo Star","trackViewUrl":"https://music.apple.com/x","previewUrl":"https://a.example/p.m4a"},{"wrapperType":"track","trackId":32,"trackName":"Another Popular Song With a Long Name","artistName":"Demo Star","releaseDate":"2026-11-01T07:00:00Z","trackViewUrl":"https://music.apple.com/y"}]}"#)
        show(NavigationStack { HitListView(list: .russian) }); try await shoot("9c-hits")
        net.answer("securetoken", #"{"user_id":"u1","id_token":"id","refresh_token":"r","expires_in":"3600"}"#)
        net.answer("firestore", #"{"error":{"code":404,"message":"none","status":"NOT_FOUND"}}"#)
        for (name, key) in [("a-signin", nil), ("b-account", "r")] as [(String, String?)] {
            let suite = try XCTUnwrap(UserDefaults(suiteName: "k-\(UUID().uuidString)"))
            if key != nil { suite.set("listener@example.com", forKey: "aurora.account.email") }
            let account = AuroraAccount(service: FirebaseAuth(key: "K", http: net), google: GoogleClient(id: "1-a.apps.googleusercontent.com"), http: net, web: FakeWebSignIn(), keys: FakeKeyStore(key: key), defaults: suite)
            let sync = LibrarySync(account: account, backups: FirestoreBackups(project: "p", http: net), http: net, downloads: downloads, stations: stations, context: context, defaults: suite)
            show(NavigationStack { AccountView() }.environment(account).environment(sync)); try await shoot(name)
        }
        for day in 0..<7 {
            for (i, name) in names.prefix(5).enumerated() {
                let e = ListeningEntry(day: Calendar.current.date(byAdding: .day, value: -day, to: Calendar.current.startOfDay(for: .now))!, key: name, title: name, artist: artists[i % 3], isRadio: false)
                e.seconds = Double((i * 7 + day * 13) % 23) * 60 + 90; e.plays = i + 1; context.insert(e)
            }
        }
        context.insert(Track(title: "Glass Rivers", artist: "Demo Band", album: "Hits", fileName: "x.mp3", duration: 194))
        try context.save()
        sound.settings.precise = try XCTUnwrap(PreciseEqualizer(text: "Preamp: -6.0 dB\nFilter 1: ON LSC Fc 105 Hz Gain 2.6 dB Q 0.70\nFilter 2: ON PK Fc 514 Hz Gain -4.4 dB Q 0.68\nFilter 3: ON PK Fc 8903 Hz Gain 6.0 dB Q 1.66\nFilter 4: ON PK Fc 4613 Hz Gain 3.4 dB Q 2.46"))
        sound.settings.precise.headphones = "Sample Phones 2"; sound.settings.precise.source = "Demo Lab"
        for moment in [0.5, 1.2, 2.4] { show(IntroFrame(time: moment)); try await shoot("i-intro-\(moment)") }
        show(WelcomeView {}); try await shoot("j-welcome")
        show(SettingsView().tint(AuroraTheme.violet)); try await shoot("c-settings-free")
        show(NavigationStack { ProView() }); try await shoot("d-pro-free")
        pro.isOn = true
        show(SettingsView().tint(AuroraTheme.violet)); try await shoot("c-settings")
        show(NavigationStack { ProView() }); try await shoot("d-pro")
        show(NavigationStack { StatisticsView() }); try await shoot("e-stats")
        show(NavigationStack { PreciseEqualizerView() }.tint(AuroraTheme.violet)); try await shoot("f-exact")
        show(DuplicatesView().tint(AuroraTheme.violet)); try await shoot("g-duplicates")
        show(TrackEditorView(track: tracks[1]).tint(AuroraTheme.violet)); try await shoot("h-editor")
    }
}
