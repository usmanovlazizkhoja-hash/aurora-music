import SwiftUI

/// Music and radio from the internet, and the search by sound.
struct OnlineView: View {
    private enum Section: Hashable { case music, radio }

    @Environment(OnlineBrowser.self) private var browser
    @Environment(SongRecognition.self) private var recognition
    @State private var section = Section.music
    @State private var searchText = ""
    @State private var country: String?
    @State private var isSoundSearchPresented = false

    /// Restarts loading when it changes; `retry` repeats a failed request.
    private struct Request: Equatable {
        let section: Section
        let text: String
        let country: String?
        let retry: Int
    }

    @State private var retry = 0
    @State private var handledRetry = 0

    private var request: Request {
        Request(section: section, text: searchText, country: country, retry: retry)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Show", selection: $section) {
                    Text("Music").tag(Section.music)
                    Text("Radio").tag(Section.radio)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                switch section {
                case .music: OnlineMusicList(isSearching: !searchText.isEmpty) { retry += 1 }
                case .radio: RadioList(country: $country, isSearching: !searchText.isEmpty) { retry += 1 }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AuroraTheme.background)
            .navigationTitle("Online")
            .navigationDestination(for: OnlineAlbum.self) { OnlineAlbumView(album: $0) }
            .searchable(
                text: $searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: section == .music ? "Songs and artists" : "Radio stations"
            )
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { isSoundSearchPresented = true } label: {
                        Image(systemName: "waveform.badge.magnifyingglass").font(.title3)
                    }
                    .accessibilityLabel("Find a song by its sound")
                }
            }
        }
        .task(id: request) { await load() }
        .sheet(isPresented: $isSoundSearchPresented) { SoundSearchView() }
        .onChange(of: recognition.outcome, initial: true) { _, outcome in
            switch outcome {
            case let .found(song):
                section = .music
                searchText = song
                isSoundSearchPresented = false
                recognition.outcome = nil
            case .nothing, .failed:
                // The sheet explains what went wrong.
                isSoundSearchPresented = true
            case nil:
                break
            }
        }
    }

    private func load() async {
        let force = retry != handledRetry
        handledRetry = retry
        // Wait until the user stops typing.
        if !searchText.isEmpty && !force {
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
        }
        switch section {
        case .music: await browser.loadMusic(matching: searchText, force: force)
        case .radio: await browser.loadStations(named: OnlineBrowser.query(searchText), country: country, force: force)
        }
    }
}

private struct OnlineMusicList: View {
    @Environment(OnlineBrowser.self) private var browser
    let isSearching: Bool
    let onRetry: () -> Void

    var body: some View {
        List {
            Section {
                ContentRows(content: browser.songs, onRetry: onRetry) { song, songs in
                    OnlineTrackRow(track: song, queue: songs)
                }
            } header: {
                SectionTitle(isSearching ? "Free songs" : "Popular this week")
            }
            if isSearching {
                Section {
                    ContentRows(content: browser.famousSongs, onRetry: onRetry) { song, _ in
                        CatalogSongRow(song: song)
                    }
                } header: {
                    SectionTitle("Well-known songs")
                } footer: {
                    Text("These songs open in services that have the right to play them.")
                }
            }
            Section {
                ContentRows(content: browser.albums, onRetry: onRetry) { album, _ in
                    NavigationLink(value: album) { OnlineAlbumRow(album: album) }
                }
            } header: {
                SectionTitle("Albums to keep")
            } footer: {
                Text("The arrow saves a song to your library. It is shown when the author allows it.")
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
    }
}

private struct RadioList: View {
    @Environment(OnlineBrowser.self) private var browser
    @Environment(FavoriteStations.self) private var favorites
    @Binding var country: String?
    let isSearching: Bool
    let onRetry: () -> Void

    private var countries: [String] {
        var codes = ["UZ", "RU", "KZ", "TR", "US"]
        if let own = Locale.current.region?.identifier, own.count == 2 {
            codes.removeAll { $0 == own }
            codes.insert(own, at: 0)
        }
        return codes
    }

    var body: some View {
        List {
            if !isSearching && !favorites.stations.isEmpty {
                Section {
                    ForEach(favorites.stations) { OnlineTrackRow(track: $0, queue: favorites.stations) }
                        .listRowBackground(Color.clear)
                } header: {
                    SectionTitle("Favorites")
                }
            }
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        countryButton(String(localized: "Whole world"), code: nil)
                        ForEach(countries, id: \.self) { code in
                            countryButton(Locale.current.localizedString(forRegionCode: code) ?? code, code: code)
                        }
                    }
                }
                .scrollClipDisabled()
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                ContentRows(content: browser.stations, onRetry: onRetry) { station, stations in
                    OnlineTrackRow(track: station, queue: stations)
                }
            } header: {
                SectionTitle(isSearching ? "Stations" : "Popular stations")
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
    }

    private func countryButton(_ name: String, code: String?) -> some View {
        Button(name) { country = code }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(country == code ? AuroraTheme.violet : AuroraTheme.elevated, in: Capsule())
            .buttonStyle(.plain)
            .accessibilityAddTraits(country == code ? .isSelected : [])
    }
}

private struct SectionTitle: View {
    let title: LocalizedStringKey

    init(_ title: LocalizedStringKey) { self.title = title }

    var body: some View {
        Text(title).font(.title3.bold()).foregroundStyle(.white).textCase(nil)
    }
}

/// The rows of one source, or its progress, its error or a note that nothing was found.
private struct ContentRows<Item: Identifiable & Equatable & Sendable, Row: View>: View {
    let content: OnlineBrowser.Content<Item>
    let onRetry: () -> Void
    @ViewBuilder let row: (Item, [Item]) -> Row

    var body: some View {
        Group {
            switch content {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, minHeight: 56)
            case let .failed(message):
                HStack {
                    Text(message).font(.subheadline).foregroundStyle(AuroraTheme.secondaryText)
                    Spacer()
                    Button("Try again", action: onRetry).buttonStyle(.bordered)
                }
            case let .loaded(items):
                if items.isEmpty {
                    Text("Nothing found").font(.subheadline).foregroundStyle(AuroraTheme.secondaryText)
                } else {
                    ForEach(items) { row($0, items) }
                }
            }
        }
        .listRowBackground(Color.clear)
    }
}
