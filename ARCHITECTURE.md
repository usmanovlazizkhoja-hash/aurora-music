# Architecture decisions — initial

1. **Native iOS:** Swift + SwiftUI, because audio-session, background playback and Apple integrations are first-class requirements.
2. **Offline-first:** the library database and imported files live locally. No account or backend is required for core playback.
3. **Persistence:** SwiftData for track metadata; audio bytes are stored as files, not blobs in the database.
4. **Playback foundation:** AVAudioPlayer is used only for the first vertical slice. A dedicated decoder/PCM pipeline is required before claiming broad FLAC/Hi-Res/bit-perfect support.
5. **Pro entitlements:** StoreKit 2 will be isolated behind an entitlement service; purchase state must never be mixed into audio playback logic.
6. **Platform constraint:** source can be authored on Windows, but Xcode builds, simulator testing, signing and App Store submission require macOS.
7. **Project generation:** `project.yml` (XcodeGen) is the single source of truth for targets, build settings and Info.plist properties. The `.xcodeproj` and the generated Info.plist are build artefacts and are not committed.
8. **Concurrency:** strict concurrency checking is `complete` (warnings in Swift 5 mode). Services that touch UI-observed state or `AVAudioSession` are `@MainActor`; heavier work must move off the main actor explicitly rather than by accident.
9. **Playback layering:** `PlayerController` (`@MainActor @Observable`) is the only UI-facing playback state and the single coordinator of six injected dependencies: `PlaybackEngine` (decoding/output of one item), `AudioSessionControlling`, `AudioSessionEventSource` (interruptions, route changes, media-services resets) and `NowPlayingInfoPublishing` / `RemoteCommandRegistering` (lock screen and remote commands), and `PlaybackQueuePersisting` (versioned local queue snapshot). Protocols live in `Playback/`; AVFoundation/MediaPlayer implementations live in `Services/`. The engine receives immutable `PlayableTrack` snapshots, never SwiftData models. `AVAudioPlayerEngine` is the first engine; an AVAudioEngine-based engine will implement the same protocol.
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

## Future audio-rendering pipeline

Do not replace `AVAudioPlayerEngine` in-place with an increasingly complex implementation. Keep `PlaybackEngine` as the transport-facing boundary and introduce separate decoder, PCM render graph and output-device responsibilities when the AVAudioEngine stage begins. Gapless scheduling, crossfade and DSP must be implemented against decoded PCM buffers and measured on real devices; the current AVAudioPlayer implementation does not provide those guarantees.


## PCM rendering foundation

The audio-rendering stage now has a separate PCM boundary. `AudioDecoding` emits bounded planar Float32 `PCMBuffer` chunks; `AudioBufferProcessing` transforms each block away from the main actor; `AudioOutputRendering` schedules PCM into an output graph. `AudioRenderPipeline` coordinates these responsibilities without making the UI-facing `PlayerController` aware of decoder or render-graph details.

`AVAudioFilePCMDecoder` is the first system-codec adapter and `AVAudioEnginePCMOutput` is the first AVAudioEngine render sink. A stateful `BiquadAudioBufferProcessor` now applies preamp and parametric EQ in the PCM domain using Direct Form II Transposed biquads. Its filter state persists across PCM blocks, preventing each decoder chunk from restarting the filters. The output sink owns device rendering and stereo balance only, so preamp/EQ are not applied twice. PCM scheduling has a four-buffer in-flight limit: when the render graph is full, the producer suspends until AVAudioPlayerNode reports that a queued buffer has actually played back. The pipeline has an explicit draining phase and does not report completion merely because decoding reached end-of-file; it waits for scheduled output to finish. Stop and format changes invalidate the scheduling generation and release suspended producers and drain waiters, preventing stale blocks from entering a new render session. This is bounded render-queue backpressure, not a complete end-to-end memory or latency guarantee.

This foundation is not yet the app's active `PlaybackEngine`: the existing `AVAudioPlayerEngine` remains the production composition until the new path has been integrated with transport events, interruption handling, real-device tests and format verification. The Biquad processor has focused tests for preamp gain, flat response and filter-state continuity across block boundaries. Crossfade, stereo-width processing, gapless scheduling and decoder format coverage remain unimplemented.


## Audio DSP preference persistence

`AudioDSPSettingsPersisting` is a dedicated storage boundary for preamp, stereo balance and equalizer configuration. `UserDefaultsAudioDSPSettingsPersistence` stores a versioned Codable snapshot independently from playback queue state. Missing, corrupted or unknown-version snapshots resolve to neutral settings, so preference corruption cannot block application startup. Five focused tests cover defaults, round-trip persistence, corrupted data, schema-version rejection and reset. This storage service is not yet connected to a Settings screen or the active transport engine.

The render output applies bounded backpressure through an asynchronous scheduling contract. At most four PCM buffers may be in flight; additional decoded blocks wait for a playback-completion callback before being submitted. End-of-stream enters a draining phase and waits until all scheduled audio has played, rather than treating decoder completion as audible completion. A generation token invalidates old callbacks, pending submissions and drain waiters after stop or output-format replacement. This behaviour has passed platform-independent pipeline tests and syntax parsing, but still requires an iOS/AVFoundation build and device-level stress testing.


## Shuffle navigation semantics

Shuffle navigation is history-aware. While shuffle is enabled, the controller visits every other item in the current queue once before beginning a new cycle. With repeat off, playback ends after one cycle; Next still starts another. Previous follows the actual playback history rather than the item's physical queue position. If the user goes backwards and then presses Next, the abandoned forward branch is discarded and a new unvisited item is selected. History stores track identifiers, so reordering the queue does not reinterpret old positions. Shuffle history is intentionally session-local; the persisted queue snapshot retains the shuffle toggle but does not persist the navigation history across app relaunches. Queue replacement and shuffle-mode changes establish a new history anchor at the current track.


## Queue rules

A track appears in the queue at most once, so its identifier is enough to locate it; adding a queued track moves it. A track that fails to load is skipped by Next and by automatic advance, with at most one attempt per queued track. After a failure `queueIndex` is kept, so Next continues from there. When the queue ends, the last track stays selected, rewound and paused, and the audio session is released. `LibraryView` calls `removeDeletedTrack(id:)` after deleting a song.

## Playlists and history

`Playlist.tracks` and `Track.playlists` are inverse sides of one many-to-many relationship; without the inverse a track could belong to one playlist only. SwiftData does not preserve the order of a relationship, so `Playlist.trackOrder` stores it and views read `orderedTracks`. `PlaybackHistoryRecorder` receives `PlayerController.onTrackStarted` and updates play counts, also while the app is in the background.
