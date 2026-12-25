import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(\.libraryStore) private var libraryStore
    @Query private var tracks: [Track]
    @Environment(AudioSettingsStore.self) private var audioSettings
    @Environment(AuroraAccount.self) private var account
    @Environment(ProAccess.self) private var pro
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
                if account.isAvailable { Section { AccountRow() } }
                Section {
                    NavigationLink { ProView() } label: { ProRow() }
                    NavigationLink { ProGate { StatisticsView() } } label: {
                        LabeledContent {
                            if !pro.isOn { ProBadge() }
                        } label: {
                            Label("Statistics", systemImage: "chart.bar.fill")
                        }
                    }
                }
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
                    Text("Your own music files are never sent anywhere, and playing music needs no account. If you create one, AURORA keeps your email and the list of your online songs and playlists with Google's Firebase service until you delete the account. In the Online tab, what you search for and play is requested from Audius, Internet Archive, Radio Browser and Apple. The search by sound sends Apple a fingerprint of the sound, or, if you have chosen AudD, sends AudD a recording of a few seconds from the microphone. These services handle what they receive by their own rules.")
                }
            }
            .scrollContentBackground(.hidden)
            .playerBarSpace()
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
            if pro.isOn {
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
            } else {
                ProLockedRow("Same volume for all songs")
                ProLockedRow("Crossfade")
            }
        } header: {
            Text("Sound")
        } footer: {
            Text("Without crossfade, songs follow each other without a pause. Songs of one album are never crossfaded.")
        }
    }
}
