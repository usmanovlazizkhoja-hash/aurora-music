import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(\.libraryStore) private var libraryStore
    @Query private var tracks: [Track]
    @Environment(AudioSettingsStore.self) private var audioSettings
    @Environment(YouTubeAccount.self) private var youTube
    @State private var storageUsed: Int64?

    private var version: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "\(version) (\(build))"
    }

    var body: some View {
        @Bindable var audioSettings = audioSettings
        NavigationStack {
            List {
                Section("Playback") {
                    LabeledContent("Speed") { SpeedMenu() }
                    LabeledContent("Sleep timer") { SleepTimerMenu() }
                }
                soundSection
                Section {
                    Toggle("Simple player", isOn: $audioSettings.usesCompatibilityPlayer)
                } footer: {
                    Text("Turn this on only if the sound stutters or disappears. The equalizer, crossfade and volume levelling do not work with it. Restart AURORA after changing this.")
                }
                if youTube.isAvailable { YouTubeSettingsSection() }
                Section("Library") {
                    LabeledContent("Songs", value: tracks.count.formatted())
                    LabeledContent(
                        "Total time",
                        value: PlaybackTimeFormatter.string(from: tracks.reduce(0) { $0 + $1.duration })
                    )
                    LabeledContent("Storage", value: storageUsed?.formatted(.byteCount(style: .file)) ?? "…")
                }
                Section {
                    LabeledContent("Version", value: version)
                } header: {
                    Text("AURORA")
                } footer: {
                    Text("Your music stays on this device. AURORA needs no account and collects no data. In the Online tab, what you search for and play is requested from Audius, Internet Archive, Radio Browser, Apple and, if you have connected it, YouTube. The search by sound sends Apple a fingerprint of the sound, or, if you have chosen AudD, sends AudD a short recording.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(AuroraTheme.background)
            .navigationTitle("Settings")
            .task(id: tracks.count) {
                let store = libraryStore
                storageUsed = await Task.detached { store.storageUsed() }.value
            }
        }
    }

    private var soundSection: some View {
        @Bindable var audioSettings = audioSettings
        let crossfade = audioSettings.settings.crossfadeSeconds
        return Section {
            NavigationLink {
                EqualizerView()
            } label: {
                LabeledContent("Equalizer") {
                    if audioSettings.settings.isEqualizerEnabled { Text("On") } else { Text("Off") }
                }
            }
            Toggle("Same volume for all songs", isOn: $audioSettings.settings.normalizesVolume)
            VStack(alignment: .leading) {
                LabeledContent("Crossfade") {
                    if crossfade > 0 { Text("\(Int(crossfade)) s") } else { Text("Off") }
                }
                Slider(
                    value: $audioSettings.settings.crossfadeSeconds,
                    in: AudioSettings.crossfadeRange,
                    step: 1
                ) {
                    Text("Crossfade")
                }
            }
        } header: {
            Text("Sound")
        } footer: {
            Text("Without crossfade, songs follow each other without a pause. Songs of one album are never crossfaded.")
        }
    }
}
