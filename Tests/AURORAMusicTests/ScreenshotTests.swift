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
        func show(_ view: some View) {
            window.rootViewController = UIHostingController(rootView: view.preferredColorScheme(.dark)
                .environment(h.controller).environment(sound).environment(analyzer).environment(\.libraryStore, store).modelContainer(container))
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
        for (i, name) in ["1-home", "2-library", "3-playlists", "4-settings"].enumerated() {
            try await Task.sleep(for: .seconds(1))
            tabs(try XCTUnwrap(window.rootViewController))?.selectedIndex = i
            try await shoot(name)
        }
        show(NowPlayingView()); try await shoot("5-player")
        show(NavigationStack { EqualizerView() }); try await shoot("6-equalizer")
        show(NavigationStack { SettingsView() }); try await shoot("8-settings")
        show(NavigationStack { TrackGroupView(group: TrackGroup.albums(from: tracks)[0]) }); try await shoot("7-album")
    }
}
