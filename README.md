# AURORA Music — iOS project foundation

Native SwiftUI starter for iPhone and iPad. The repository can be edited on Windows; generating the Xcode project, building, running the Simulator, signing and App Store upload require macOS + Xcode.

## What's included
- SwiftUI app shell with Home, Library, Playlists and Settings tabs
- Dark premium design tokens
- Local audio-file import through the iOS Files picker (file copying runs off the main thread; files that cannot be read are reported and the rest are imported)
- Local library persistence with SwiftData
- Single-track playback through a `PlaybackEngine` abstraction, currently implemented with `AVAudioPlayer`:
  play, pause, resume, stop, seeking and live progress
- Playback queue with Next/Previous navigation, cycle-based shuffle without repeats, shuffle-aware Previous navigation, repeat modes and automatic track advance
- Queue snapshot persistence and paused restoration after relaunch (local app-managed files only)
- Library and playlist playback populate the queue with the selected collection
- Audio session activated only when playback starts (opening the app does not interrupt other apps' audio)
- Handling of audio-session interruptions, headphone/output-device disconnection and media-services resets
- Lock screen / Control Center integration: Now Playing metadata and cover, remote play/pause/toggle, next/previous and scrubbing
- Embedded covers, extracted at import and shown throughout the app
- Songs, Albums, Artists and Favorites views in the library, with sorting and search
- Queue screen: jump, reorder, remove; Play Next and Add to Queue from any song
- Tracks that cannot be opened are skipped instead of ending the queue
- Playback speed (0.5×–2×), sleep timer (minutes or end of track), AirPlay / output picker
- Recently played and most played shelves, from play counts stored on the device
- Playlists keep the user's order, and a song can be in several playlists
- Playback errors surfaced to the user
- Persistent mini-player available across tabs, with a dedicated expanded Now Playing sheet
- UI progress polling suspended while the app is inactive; audio playback itself is not paused
- Library tracks can be removed with their managed local audio file; failed model saves are surfaced
- Playlist rename, explicit save/error handling for playlist edits, and persisted playlist deletion
- Empty search state for library filtering
- `audio` background mode declared in Info.plist
- Versioned local persistence foundation for DSP preferences (preamp, balance and EQ); not yet connected to the Settings UI
- XcodeGen project specification (`project.yml`)
- Asset catalog with a **temporary placeholder app icon** (see below)

## PCM / AVAudioEngine engineering stage
A separate PCM pipeline has been added alongside the current transport engine: a bounded AVAudioFile decoder adapter, a Float32 PCM block model, a stateful off-main-actor DSP boundary, and an AVAudioEngine output sink. `BiquadAudioBufferProcessor` applies preamp and parametric EQ with persistent filter state across PCM block boundaries; the output sink handles stereo balance and device rendering to avoid double-applying DSP. The output sink limits its in-flight queue to four PCM buffers and suspends the producer when that queue is full. Queue slots are released after playback completion, and the pipeline drains all scheduled audio before reporting end-of-stream. It is an engineering foundation and is not yet selected by the app composition root. The current AVAudioPlayer path remains active until the new engine is integrated and validated on physical iOS devices.

## Audio-format status
This foundation uses Apple's `AVAudioPlayer`. It is suitable for an initial playback vertical slice only.

- **No audio format is currently verified as supported.** The supported-format list will be established by automated decode/playback tests and device testing, not by assumption. Until then, do not market any specific format (including FLAC or other lossless formats) as supported.
- WavPack, APE and CUE sheets require a dedicated decoder/parser layer that does not exist yet.
- Do not market this build as a lossless, Hi-Res or bit-perfect player. The PCM decoder and AVAudioEngine output foundation exists, but it is not yet the active transport engine and has not been validated on physical iOS devices.
- The active transport engine is still `AVAudioPlayerEngine`; gapless playback, crossfade, stereo-width DSP and automatic track transitions inside the AVAudioEngine render graph are not yet implemented.

## Requirements on Mac
- **Xcode 16 or later.** The code relies on the iOS 18 SDK annotation that makes SwiftUI `View` main-actor isolated (views call `@MainActor` services). Older Xcode versions are not supported.
- iOS deployment target: 17.0
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`
- Apple Developer account only when device signing / TestFlight distribution is needed

## Generate and open the Xcode project
The Xcode project is **generated and not committed**. `project.yml` is the single source of truth for targets and build settings. From the repository root on macOS:

```bash
xcodegen generate
open AURORAMusic.xcodeproj
```

Re-run `xcodegen generate` after pulling changes or editing `project.yml`. Do not edit build settings in Xcode's UI; they are overwritten on the next generation. `xcodegen generate` also writes `Generated/AURORAMusic-Info.plist` (git-ignored) from the `info:` section of `project.yml`.

## Build and test from the command line
```bash
xcodegen generate
xcodebuild -project AURORAMusic.xcodeproj -scheme AURORAMusic \
  -destination 'platform=iOS Simulator,name=iPhone 16' build test
```

`.github/workflows/ios.yml` does the same on a GitHub-hosted Mac for every push, so the app can be built and tested without owning one.

Replace the Simulator name with one listed by `xcrun simctl list devices available`.

To confirm the background-audio declaration reached the built app:

```bash
plutil -p ~/Library/Developer/Xcode/DerivedData/AURORAMusic-*/Build/Products/Debug-iphonesimulator/"AURORA Music.app"/Info.plist \
  | grep -A2 -E 'UIBackgroundModes|CFBundleShortVersionString|CFBundleVersion'
```

Expected: `UIBackgroundModes` contains `audio`, `CFBundleShortVersionString` is `0.1.0`, `CFBundleVersion` is `1`.

## Build settings
| Setting | Value | Notes |
|---|---|---|
| Product (bundle) name | `AURORA Music` | Display name is also `AURORA Music` |
| Module name | `AURORAMusic` | Set explicitly via `PRODUCT_MODULE_NAME`; tests use `@testable import AURORAMusic` |
| Bundle identifier | `io.github.usmanovlazizkhoja-hash.auroramusic` | Permanent; changing it makes iOS treat the app as a different one with an empty library |
| Marketing version | `0.1.0` | `MARKETING_VERSION` |
| Build number | `1` | `CURRENT_PROJECT_VERSION` — increment for every TestFlight/App Store upload |
| Swift language mode | Swift 5 (`SWIFT_VERSION = 5.0`) | Compiled by the Swift 6.x toolchain in Xcode 16 |
| Strict concurrency | `complete` | Reported as warnings in Swift 5 mode; treat new warnings as defects |
| iOS deployment target | 17.0 | |
| Devices | iPhone and iPad | |
| Orientations | Portrait on iPhone; all orientations on iPad | |
| Background audio | `UIBackgroundModes = [audio]` | Declared via XcodeGen `info:` properties |
| App icon | `AppIcon` asset | Temporary placeholder |

## Temporary app icon
`Sources/AURORAMusic/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-Placeholder-1024.png` is a **temporary placeholder** (gradient with the text "TEMP ICON"), generated programmatically so that the asset catalog and `ASSETCATALOG_COMPILER_APPICON_NAME` are wired up. It must be replaced with final artwork before any TestFlight or App Store submission. The replacement must be a 1024×1024 PNG without an alpha channel.

## Privacy manifest
`Sources/AURORAMusic/Resources/PrivacyInfo.xcprivacy` declares the use of `UserDefaults` (reason CA92.1: the app reads only its own data): the playback queue, the library sort order and DSP preferences are stored there. It declares no tracking and no data collection. Update it whenever another API category that requires a reason, or a third-party SDK, is introduced.

## Install without a Mac
Run the "iPhone file" workflow (Actions tab). It attaches an unsigned `AURORA-Music.ipa` to the `iphone-build` release. A tool such as Sideloadly signs it with an Apple ID while installing. With a free Apple ID the app stops opening after 7 days and must be installed again over the existing one.

## Run on a device
1. Generate and open the project in Xcode.
2. Select the app target → Signing & Capabilities.
3. Select your Apple Developer Team.
4. Connect iPhone/iPad or use a supported wireless debugging setup.
5. Select the device and press Run.
6. Test import and playback with audio files you own or are licensed to use.

## Windows workflow
Windows can be used for source editing, Git, issue tracking and design work. It cannot run Xcode or the iOS Simulator. Keep the repository in Git and use a Mac (local or rented cloud Mac) for generating, building and testing the iOS app. Nothing should be reported as building or passing until it has been run on macOS.

## Repository structure
```text
AURORA-Music/
├── project.yml              # XcodeGen spec (source of truth)
├── README.md
├── ARCHITECTURE.md
├── CLAUDE.md
├── .gitignore
├── Sources/
│   └── AURORAMusic/
│       ├── App/
│       ├── DesignSystem/
│       ├── Models/
│       ├── Playback/        # PlayerController, PlaybackEngine and system-service protocols
│       ├── Services/        # AVFoundation / MediaPlayer adapters, LibraryStore
│       ├── Resources/
│       │   └── Assets.xcassets/
│       └── Features/
│           ├── Home/
│           ├── Library/
│           ├── Player/
│           ├── Playlists/
│           └── Settings/
└── Tests/
    └── AURORAMusicTests/
        └── Support/         # Fakes for PlaybackEngine and system services
```

Generated, not committed: `AURORAMusic.xcodeproj/`, `Generated/`, build output.


## Current implementation status
The current source revision includes the features listed above, including the cross-tab mini-player, background-aware UI progress polling, library track removal, playlist rename, and explicit playlist persistence error handling.

**Schema change:** `Track` and `Playlist` gained properties, and their relationship became many-to-many. The defaults are chosen for automatic migration, but migrating a store created by an earlier build has not been tested.

**Verification boundary:** the GitHub Actions workflow compiles the app with Xcode and runs the unit tests in the iOS Simulator; see the latest run for the state of a given revision. The app has not been tested on a physical iPhone/iPad, and real audio output, background playback, AirPlay and interruptions need such a test. The AVAudioEngine output code still requires physical-device validation. Extended format support, gapless playback, crossfade, production DSP integration and StoreKit 2 remain future implementation work. Do not describe those capabilities as implemented.

## Library import pipeline

The local importer now coordinates access to external document-provider URLs, computes a SHA-256 content fingerprint, skips exact duplicates, validates that AVFoundation can open the copied asset as playable, and extracts title, artist, album, and duration metadata. Media inspection and file I/O run away from the main actor; SwiftData writes remain on the main actor. Covers and track numbers are read at import only; songs imported by an earlier version need to be imported again to get them. Existing records retain compatibility because the new `contentHash` field is optional. Exact duplicate suppression is guaranteed for records imported after this pipeline is introduced; older records without a stored fingerprint are not automatically backfilled yet.
