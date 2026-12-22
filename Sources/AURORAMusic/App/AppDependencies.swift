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

    static func live(modelContext: ModelContext) -> AppDependencies {
        let libraryStore = LibraryStore.live
        let audioSettings = AudioSettingsStore()
        let engine: any PlaybackEngine = audioSettings.usesCompatibilityPlayer
            ? AVAudioPlayerEngine()
            : AudioGraphEngine()
        let playerController = PlayerController(
            engine: engine,
            audioSession: SystemAudioSessionController(),
            sessionEvents: AudioSessionNotificationObserver(),
            nowPlaying: SystemNowPlayingInfoPublisher(),
            remoteCommands: SystemRemoteCommandCenter(),
            queuePersistence: UserDefaultsPlaybackQueuePersistence(
                musicDirectory: libraryStore.musicDirectory
            )
        )
        let history = PlaybackHistoryRecorder(context: modelContext)
        playerController.onTrackStarted = { history.recordStart(of: $0) }
        playerController.apply(audioSettings.settings)
        audioSettings.onChange = { playerController.apply($0) }
        let loudnessAnalyzer = LoudnessAnalyzer(context: modelContext, libraryStore: libraryStore)
        loudnessAnalyzer.onMeasured = { playerController.setNormalizationGain($1, for: $0) }
        return AppDependencies(
            playerController: playerController,
            libraryStore: libraryStore,
            audioSettings: audioSettings,
            loudnessAnalyzer: loudnessAnalyzer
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
