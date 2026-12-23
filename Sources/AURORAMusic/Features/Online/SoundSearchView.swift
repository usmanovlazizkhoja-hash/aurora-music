import SwiftUI

/// Finds a song that is playing nearby.
struct SoundSearchView: View {
    @Environment(SongRecognition.self) private var recognition
    @Environment(OnlinePlayer.self) private var onlinePlayer
    @Environment(PlayerController.self) private var player
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var key = ""
    /// Why the entered key could not be used.
    @State private var keyProblem: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    if !recognition.needsKey { listenButton }
                    if let message {
                        Text(message).foregroundStyle(.orange).multilineTextAlignment(.center)
                    }
                    if case let .failed(reason) = recognition.outcome, !reason.isEmpty {
                        Text(verbatim: reason).font(.footnote).foregroundStyle(AuroraTheme.secondaryText)
                    }
                    if recognition.outcome == .microphoneDenied, let url = URL(string: UIApplication.openSettingsURLString) {
                        Button("Open iPhone settings") { openURL(url) }.buttonStyle(.bordered)
                    }
                    if recognition.needsKey { setup }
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
                if recognition.hasKey {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Change key") { recognition.forgetKey() }.disabled(recognition.isListening)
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
        case .failed: "The AudD service did not answer the question. Try again later."
        case .keyRejected: "AudD does not know this key. Copy it again and paste it here."
        case .limitReached: "The searches in your AudD account are used up, or the free trial has ended."
        case .trialUsedUp: "The 10 free searches of today are used up. Try again tomorrow, or tap Change key and use your own key."
        case .trialRefused: "AudD does not answer without a key any more. Use your own key."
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
            if recognition.isTrial {
                Text("Trial without a key: up to 10 searches a day.")
                    .font(.footnote)
                    .foregroundStyle(AuroraTheme.secondaryText)
                    .multilineTextAlignment(.center)
            }
            if recognition.hasKey {
                Text("For each search, AudD receives a recording of 8 seconds from the microphone.")
                    .font(.footnote)
                    .foregroundStyle(AuroraTheme.secondaryText)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("AudD will search by sound").font(.title3.bold())
            Text("Apple does not let this copy of AURORA use Shazam, because it is installed with a free Apple ID. The AudD service will recognize songs instead.")
                .foregroundStyle(AuroraTheme.secondaryText)
            Button(action: startTrial) {
                Text("Try without a key").frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.borderedProminent)
            Text("Up to 10 searches a day, no sign-up. For each search, AudD receives a recording of 8 seconds from the microphone.")
                .font(.footnote)
                .foregroundStyle(AuroraTheme.secondaryText)
            Divider()
            Text("For more searches, use your own key").font(.headline)
            step(1, "Tap Open AudD and sign up. The first 300 searches within 14 days are free, no bank card is needed.")
            step(2, "Copy your key there. It is called API token.")
            step(3, "Return to AURORA, tap Paste, then Save and listen.")
            Button {
                if let url = URL(string: "https://dashboard.audd.io/signup") { openURL(url) }
            } label: {
                Text("Open AudD").frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.bordered)
            HStack(spacing: 10) {
                SecureField("Key", text: $key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(AuroraTheme.elevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                PasteButton(payloadType: String.self) { texts in
                    guard let text = texts.first else { return }
                    Task { @MainActor in key = text.trimmingCharacters(in: .whitespacesAndNewlines) }
                }
                .labelStyle(.iconOnly)
            }
            if let keyProblem { Text(keyProblem).font(.footnote).foregroundStyle(.orange) }
            Button(action: saveKey) {
                Text("Save and listen").frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.bordered)
            .disabled(key.isEmpty)
            Text("The key stays in the protected storage of this iPhone.")
                .font(.footnote)
                .foregroundStyle(AuroraTheme.secondaryText)
            Button("Try Shazam again", action: listen)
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

    private func startTrial() {
        do {
            try recognition.startTrial()
            keyProblem = nil
            listen()
        } catch {
            keyProblem = error.localizedDescription
        }
    }

    private func saveKey() {
        do {
            guard try recognition.useKey(key) else {
                keyProblem = String(localized: "This does not look like a key. Copy only the key, without other words.")
                return
            }
            key = ""
            keyProblem = nil
            listen()
        } catch {
            keyProblem = error.localizedDescription
        }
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
        silencePlayers()
        Task { await recognition.listen() }
    }

    /// Otherwise the microphone would hear AURORA itself.
    private func silencePlayers() {
        onlinePlayer.pause()
        player.pause()
    }
}
