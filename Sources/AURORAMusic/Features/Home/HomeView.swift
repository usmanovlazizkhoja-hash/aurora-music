import SwiftData
import SwiftUI

struct HomeView: View {
    /// Opens the online search.
    let onSearch: (SearchWay) -> Void

    @Environment(PlayerController.self) private var player
    @Environment(\.libraryStore) private var libraryStore
    @Environment(ProAccess.self) private var pro
    @State private var isProPresented = false
    @State private var isScrolled = false
    @Query(sort: \Track.dateAdded, order: .reverse) private var tracks: [Track]

    private var recentlyPlayed: [Track] {
        tracks
            .filter { $0.lastPlayedAt != nil }
            .sorted { ($0.lastPlayedAt ?? .distantPast) > ($1.lastPlayedAt ?? .distantPast) }
            .prefixArray(12)
    }

    private var mostPlayed: [Track] {
        tracks
            .filter { $0.playCount > 1 }
            .sorted { $0.playCount > $1.playCount }
            .prefixArray(12)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    header
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Find a song").font(.title2.bold())
                        SearchWays(onSound: { onSearch(.sound) }, onName: { onSearch(.name) })
                            .padding(.horizontal, -20)
                    }
                    if tracks.isEmpty {
                        ContentUnavailableView(
                            "Your library is waiting",
                            systemImage: "music.note",
                            description: Text("Find music in the Online tab or import your own files in the Library tab.")
                        )
                        .frame(minHeight: 300)
                    } else {
                        HStack(spacing: 12) {
                            quickAction("Shuffle all", symbol: "shuffle", tracks: tracks.shuffled())
                            quickAction("Favorites", symbol: "heart.fill", tracks: tracks.filter(\.isFavorite))
                        }
                        shelf("Downloaded", tracks.filter { $0.onlineID != nil }.prefixArray(12))
                        shelf("Recently played", recentlyPlayed)
                        shelf("On repeat", mostPlayed)
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Recently added").font(.title2.bold())
                            ForEach(tracks.prefixArray(8)) { track in
                                TrackRow(track: track, playbackQueue: tracks)
                            }
                        }
                    }
                }
                .padding(20)
                .background {
                    GeometryReader { proxy in
                        Color.clear.onChange(of: proxy.frame(in: .named("home")).minY < -12, initial: true) { _, isAway in
                            isScrolled = isAway
                        }
                    }
                }
            }
            .playerBarSpace()
            .coordinateSpace(.named("home"))
            // Keeps the clock readable when the page moves under it.
            .overlay(alignment: .top) {
                Color.clear
                    .frame(height: 0)
                    .background(.ultraThinMaterial, ignoresSafeAreaEdges: .top)
                    .opacity(isScrolled ? 1 : 0)
                    .animation(.easeOut(duration: 0.15), value: isScrolled)
            }
            .background(alignment: .top) {
                LinearGradient(
                    colors: [AuroraTheme.violet.opacity(0.35), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 320)
                .ignoresSafeArea()
            }
            .background(AuroraTheme.background)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $isProPresented) {
                NavigationStack {
                    ProView().toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Close") { isProPresented = false } }
                    }
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("AURORA")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .tracking(4)
                    .foregroundStyle(AuroraTheme.violet)
                Spacer()
                Button { isProPresented = true } label: {
                    Label {
                        if pro.isOn { Text("Pro is on") } else { Text("Turn on Pro") }
                    } icon: {
                        Image(systemName: pro.isOn ? "checkmark.seal.fill" : "sparkles")
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(ProBadge.gradient, in: .capsule)
                }
                .buttonStyle(.plain)
            }
            Text("Your music.\nYour sound.")
                .font(.system(size: 36, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        }
    }

    private func quickAction(_ title: LocalizedStringKey, symbol: String, tracks: [Track]) -> some View {
        Button {
            let items = tracks.map(libraryStore.playable)
            Task { await player.playQueue(items) }
        } label: {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 10)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(AuroraTheme.elevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(tracks.isEmpty)
        .opacity(tracks.isEmpty ? 0.45 : 1)
    }

    @ViewBuilder
    private func shelf(_ title: LocalizedStringKey, _ items: [Track]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.title2.bold())
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, track in
                            Button {
                                let queue = items.map(libraryStore.playable)
                                Task { await player.playQueue(queue, startingAt: index) }
                            } label: {
                                CoverTile(
                                    artworkURL: libraryStore.artworkURL(for: track),
                                    title: track.title,
                                    subtitle: track.displayArtist
                                )
                                .frame(width: 138)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollClipDisabled()
            }
        }
    }
}

private extension Array {
    func prefixArray(_ count: Int) -> [Element] { Array(prefix(count)) }
}
