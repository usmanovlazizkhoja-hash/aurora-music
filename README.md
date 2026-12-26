# AURORA Music — iOS project foundation

Native SwiftUI starter for iPhone and iPad. The repository can be edited on Windows; generating the Xcode project, building, running the Simulator, signing and App Store upload require macOS + Xcode.

## What's included
- SwiftUI app shell with Home, Library, Playlists and Settings tabs
- Dark premium design tokens
- Local audio-file import through the iOS Files picker (file copying runs off the main thread; files that cannot be read are reported and the rest are imported)
- Local library persistence with SwiftData
- Playback through a `PlaybackEngine` abstraction:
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
- Ten-band equalizer with presets, preamp and balance
- Headphone corrections from the open [AutoEq](https://github.com/jaakkopasanen/AutoEq) project (MIT licence; loaded from GitHub when the user looks for a model) and ten filters with free frequency, gain and Q
- Listening statistics, kept on the device; duplicate finder; editor for names and covers
- Free version and AURORA Pro: Pro holds the headphone corrections with exact bands, crossfade, even volume, statistics, duplicates, own covers and the radio of all countries (the radio of the own country, Russia and Uzbekistan is free). There is no purchase yet; while Pro is being tested, anyone can switch it on and off on its page
- A short silent animation at launch, and once a welcome page with the choice between free and Pro
- Playback without gaps, optional crossfade between albums, and volume levelling
- English and Russian interface
- XcodeGen project specification (`project.yml`)
- App icon

## Online
The Online tab needs the internet; everything else works without it. There is no AURORA server: the app asks these services directly.

| Source | Used for | Saving to the library |
|---|---|---|
| [Audius](https://audius.co) | Songs musicians publish themselves; those that may only be heard are listed apart | Only songs whose author allows downloads |
| [Internet Archive, open albums](https://archive.org/details/audio): net labels, Jamendo albums, Free Music Archive, Musopen | Albums that name a Creative Commons licence | Yes |
| [Live Music Archive](https://archive.org/details/etree) | Concerts shared with the artists' permission for non-commercial use | Yes; concerts that may only be heard are left out |
| [Records before 1926](https://archive.org/details/georgeblood) and the [Museum of Russian Culture](https://archive.org/details/mrcsf-music) | Copyright in the recordings has ended in the United States; the museum names a Creative Commons licence | Yes |
| [Radio Browser](https://www.radio-browser.info) | Radio stations | No |
| Apple's search | Well-known songs: an excerpt of half a minute with Apple's badge, and links to Apple Music and Spotify | No |
| YouTube's own pages | Well-known songs in full, in the system's browser view inside the app, with YouTube's picture and ads; nothing is extracted or saved | No |

- The source page and licence of a saved song are kept with it and shown in its menu.
- The equalizer and balance work for streams too, except HLS radio. Crossfade, speed and volume levelling apply to files in the library.
- **Downloads** go to the library, where "Downloaded" lists them, and play without internet. The system loads them (background `URLSession`), also while the screen is locked; songs still on their way are remembered when the app closes. The arrow downloads; a lock marks songs whose author allows only listening.
- **AURORA playlists**: hits of the week, the best of all time, new talents, eight moods and nine genres. They are collected on the device from Audius' charts and from the genres and moods its musicians chose; at most 50 songs, three per artist, each between one and 15 minutes long. "Download as a playlist" saves the songs whose authors allow it and makes a playlist of them in the library, in the same order, also when the app closes meanwhile.
- **Hits by country**: Uzbek, Russian and Kazakh hits are the songs of well-known artists that are played most now (their numbers are in `HitList`, the songs come from Apple with each visit); Turkish and world hits are the charts of the iTunes Store. AURORA plays excerpts and opens the whole songs on YouTube; they cannot be downloaded. Songs of the last twelve months come first, and a list older than six hours is loaded again. Next to them stand albums of the same country whose open licence allows downloading (chosen by hand in `HitList.freeAlbums`, from the Internet Archive). The playlists are in the Online and Playlists tabs.
- **Popular in the world and by country**: the iTunes Store's lists of best-selling songs. Apple has no world list; AURORA joins those of eight large countries. The songs are well-known ones: an excerpt here, the whole song on YouTube, no download.
- **Search by sound** uses ShazamKit. Apple refuses it to an app signed with a free Apple ID (error 202, seen on a device). In that case AURORA uses [AudD](https://audd.io) with the user's own key, which is entered once and kept in the Keychain. It can be tried without a key first: AudD publishes the token `test` for up to 10 searches a day. The app and this repository contain no private key. A search sends AudD 5 seconds from the microphone, and another 9 if those are not enough; the recording is deleted from the device at once. For the App Store, a key must not be asked of users or put into the app: use ShazamKit with a paid developer account, or a server.
- **Account** (optional): email and password, or Google, kept by Firebase Authentication and used through its web interface without an SDK. The renewing token stays in the Keychain; passwords are never stored. Cloud Firestore keeps one document per account with the list of online songs, favourites, playlists and stations; the songs are downloaded again from their sources on a new device, and imported files are not included. `firestore.rules` lets a user reach only their own document. The account and its document can be deleted in the app. It needs `FIREBASE_KEY` and `GOOGLE_CLIENT_ID` in `project.yml`, which are public by design; without them the account is hidden. Before an App Store release: Sign in with Apple next to Google, and a privacy policy.
- **Tidy song names** (Library, sort menu) suggests names without additions such as "(muzod.net)", and takes the name from the artist field when the title says only "song". The user confirms them; the files are not changed.

## Sound engine
`AudioGraphEngine` plays the library. `TrackRenderer` decodes tracks into one continuous stereo PCM stream away from the main actor, so consecutive tracks are joined on the sample or overlapped for a crossfade. `EffectsChain` then applies speed, a ten-band equalizer with preamp, a peak limiter and balance. `LoudnessAnalyzer` measures each song once (ITU-R BS.1770) so that songs play at a similar volume.

Settings > Simple player switches to the previous `AVAudioPlayerEngine` after a restart, in case the new engine misbehaves on a device. It has no equalizer, crossfade, gapless playback or volume levelling.

## Audio-format status
`AudioFormatTests` imports, decodes, seeks and joins one-second files written by FFmpeg and LAME, in the iOS Simulator:

| Format | Tested variants |
|---|---|
| MP3 | constant and variable bit rate, 44.1 kHz |
| AAC (m4a) | 44.1 kHz |
| ALAC (m4a) | 44.1 kHz |
| WAV | 16-bit, 44.1 kHz |
| AIFF | 24-bit, 44.1 kHz |
| FLAC | 16-bit 44.1 kHz, 24-bit 96 kHz |

- `testUnusualVariantsDecode` also covers mono and 5.1 files, 8 to 192 kHz, and 8, 16, 24 and 32-bit samples. Rates above 96 kHz are converted to 96 kHz.
- `testLongFilesKeepTheirLengthAndPosition` plays one-minute MP3 (variable bit rate, with and without a header that states the length) and AAC files to the end and seeks in them.
- Damaged and truncated files are refused or skipped; they do not stop the queue.
- MP3 and AAC join without a gap when the encoder stored its padding, as LAME and FFmpeg do. MP3 files at 24 kHz and below keep their padding (measured: 75 ms).
- WavPack, APE, Ogg and CUE sheets are not supported.
- Do not describe the app as bit-perfect or Hi-Res: the audio passes through the effects chain and the system mixer, and the output of a physical device has not been measured.

`MeasuredPlaybackTests` records what the engine outputs, sample by sample, and measures gaps, clicks, crossfade length, position and memory. The output of a physical device has not been measured.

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

Expected: `UIBackgroundModes` contains `audio`, `CFBundleShortVersionString` is `0.8.3`, `CFBundleVersion` is `20`.

## Build settings
| Setting | Value | Notes |
|---|---|---|
| Product (bundle) name | `AURORA Music` | Display name is also `AURORA Music` |
| Module name | `AURORAMusic` | Set explicitly via `PRODUCT_MODULE_NAME`; tests use `@testable import AURORAMusic` |
| Bundle identifier | `io.github.usmanovlazizkhoja-hash.auroramusic` | Permanent; changing it makes iOS treat the app as a different one with an empty library |
| Marketing version | `0.8.3` | `MARKETING_VERSION` |
| Build number | `19` | `CURRENT_PROJECT_VERSION` — increment for every build that is handed out |
| Swift language mode | Swift 5 (`SWIFT_VERSION = 5.0`) | Compiled by the Swift 6.x toolchain in Xcode 16 |
| Strict concurrency | `complete` | Reported as warnings in Swift 5 mode; treat new warnings as defects |
| iOS deployment target | 17.0 | |
| Devices | iPhone and iPad | |
| Orientations | Portrait on iPhone; all orientations on iPad | |
| Background audio | `UIBackgroundModes = [audio]` | Declared via XcodeGen `info:` properties |
| App icon | `AppIcon` asset | 1024×1024 PNG without alpha |

## Languages
English is the source language; Russian is in `Resources/Localizable.xcstrings`. Add a translation there for every new text.

## Privacy manifest
`Sources/AURORAMusic/Resources/PrivacyInfo.xcprivacy` declares:

- **Audio data**, for the app's function, linked to the user, not used for tracking: a search by sound sends AudD a few seconds from the microphone together with the user's own key or the public trial token. What AudD keeps has not been verified, so this is the cautious answer.
- **`UserDefaults`** (reason CA92.1: the app reads only its own data): the playback queue, sort order, sound settings, favourite stations, songs found by sound and unfinished downloads.
- No tracking.

Not declared: words typed into the online search go to Apple, Audius, the Internet Archive and Radio Browser only to answer that search. The user's own music files are never uploaded. An App Store release also needs a privacy policy that says all this. Update the manifest whenever another API category that requires a reason, or a third-party SDK, is introduced.

## Install without a Mac
After its tests pass, every push to `main` or `online` also builds the app for a real iPhone and attaches an unsigned `AURORA-Music.ipa` to the `iphone-build` release. A tool such as Sideloadly signs it with an Apple ID while installing. With a free Apple ID the app stops opening after 7 days and must be installed again over the existing one.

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

**Schema change:** `Track` and `Playlist` gained properties, and their relationship became many-to-many. `LibraryMigrationTests` opens a store with the schema of version 0.1.0 (1); older schemas are not tested.

**Verification boundary:** the GitHub Actions workflow compiles the app with Xcode and runs the unit tests in the iOS Simulator; see the latest run for the state of a given revision. The app has not been tested on a physical iPhone/iPad, and real audio output, background playback, AirPlay and interruptions need such a test. StoreKit 2 is not implemented.

## Library import pipeline

The local importer now coordinates access to external document-provider URLs, computes a SHA-256 content fingerprint, skips exact duplicates, validates that AVFoundation can open the copied asset as playable, and extracts title, artist, album, and duration metadata. Media inspection and file I/O run away from the main actor; SwiftData writes remain on the main actor. Covers and track numbers are read at import only; songs imported by an earlier version need to be imported again to get them. Existing records retain compatibility because the new `contentHash` field is optional. Exact duplicate suppression is guaranteed for records imported after this pipeline is introduced; older records without a stored fingerprint are not automatically backfilled yet.
