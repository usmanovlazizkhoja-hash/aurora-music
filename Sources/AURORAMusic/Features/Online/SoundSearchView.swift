import SwiftUI

/// Finds a song that is playing nearby, through the Shortcuts app.
struct SoundSearchView: View {
    @Environment(SongRecognition.self) private var recognition
    @Environment(OnlinePlayer.self) private var onlinePlayer
    @Environment(PlayerController.self) private var player
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage("aurora.recognition.is-set-up") private var isSetUp = false
    @State private var showsSetup = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    listenButton
                    if let message { Text(message).foregroundStyle(.orange).multilineTextAlignment(.center) }
                    if !isSetUp || showsSetup { setup }
                    otherWay
                    if !recognition.history.isEmpty { history }
                }
                .padding(20)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .background(AuroraTheme.background)
            .navigationTitle("What is playing?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                if isSetUp {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { showsSetup.toggle() } label: { Image(systemName: "questionmark.circle") }
                            .accessibilityLabel("How to set up")
                    }
                }
            }
        }
        .onDisappear {
            if recognition.outcome != nil { recognition.outcome = nil }
        }
    }

    private var message: LocalizedStringKey? {
        switch recognition.outcome {
        case .nothing: "The song was not recognized. Hold the iPhone closer to the sound and try again."
        case .failed: "Shortcuts could not listen. Check that the shortcut is named exactly Aurora."
        case .found, nil: nil
        }
    }

    private var listenButton: some View {
        VStack(spacing: 14) {
            Button(action: listen) {
                Image(systemName: "waveform")
                    .font(.system(size: 56, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 150, height: 150)
                    .background(
                        LinearGradient(colors: [AuroraTheme.violet, AuroraTheme.blue], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: Circle()
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Listen")
            Text("Tap and hold the iPhone near the music")
                .font(.headline)
                .multilineTextAlignment(.center)
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Set up once").font(.title3.bold())
            step(1, "Open the Shortcuts app and tap +.")
            step(2, "Tap Search Actions, type Shazam and choose Recognize Music.")
            step(3, "Tap the name at the top, choose Rename and type Aurora.")
            step(4, "Come back here and tap the round button. Allow the microphone when asked.")
            HStack {
                Button("Open Shortcuts") {
                    if let url = URL(string: "shortcuts://create-shortcut") { openURL(url) }
                }
                .buttonStyle(.borderedProminent)
                Button("Done, it works") { isSetUp = true; showsSetup = false }.buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(AuroraTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: "\(number)").font(.headline).foregroundStyle(AuroraTheme.violet)
            Text(text)
        }
    }

    private var otherWay: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Or paste a name").font(.headline)
            Text("If you found a song with Shazam, copy its name or link and paste it here.")
                .font(.subheadline)
                .foregroundStyle(AuroraTheme.secondaryText)
            PasteButton(payloadType: String.self) { texts in
                guard let text = texts.first else { return }
                Task { @MainActor in recognition.accept(text) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Found earlier").font(.headline)
                Spacer()
                Button("Clear") { recognition.clearHistory() }.font(.subheadline)
            }
            ForEach(recognition.history, id: \.self) { song in
                Button { recognition.accept(song) } label: {
                    Label(song, systemImage: "magnifyingglass")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func listen() {
        guard let url = SongRecognition.requestURL else { return }
        // Otherwise Shazam would hear AURORA itself.
        onlinePlayer.pause()
        player.pause()
        recognition.outcome = nil
        openURL(url) { accepted in
            if !accepted { recognition.outcome = .failed("") }
        }
    }
}
