import AVKit
import SwiftData
import SwiftUI

/// The full-screen player.
struct NowPlayingView: View {
    @Environment(PlayerController.self) private var player
    @Environment(\.dismiss) private var dismiss
    @Environment(AudioSettingsStore.self) private var audioSettings
    @State private var isQueuePresented = false
    @State private var isEqualizerPresented = false

    var body: some View {
        NavigationStack {
            ViewThatFits(in: .vertical) {
                content
                ScrollView { content }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { backdrop }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "chevron.down") }
                        .accessibilityLabel("Close player")
                }
                ToolbarItem(placement: .principal) {
                    Text(player.currentTrack?.album ?? "")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { isQueuePresented = true } label: { Image(systemName: "list.bullet") }
                        .accessibilityLabel("Queue")
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
        }
        .tint(.white)
        .sheet(isPresented: $isQueuePresented) {
            QueueView()
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $isEqualizerPresented) {
            NavigationStack {
                EqualizerView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { isEqualizerPresented = false }
                        }
                    }
            }
            .tint(AuroraTheme.violet)
            .playbackErrorAlert()
        }
        .playbackErrorAlert(isActive: !isQueuePresented && !isEqualizerPresented)
        .onChange(of: player.currentTrack == nil) { _, isEmpty in
            if isEmpty { dismiss() }
        }
    }

    private var content: some View {
        VStack(spacing: 26) {
            ArtworkView(url: player.currentTrack?.artworkURL, cornerRadius: 20, placeholderSymbol: "waveform")
                // The cover gives up height first, so the controls stay visible on small screens.
                .frame(minHeight: 120, idealHeight: 120, maxHeight: 420)
                .shadow(color: .black.opacity(0.45), radius: 24, y: 14)
                .scaleEffect(player.isPlaying ? 1 : 0.9)
                .animation(.spring(duration: 0.45), value: player.isPlaying)

            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(player.currentTrack?.title ?? String(localized: "Nothing playing"))
                        .font(.title2.bold())
                        .lineLimit(1)
                    Text(player.status == .loading ? String(localized: "Loading…") : player.currentTrack?.artist ?? "")
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
                .foregroundStyle(.white)
                Spacer(minLength: 0)
                if let id = player.currentTrack?.id {
                    FavoriteButton(trackID: id).id(id)
                }
            }

            PlaybackScrubber()
            transport
            options
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 16)
        .frame(maxWidth: 560)
    }

    private var transport: some View {
        HStack {
            Button { player.toggleShuffle() } label: {
                Image(systemName: "shuffle")
                    .foregroundStyle(player.shuffleEnabled ? AuroraTheme.violet : .white.opacity(0.7))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(player.shuffleEnabled ? "Disable shuffle" : "Enable shuffle")
            Spacer()
            Button { Task { await player.previous() } } label: {
                Image(systemName: "backward.fill").font(.title).frame(width: 52, height: 52)
            }
            .accessibilityLabel("Previous track")
            Spacer()
            Button { Task { await player.togglePlayPause() } } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.black)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 74, height: 74)
                    .background(.white, in: Circle())
            }
            .disabled(player.status == .loading)
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            Spacer()
            Button { Task { await player.next() } } label: {
                Image(systemName: "forward.fill").font(.title).frame(width: 52, height: 52)
            }
            .accessibilityLabel("Next track")
            Spacer()
            Button { player.cycleRepeatMode() } label: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                    .foregroundStyle(player.repeatMode == .off ? .white.opacity(0.7) : AuroraTheme.violet)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(repeatLabel)
        }
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: player.isPlaying)
    }

    private var repeatLabel: LocalizedStringKey {
        switch player.repeatMode {
        case .off: "Repeat: off"
        case .all: "Repeat: all"
        case .one: "Repeat: one track"
        }
    }

    private var options: some View {
        HStack {
            SpeedMenu()
            Spacer()
            Button { isEqualizerPresented = true } label: {
                Image(systemName: "slider.vertical.3")
                    .foregroundStyle(
                        audioSettings.settings.isEqualizerEnabled ? AuroraTheme.violet : .white.opacity(0.8)
                    )
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Equalizer")
            Spacer()
            RoutePickerButton()
                .frame(width: 44, height: 44)
                .accessibilityLabel("AirPlay and output devices")
            Spacer()
            SleepTimerMenu()
        }
        .foregroundStyle(.white.opacity(0.8))
    }

    /// The cover, enlarged and blurred, colours the whole screen.
    private var backdrop: some View {
        AuroraTheme.background
            .overlay {
                ArtworkView(url: player.currentTrack?.artworkURL, cornerRadius: 0, placeholderSymbol: nil)
                    .scaleEffect(2.4)
                    .blur(radius: 70)
                    .opacity(0.55)
            }
            .overlay(Color.black.opacity(0.3))
            .clipped()
            .ignoresSafeArea()
    }
}

