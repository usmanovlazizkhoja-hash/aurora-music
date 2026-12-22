import SwiftUI

/// Finds a song that is playing nearby.
struct SoundSearchView: View {
    @Environment(SongRecognition.self) private var recognition
    @Environment(OnlinePlayer.self) private var onlinePlayer
    @Environment(PlayerController.self) private var player
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    /// Shortcuts is used only when AURORA may not listen itself and the shortcut exists.
    private var usesShortcut: Bool { recognition.refusal != nil && recognition.hasShortcut }
    private var needsSetup: Bool { recognition.refusal != nil && !recognition.hasShortcut }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    if !needsSetup { listenButton }
                    if let message {
                        Text(message).foregroundStyle(.orange).multilineTextAlignment(.center)
                    }
                    if case let .failed(reason) = recognition.outcome, !reason.isEmpty {
                        Text("Shortcuts says: \(reason)").font(.footnote).foregroundStyle(AuroraTheme.secondaryText)
                    }
                    if recognition.outcome == .microphoneDenied, let url = URL(string: UIApplication.openSettingsURLString) {
                        Button("Open iPhone settings") { openURL(url) }.buttonStyle(.bordered)
                    }
                    if needsSetup { setup }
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
                if usesShortcut {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { recognition.hasShortcut = false } label: { Image(systemName: "questionmark.circle") }
                            .accessibilityLabel("How to set up")
                    }
                }
            }
        }
        .onDisappear {
            recognition.stopListening()
            if recognition.outcome != nil { recognition.outcome = nil }
        }
    }

    private var message: LocalizedStringKey? {
        switch recognition.outcome {
        case .nothing: "The song was not recognized. Hold the iPhone closer to the sound and try again."
        case .failed: "Shortcuts could not run the Aurora shortcut. Most often it does not exist yet or has another name. Go through the steps below."
        case .microphoneDenied: "AURORA may not use the microphone. Allow it in the iPhone settings."
        case .microphoneBusy: "The microphone is busy. End the call or the recording and try again."
        case .noConnection: "There is no internet connection."
        case .found, nil: nil
        }
    }

    private var listenButton: some View {
        VStack(spacing: 14) {
            Button(action: recognition.isListening ? recognition.stopListening : listen) {
                Image(systemName: "waveform")
                    .font(.system(size: 56, weight: .semibold))
                    .symbolEffect(.variableColor.iterative, isActive: recognition.isListening)
                    .foregroundStyle(.white)
                    .frame(width: 150, height: 150)
                    .background(
                        LinearGradient(colors: [AuroraTheme.violet, AuroraTheme.blue], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: Circle()
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(recognition.isListening ? "Stop listening" : "Listen")
            Text(recognition.isListening ? "Listening… Tap to stop" : "Tap and hold the iPhone near the music")
                .font(.headline)
                .multilineTextAlignment(.center)
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("One small setup is needed").font(.title3.bold())
            Text("Apple does not let this copy of AURORA listen by itself, because it is installed with a free Apple ID. The Shortcuts app on your iPhone will listen for it. Make a shortcut once:")
                .foregroundStyle(AuroraTheme.secondaryText)
            step(1, "Tap Open Shortcuts below. An empty shortcut opens.")
            step(2, "Tap Search Actions, type Recognize Music and tap the action that appears.")
            step(3, "Tap the name at the top, choose Rename, type Aurora and tap Done.")
            step(4, "Return to AURORA and tap I made it, listen.")
            Button {
                if let url = URL(string: "shortcuts://create-shortcut") { openURL(url) }
            } label: {
                Text("Open Shortcuts").frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.bordered)
            Button {
                recognition.hasShortcut = true
                listen()
            } label: {
                Text("I made it, listen").frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.borderedProminent)
            Button("Try without Shortcuts again") { listenHere() }
                .font(.footnote)
                .disabled(recognition.isListening)
            if let refusal = recognition.refusal {
                Text("Apple says: \(refusal)").font(.caption2).foregroundStyle(AuroraTheme.secondaryText)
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
        guard usesShortcut else { listenHere(); return }
        guard let url = SongRecognition.requestURL else { return }
        silencePlayers()
        recognition.outcome = nil
        openURL(url) { accepted in
            guard !accepted else { return }
            recognition.hasShortcut = false
            recognition.outcome = .failed("")
        }
    }

    private func listenHere() {
        silencePlayers()
        Task { await recognition.listen() }
    }

    /// Otherwise Shazam would hear AURORA itself.
    private func silencePlayers() {
        onlinePlayer.pause()
        player.pause()
    }
}
