# Architecture decisions — initial

1. **Native iOS:** Swift + SwiftUI, because audio-session, background playback and Apple integrations are first-class requirements.
2. **Offline-first:** the library database and imported files live locally. No account or backend is required. The Online tab is an addition that asks public services directly.
3. **Persistence:** SwiftData for track metadata; audio bytes are stored as files, not blobs in the database.
4. **Playback:** the app renders its own PCM stream (see Sound engine). `AVAudioPlayer` remains as a fallback the user can choose.
5. **Pro entitlements:** StoreKit 2 will be isolated behind an entitlement service; purchase state must never be mixed into audio playback logic.
6. **Platform constraint:** source can be authored on Windows, but Xcode builds, simulator testing, signing and App Store submission require macOS.
7. **Project generation:** `project.yml` (XcodeGen) is the single source of truth for targets, build settings and Info.plist properties. The `.xcodeproj` and the generated Info.plist are build artefacts and are not committed.
8. **Concurrency:** strict concurrency checking is `complete` (warnings in Swift 5 mode). Services that touch UI-observed state or `AVAudioSession` are `@MainActor`; heavier work must move off the main actor explicitly rather than by accident.
9. **Playback layering:** `PlayerController` (`@MainActor @Observable`) is the only UI-facing playback state and the single coordinator of six injected dependencies: `PlaybackEngine` (decoding and output), `AudioSessionControlling`, `AudioSessionEventSource` (interruptions, route changes, media-services resets) and `NowPlayingInfoPublishing` / `RemoteCommandRegistering` (lock screen and remote commands), and `PlaybackQueuePersisting` (versioned local queue snapshot). Protocols live in `Playback/`; AVFoundation/MediaPlayer implementations live in `Services/`. The engine receives immutable `PlayableTrack` snapshots, never SwiftData models. `AudioGraphEngine` is the default engine and `AVAudioPlayerEngine` the fallback.
10. **Composition root:** `AppDependencies.live()` is the only place concrete services are created. Views receive `PlayerController` and `LibraryStore` through the SwiftUI environment; there are no global singletons.


## Cross-tab playback presentation
Each tab's content carries the mini-player as a bottom inset, which keeps it above the tab bar. Playback errors are presented by the topmost sheet (`playbackErrorAlert`), because a view cannot show an alert while it presents a sheet.

`RootTabView` owns the app-wide mini-player and expanded Now Playing sheet. Both observe the single `PlayerController` instance injected by the composition root. The mini-player is therefore available from every tab without creating additional playback engines or player state.

`RootTabView` also forwards `scenePhase` changes to `PlayerController`. When the app becomes inactive, the controller stops its 250 ms UI progress polling task but does not stop audio playback. Polling resumes when the app becomes active.

## Library and playlist mutations
Library track deletion is coordinated by `LibraryStore`: the SwiftData record is saved as deleted before the managed audio file is removed. A persistence failure rolls back the model context and is reported to the UI. A file-removal failure is logged and surfaced; in that edge case the database record may already be gone and the orphaned file may require cleanup. Playlist create, rename, delete, add and remove operations explicitly save through `ModelContext` and surface save failures rather than silently discarding them.

## Library ingestion

`LibraryStore` owns the app-managed audio directory. Imports are coordinated with `NSFileCoordinator` so document-provider and iCloud Drive URLs are read through their coordinated URL while security-scoped access is active. The importer hashes source bytes with SHA-256 before copying, skips hashes already present in the SwiftData library and within the current batch, then validates the copied asset using `AVURLAsset.load(.isPlayable)`. Common title, artist, album and duration metadata are extracted from the local copy. File I/O and AVFoundation inspection are performed away from `MainActor`; SwiftData mutations and saves remain on `MainActor`. `Track.contentHash` is optional to support lightweight migration of existing stores. Existing records with a nil hash are not yet fingerprint-backfilled.

## Playback queue persistence

`PlayerController` owns the in-memory playback queue and transport state. Library and playlist rows convert SwiftData `Track` records into immutable `PlayableTrack` values and pass the complete visible playback context to `playQueue`, so Next/Previous and automatic advance operate on the same sequence the user selected. Direct single-track play creates a one-item queue rather than leaving navigation in an invalid state.

`PlaybackQueuePersisting` is a narrow storage boundary. The current `UserDefaultsPlaybackQueuePersistence` implementation stores a versioned Codable snapshot containing track metadata and file URLs, current track identity, queue position, shuffle/repeat settings and the last saved playback position. Audio bytes are never copied into preferences. File URLs are resolved again by name inside the current music folder on launch, because iOS may move the app container on update. On launch, stale file entries are discarded; a valid current item is restored in a paused state and reloaded by the engine only when the user resumes. This is intentionally a metadata snapshot, not cloud sync or a guarantee that an externally moved file can be recovered.

## Sound engine

`PlaybackEngine` stays the transport boundary. `AudioGraphEngine` implements it with separate responsibilities:

