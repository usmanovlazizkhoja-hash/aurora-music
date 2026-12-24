import SwiftUI
import SwiftData

@main
struct AURORAMusicApp: App {
    private let modelContainer: ModelContainer
    private let libraryStore: LibraryStore
    @State private var playerController: PlayerController
    @State private var audioSettings: AudioSettingsStore
    @State private var loudnessAnalyzer: LoudnessAnalyzer

    @State private var onlinePlayer: OnlinePlayer
    @State private var onlineBrowser: OnlineBrowser
    @State private var downloads: DownloadManager
    @State private var recognition: SongRecognition
    @State private var youTube: YouTubeAccount
    @State private var favoriteStations = FavoriteStations()

    init() {
        do {
            modelContainer = try ModelContainer(for: Track.self, Playlist.self)
        } catch {
            fatalError("Unable to create the local music library: \(error)")
        }
        // The audio session is no longer activated here: `PlayerController` activates it
        // when playback starts, so launching the app does not interrupt other apps' audio.
        let dependencies = AppDependencies.live(modelContext: modelContainer.mainContext)
        libraryStore = dependencies.libraryStore
        _playerController = State(initialValue: dependencies.playerController)
        _audioSettings = State(initialValue: dependencies.audioSettings)
        _loudnessAnalyzer = State(initialValue: dependencies.loudnessAnalyzer)
        _onlinePlayer = State(initialValue: dependencies.onlinePlayer)
        _onlineBrowser = State(initialValue: dependencies.onlineBrowser)
        _downloads = State(initialValue: dependencies.downloads)
        _recognition = State(initialValue: dependencies.recognition)
        _youTube = State(initialValue: dependencies.youTube)
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .preferredColorScheme(.dark)
                .environment(playerController)
                .environment(audioSettings)
                .environment(loudnessAnalyzer)
                .environment(onlinePlayer)
                .environment(onlineBrowser)
                .environment(downloads)
                .environment(recognition)
                .environment(youTube)
                .environment(favoriteStations)
                .task { await loudnessAnalyzer.analyzeMissing() }
                .environment(\.libraryStore, libraryStore)
        }
        .modelContainer(modelContainer)
        // The system wakes AURORA for a moment when songs have arrived in the background.
        .backgroundTask(.urlSession(BackgroundDownloads.identifier)) {
            await downloads.finish(within: .seconds(20))
        }
    }
}