private struct PlaybackScrubber: View {
    @Environment(PlayerController.self) private var player
    /// Position shown while the user drags the slider; `nil` when not scrubbing.
    @State private var scrubPosition: TimeInterval?
    @State private var isScrubbing = false

    private var position: TimeInterval { scrubPosition ?? player.currentTime }

    var body: some View {
        VStack(spacing: 4) {
            Slider(
                value: Binding(
                    get: { position },
                    set: { newValue in
                        if isScrubbing {
                            scrubPosition = newValue
                        } else {
                            // Adjustments without a drag (e.g. VoiceOver) seek immediately.
                            player.seek(to: newValue)
                        }
                    }
                ),
                in: 0...max(player.duration, 0.01),
                onEditingChanged: { editing in
                    isScrubbing = editing
                    if !editing, let target = scrubPosition {
                        player.seek(to: target)
                        scrubPosition = nil
                    }
                }
            )
            .tint(.white)
            .disabled(player.duration <= 0 || player.status == .loading)
            .accessibilityLabel("Playback position")
            .accessibilityValue(PlaybackTimeFormatter.string(from: position))

            HStack {
                Text(PlaybackTimeFormatter.string(from: position))
                Spacer()
                Text("-" + PlaybackTimeFormatter.string(from: max(player.duration - position, 0)))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white.opacity(0.7))
        }
    }
}

private struct FavoriteButton: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var matches: [Track]

    init(trackID: UUID) {
        _matches = Query(filter: #Predicate<Track> { $0.id == trackID })
    }

    var body: some View {
        if let track = matches.first {
            Button { track.toggleFavorite(in: modelContext) } label: {
                Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                    .font(.title2)
                    .foregroundStyle(track.isFavorite ? AuroraTheme.violet : .white)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.selection, trigger: track.isFavorite)
            .accessibilityLabel(track.isFavorite ? "Remove from favorites" : "Add to favorites")
        }
    }
}

struct SpeedMenu: View {
    @Environment(PlayerController.self) private var player

    var body: some View {
        Menu {
            Picker("Speed", selection: Binding(get: { player.speed }, set: { player.setSpeed($0) })) {
                ForEach(PlayerController.availableSpeeds, id: \.self) { speed in
                    Text(Self.title(for: speed)).tag(speed)
                }
            }
        } label: {
            Text(Self.title(for: player.speed))
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("Playback speed")
        .accessibilityValue(Self.title(for: player.speed))
    }

    private static func title(for speed: Float) -> String {
        "\(speed.formatted(.number.precision(.fractionLength(0...2))))×"
    }
}

struct SleepTimerMenu: View {
    @Environment(PlayerController.self) private var player

    private var isActive: Bool { player.sleepTimerEnd != nil || player.sleepsAtEndOfTrack }

    var body: some View {
        Menu {
            if isActive {
                Button("Turn Off Timer", systemImage: "xmark") { player.cancelSleepTimer() }
                Divider()
            }
            ForEach([15, 30, 45, 60], id: \.self) { minutes in
                Button("\(minutes) minutes") { player.startSleepTimer(minutes: minutes) }
            }
            Button("End of track") { player.sleepAtEndOfTrack() }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isActive ? "moon.zzz.fill" : "moon.zzz")
                if let end = player.sleepTimerEnd {
                    Text(end, style: .timer).font(.caption.monospacedDigit())
                } else if player.sleepsAtEndOfTrack {
                    Text("Track end").font(.caption)
                }
            }
            .foregroundStyle(isActive ? AuroraTheme.violet : .white.opacity(0.8))
            .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel(isActive ? "Sleep timer, on" : "Sleep timer")
    }
}

/// The system's button for choosing AirPlay, Bluetooth and other outputs.
private struct RoutePickerButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = UIColor(AuroraTheme.violet)
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
