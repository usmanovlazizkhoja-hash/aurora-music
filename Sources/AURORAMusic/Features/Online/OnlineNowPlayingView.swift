import SwiftUI

/// The full-screen player for music from the internet. It looks and works like the player of
/// the library.
struct OnlineNowPlayingView: View {
    @Environment(OnlinePlayer.self) private var player
    @Environment(AudioSettingsStore.self) private var audioSettings
    @Environment(\.dismiss) private var dismiss
    @State private var scrubPosition: TimeInterval?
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
                    Text(player.current?.album ?? player.current?.source.name ?? "")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                if player.queue.count > 1 {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { isQueuePresented = true } label: { Image(systemName: "list.bullet") }
                            .accessibilityLabel("Queue")
                    }
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
        }
        .tint(.white)
        .sheet(isPresented: $isQueuePresented) {
            OnlineQueueView().presentationDetents([.medium, .large])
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
        }
        .onChange(of: player.current == nil) { _, isEmpty in
            if isEmpty { dismiss() }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let track = player.current {
            VStack(spacing: 22) {
                RemoteArtworkView(url: track.artworkURL, cornerRadius: 20, placeholderSymbol: track.isLive ? "radio" : "waveform")
                    // The cover gives up height first, so the controls stay visible on small screens.
                    .aspectRatio(1, contentMode: .fit)
                    .frame(minHeight: 120, idealHeight: 120, maxHeight: 420)
                    .shadow(color: .black.opacity(0.45), radius: 24, y: 14)
                    .scaleEffect(player.isActive ? 1 : 0.9)
                    .animation(.spring(duration: 0.45), value: player.isActive)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.title).font(.title2.bold()).lineLimit(1)
                        Text(player.announcement ?? track.artist)
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if track.isLive { StationFavoriteButton(station: track) }
                }
                if !track.isLive { DownloadBar(tracks: [track]) }
                if player.status == .failed {
                    Text("Could not play this. Check the internet connection and press play again.")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                }
                if track.isLive {
                    Label("Live", systemImage: "dot.radiowaves.left.and.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AuroraTheme.violet)
                } else {
                    scrubber
                }
                transport(for: track)
                options
                if track.isExcerpt { WholeSongButton(song: "\(track.artist) \(track.title)") }
                if track.isExcerpt, let link = track.pageURL {
                    ExcerptCredit(link: link)
                } else {
                    SourceCredit(track: track).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 28)
            .padding(.vertical, 16)
            .frame(maxWidth: 560)
        }
    }

    private var scrubber: some View {
        let position = scrubPosition ?? player.currentTime
        return VStack(spacing: 4) {
            Slider(
                value: Binding(get: { position }, set: { scrubPosition = $0 }),
                in: 0...max(player.duration, 0.01),
                onEditingChanged: { editing in
                    if !editing, let target = scrubPosition {
                        player.seek(to: target)
                        scrubPosition = nil
                    }
                }
            )
            .disabled(player.duration <= 0)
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

    private func transport(for track: OnlineTrack) -> some View {
        // Stations and excerpts have no order to shuffle or repeat.
        let hasOrder = !track.isLive && !track.isExcerpt
        return HStack {
            Button { player.toggleShuffle() } label: {
                Image(systemName: "shuffle")
                    .foregroundStyle(player.isShuffled ? AuroraTheme.violet : .white.opacity(0.7))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(player.isShuffled ? "Disable shuffle" : "Enable shuffle")
            .opacity(hasOrder ? 1 : 0)
            .disabled(!hasOrder)
            Spacer()
            Button { player.previous() } label: {
                Image(systemName: "backward.fill").font(.title).frame(width: 52, height: 52)
            }
            .accessibilityLabel("Previous track")
            Spacer()
            Button { player.toggle() } label: {
                Group {
                    if player.status == .buffering {
                        ProgressView().tint(.black)
                    } else {
                        Image(systemName: player.isActive ? "pause.fill" : "play.fill").font(.system(size: 30))
                    }
                }
                .foregroundStyle(.black)
                .frame(width: 74, height: 74)
                .background(.white, in: Circle())
            }
            .accessibilityLabel(player.isActive ? "Pause" : "Play")
            Spacer()
            Button { player.next() } label: {
                Image(systemName: "forward.fill").font(.title).frame(width: 52, height: 52)
            }
            .disabled(!player.canGoForward)
            .opacity(player.canGoForward ? 1 : 0.4)
            .accessibilityLabel("Next track")
            Spacer()
            Button { player.cycleRepeatMode() } label: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                    .foregroundStyle(player.repeatMode == .off ? .white.opacity(0.7) : AuroraTheme.violet)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(repeatLabel)
            .opacity(hasOrder ? 1 : 0)
            .disabled(!hasOrder)
        }
        .buttonStyle(.plain)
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
            Button { isEqualizerPresented = true } label: {
                Image(systemName: "slider.vertical.3")
                    .foregroundStyle(audioSettings.settings.isEqualizerEnabled ? AuroraTheme.violet : .white.opacity(0.8))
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
                RemoteArtworkView(url: player.current?.artworkURL, cornerRadius: 0, placeholderSymbol: nil)
                    .scaleEffect(2.4)
                    .blur(radius: 70)
                    .opacity(0.55)
            }
            .overlay(Color.black.opacity(0.3))
            .clipped()
            .ignoresSafeArea()
    }
}

/// What plays next: a tap jumps to a song.
private struct OnlineQueueView: View {
    @Environment(OnlinePlayer.self) private var player
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List(Array(player.queue.enumerated()), id: \.element.id) { index, track in
                    Button { player.jump(to: index) } label: {
                        HStack(spacing: 12) {
                            RemoteArtworkView(url: track.artworkURL, cornerRadius: 8).frame(width: 42, height: 42)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(track.id == player.current?.id ? AuroraTheme.violet : .white)
                                Text(track.artist).font(.caption).foregroundStyle(AuroraTheme.secondaryText)
                            }
                            .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .onAppear { if let id = player.current?.id { proxy.scrollTo(id, anchor: .top) } }
            }
            .background(AuroraTheme.background)
            .navigationTitle("Queue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(AuroraTheme.violet)
    }
}
