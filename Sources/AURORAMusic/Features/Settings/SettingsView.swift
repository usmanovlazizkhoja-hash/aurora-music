import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(\.libraryStore) private var libraryStore
    @Query private var tracks: [Track]
    @State private var storageUsed: Int64?

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Playback") {
                    LabeledContent("Speed") { SpeedMenu() }
                    LabeledContent("Sleep timer") { SleepTimerMenu() }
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
                    Text("Your music stays on this device. AURORA has no account and collects no data.")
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
}
