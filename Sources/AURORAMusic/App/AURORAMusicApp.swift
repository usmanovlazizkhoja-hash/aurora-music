import SwiftUI
import SwiftData
import UIKit

@main
struct AURORAMusicApp: App {
    private let modelContainer: ModelContainer
    private let libraryStore: LibraryStore
    private let listeningMeter: ListeningMeter
    @State private var playerController: PlayerController
    @State private var audioSettings: AudioSettingsStore
    @State private var loudnessAnalyzer: LoudnessAnalyzer

    @State private var onlinePlayer: OnlinePlayer
    @State private var onlineBrowser: OnlineBrowser
    @State private var downloads: DownloadManager
    @State private var recognition: SongRecognition
    @State private var account: AuroraAccount
    @State private var sync: LibrarySync
    @State private var favoriteStations: FavoriteStations
    @State private var pro: ProAccess
    @Environment(\.scenePhase) private var scenePhase

    init() {
        do {
            modelContainer = try ModelContainer(for: Track.self, Playlist.self, ListeningEntry.self)
        } catch {
            fatalError("Unable to create the local music library: \(error)")
        }
        // The audio session is no longer activated here: `PlayerController` activates it
        // when playback starts, so launching the app does not interrupt other apps' audio.
        let dependencies = AppDependencies.live(modelContext: modelContainer.mainContext)
        libraryStore = dependencies.libraryStore
        listeningMeter = dependencies.listeningMeter
        _playerController = State(initialValue: dependencies.playerController)
        _audioSettings = State(initialValue: dependencies.audioSettings)
        _loudnessAnalyzer = State(initialValue: dependencies.loudnessAnalyzer)
        _onlinePlayer = State(initialValue: dependencies.onlinePlayer)
        _onlineBrowser = State(initialValue: dependencies.onlineBrowser)
        _downloads = State(initialValue: dependencies.downloads)
        _recognition = State(initialValue: dependencies.recognition)
        _account = State(initialValue: dependencies.account)
        _sync = State(initialValue: dependencies.sync)
        _favoriteStations = State(initialValue: dependencies.favoriteStations)
        _pro = State(initialValue: dependencies.pro)
    }

    var body: some Scene {
        WindowGroup {
            AppEntrance { RootTabView() }
                .preferredColorScheme(.dark)
                .environment(playerController)
                .environment(audioSettings)
                .environment(loudnessAnalyzer)
                .environment(onlinePlayer)
                .environment(onlineBrowser)
                .environment(downloads)
                .environment(recognition)
                .environment(account)
                .environment(sync)
                .environment(favoriteStations)
                .environment(pro)
                .task { await loudnessAnalyzer.analyzeMissing() }
                .task { await listeningMeter.run() }
                .environment(\.libraryStore, libraryStore)
        }
        .modelContainer(modelContainer)
        .onChange(of: scenePhase) { _, phase in
            guard phase == .background else { return }
            // The system gives AURORA some seconds to finish this.
            let task = UIApplication.shared.beginBackgroundTask()
            Task {
                await sync.saveIfLinked()
                UIApplication.shared.endBackgroundTask(task)
            }
        }
        // The system wakes AURORA for a moment when songs have arrived in the background.
        .backgroundTask(.urlSession(BackgroundDownloads.identifier)) {
            await downloads.finish(within: .seconds(20))
        }
    }
}