- `PCMFileReader` decodes one file and converts it to stereo Float32 at the stream's sample rate.
- `TrackRenderer` (an actor) turns the current and the next track into one stream of blocks. Gapless joins, equal-power crossfades and per-track loudness gain happen here, on samples. The stream keeps the sample rate of the track it was loaded with; following tracks are resampled to it.
- `EffectsChain` holds the nodes for speed, equalizer, limiter and balance. Tests render it offline.
- `AudioGraphEngine` keeps about two seconds scheduled and maps the played frame count to a track and position. Every seek, resume or queue change that affects scheduled audio starts a new epoch; callbacks from older epochs are ignored.

`PlayerController` decides what comes next and announces it with `setUpcoming(_:)` after every change of queue, shuffle, repeat or sleep timer. When the new track becomes audible, the engine sends `.advanced(to:)` and the controller follows without loading. A random choice is kept from announcement to playback. An engine that ignores `setUpcoming(_:)` still works: it sends `.finished` and the controller loads the next track.

A pause can outlive the audio graph (interruptions, output changes), so resuming always renders again from the paused position. A crossfade that was paused resumes with the incoming track only.

Audio that is discarded while it plays (next, seek, pause) fades out on one player node while the new audio starts on another, each with its own volume mixer; new audio that starts inside a track fades in over 256 frames. The engine is paused and the end of the queue reported only 200 ms later, when the effects have played out. The speed unit is part of the graph only at speeds other than 1×: even bypassed it delayed the sound by 75 ms. Crossing 1× therefore rebuilds the graph, which is heard as a short break. A track that becomes unreadable part-way is skipped if another follows; otherwise the error is reported after everything decoded was heard.

The earlier `AudioRenderPipeline` groundwork was removed: it had no seeking, and its settings were fixed when playback started.

## Online playback

`OnlinePlayer` plays streams through `StreamEngine` (`AVPlayerStreamEngine`), apart from `PlayerController`, which plays library files. Both need the audio session, the lock screen and the headphone buttons, so `PlaybackFocus` stands between them and the system: each player gets its own port, activating the session takes the focus, and the player that loses it falls silent. `PlayerController` does not know that the online player exists.

`OnlineBrowser` holds what the Online tab shows. The catalogues (`AudiusCatalog`, `ArchiveCatalog`, `RadioCatalog`, `AppleCatalog`) turn answers into `OnlineTrack`, `OnlineAlbum` and `CatalogSong`; an entry that cannot be read is left out, and a source that fails does not affect the others. All requests go through `HTTPClient`, which tests replace. Requests carry a general program name and nothing about the user.

`OnlineTrack.downloadURL` is set only when the author or the licence permits a copy, and `DownloadManager` ignores songs without it. A download passes through the same import as the user's own files, so it is checked to be audio and compared with the library.

`SongRecognition` first lets `ShazamListener` listen inside the app. Whether Apple serves an app signed with a free Apple ID can only be seen on a device. If it refuses, the refusal is remembered and shown, and `SongRecognition` opens the Shortcuts app with an x-callback-url and reads the answer from the app's own URL scheme.

`StreamEffects` gives streams the equalizer, preamp, balance and a limiter through an audio processing tap. HLS streams offer no track to attach it to and play without them.

## Sound settings and loudness

`AudioSettingsStore` saves `AudioSettings` and passes each change to the controller. Missing or out-of-range saved values fall back to defaults or are clamped. `LoudnessAnalyzer` measures songs one at a time at launch and after an import, and stores loudness and peak in `Track`. The gain aims at -14 LUFS and never lifts the loudest sample above full scale. A song that is already playing keeps its volume when its measurement arrives.


## Shuffle navigation semantics

Shuffle navigation is history-aware. While shuffle is enabled, the controller visits every other item in the current queue once before beginning a new cycle. With repeat off, playback ends after one cycle; Next still starts another. Previous follows the actual playback history rather than the item's physical queue position. If the user goes backwards and then presses Next, the abandoned forward branch is discarded and a new unvisited item is selected. History stores track identifiers, so reordering the queue does not reinterpret old positions. Shuffle history is intentionally session-local; the persisted queue snapshot retains the shuffle toggle but does not persist the navigation history across app relaunches. Queue replacement and shuffle-mode changes establish a new history anchor at the current track.


## Queue rules

A track appears in the queue at most once, so its identifier is enough to locate it; adding a queued track moves it. A track that fails to load is skipped by Next and by automatic advance, with at most one attempt per queued track. After a failure `queueIndex` is kept, so Next continues from there. When the queue ends, the last track stays selected, rewound and paused, and the audio session is released. `LibraryView` calls `removeDeletedTrack(id:)` after deleting a song.

## Playlists and history

`Playlist.tracks` and `Track.playlists` are inverse sides of one many-to-many relationship; without the inverse a track could belong to one playlist only. SwiftData does not preserve the order of a relationship, so `Playlist.trackOrder` stores it and views read `orderedTracks`. `PlaybackHistoryRecorder` receives `PlayerController.onTrackStarted` and updates play counts, also while the app is in the background.
