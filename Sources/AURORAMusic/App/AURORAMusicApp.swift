import SwiftUI
import SwiftData

@main
struct AURORAMusicApp: App {
    private let modelContainer: ModelContainer
    private let libraryStore: LibraryStore
    @State private var playerController: PlayerController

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
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .preferredColorScheme(.dark)
                .environment(playerController)
                .environment(\.libraryStore, libraryStore)
        }
        .modelContainer(modelContainer)
    }
}
