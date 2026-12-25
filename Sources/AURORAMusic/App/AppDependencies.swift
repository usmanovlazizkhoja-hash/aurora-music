import SwiftData
import SwiftUI

/// Composition root: the only place where concrete services are created.
/// Everything else receives its dependencies through initialisers or the SwiftUI
/// environment, so no global singletons are needed.
@MainActor
struct AppDependencies {
    let playerController: PlayerController
    let libraryStore: LibraryStore
    let audioSettings: AudioSettingsStore
    let loudnessAnalyzer: LoudnessAnalyzer
    let onlinePlayer: OnlinePlayer
    let onlineBrowser: OnlineBrowser
    let downloads: DownloadManager
    let recognition: SongRecognition
    let account: AuroraAccount
    let sync: LibrarySync
    let favoriteStations: FavoriteStations
    let listeningMeter: ListeningMeter
    let pro: ProAccess

    static func live(modelContext: ModelContext) -> AppDependencies {
        let libraryStore = LibraryStore.live
        let audioSettings = AudioSettingsStore()
        let engine: any PlaybackEngine = audioSettings.usesCompatibilityPlayer
            ? AVAudioPlayerEngine()
            : AudioGraphEngine()
        let audioSession = SystemAudioSessionController()
        let focus = PlaybackFocus(
            session: audioSession,
            nowPlaying: SystemNowPlayingInfoPublisher(),
            remoteCommands: SystemRemoteCommandCenter()
        )
        let libraryPort = focus.port(for: .library)
        let playerController = PlayerController(
            engine: engine,
            audioSession: libraryPort,
            sessionEvents: AudioSessionNotificationObserver(),
            nowPlaying: libraryPort,
            remoteCommands: libraryPort,
            queuePersistence: UserDefaultsPlaybackQueuePersistence(
                musicDirectory: libraryStore.musicDirectory
            )
        )
        let history = PlaybackHistoryRecorder(context: modelContext)
        playerController.onTrackStarted = { history.recordStart(of: $0) }
        let pro = ProAccess()
        let loudnessAnalyzer = LoudnessAnalyzer(context: modelContext, libraryStore: libraryStore)
        loudnessAnalyzer.onMeasured = { playerController.setNormalizationGain($1, for: $0) }

        let client = URLSessionHTTPClient()
        let covers = CoverFiles(client: client)
        let onlinePlayer = OnlinePlayer(
            engine: AVPlayerStreamEngine(),
            focus: focus,
            sessionEvents: AudioSessionNotificationObserver(),
            loadArtwork: { await covers.file(for: $0) }
        )
        let applySound: @MainActor () -> Void = {
            let settings = audioSettings.settings.available(withPro: pro.isOn)
            playerController.apply(settings)
            onlinePlayer.apply(settings)
        }
        applySound()
        audioSettings.onChange = { _ in applySound() }
        pro.onChange = applySound
        focus.onLoss[.library] = { playerController.yieldPlayback() }
        playerController.onSleepTimerFired = { onlinePlayer.pause() }
        let downloads = DownloadManager(
            downloader: BackgroundDownloads(), client: client, libraryStore: libraryStore, context: modelContext
        )
        downloads.onSaved = { Task { await loudnessAnalyzer.analyzeMissing() } }
        let microphone = Microphone(audioSession: audioSession)
        let keys = KeychainKeyStore()
        // Version 0.5.0 could connect YouTube; its permission is not used any more.
        try? KeychainKeyStore(account: "google").save(nil)
        let recognition = SongRecognition(
            shazam: ShazamListener(microphone: microphone),
            audD: AudDListener(recorder: MicrophoneRecorder(microphone: microphone), client: client, keys: keys),
            keys: keys
        )
        let account = AuroraAccount(
            service: FirebaseAuth(key: FirebaseAuth.bundledKey, http: client), google: .bundled, http: client,
            web: SystemWebSignIn(), keys: KeychainKeyStore(account: "aurora-account")
        )
        let favoriteStations = FavoriteStations()
        return AppDependencies(
            playerController: playerController,
            libraryStore: libraryStore,
            audioSettings: audioSettings,
            loudnessAnalyzer: loudnessAnalyzer,
            onlinePlayer: onlinePlayer,
            onlineBrowser: OnlineBrowser(client: client),
            downloads: downloads,
            recognition: recognition,
            account: account,
            sync: LibrarySync(
                account: account, backups: FirestoreBackups(project: FirestoreBackups.bundledProject, http: client),
                http: client, downloads: downloads, stations: favoriteStations, context: modelContext
            ),
            favoriteStations: favoriteStations,
            listeningMeter: ListeningMeter(context: modelContext) {
                if playerController.status == .playing, let track = playerController.currentTrack {
                    return ListeningMeter.Song(title: track.title, artist: track.artist, duration: track.duration)
                }
                if onlinePlayer.status == .playing, let song = onlinePlayer.current {
                    return ListeningMeter.Song(title: song.title, artist: song.artist, duration: song.duration, isRadio: song.isLive)
                }
                return nil
            },
            pro: pro
        )
    }
}

private struct LibraryStoreKey: EnvironmentKey {
    static let defaultValue = LibraryStore.live
}

extension EnvironmentValues {
    var libraryStore: LibraryStore {
        get { self[LibraryStoreKey.self] }
        set { self[LibraryStoreKey.self] = newValue }
    }
}
