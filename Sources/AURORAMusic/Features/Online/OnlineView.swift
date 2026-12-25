import SwiftData
import SwiftUI

/// Music and radio from the internet, and the search by sound.
struct OnlineView: View {
    /// Set by other screens to begin a search here; cleared once it has begun.
    @Binding var requestedSearch: SearchWay?

    private enum Section: Hashable { case music, radio }

    @Environment(OnlineBrowser.self) private var browser
    @Environment(SongRecognition.self) private var recognition
    @Environment(DownloadManager.self) private var downloads
    @Environment(ProAccess.self) private var pro
    @State private var section = Section.music
    @State private var searchText = ""
    /// The song recognized last by its sound.
    @State private var heardSong: String?
    @State private var country = OnlineBrowser.homeCountry()
    @State private var hasChosenCountry = false
    @State private var genre: MusicGenre?
    @State private var isSoundSearchPresented = false
    @State private var isSearchFieldActive = false

    /// Restarts loading when it changes; `retry` repeats a failed request.
    private struct Request: Equatable {
        let section: Section
        let text: String
        let countries: [String]
        let genre: MusicGenre?
        let retry: Int
    }

    @State private var retry = 0
    @State private var handledRetry = 0

    /// The own country is only a suggestion: a search by name covers all available countries
    /// until the user has chosen one.
    private var radioCountry: Binding<String?> {
        Binding(
            get: { hasChosenCountry || searchText.isEmpty ? country : nil },
            set: { country = $0; hasChosenCountry = true }
        )
    }

    private var radioCountries: [String] {
        OnlineBrowser.radioCountries(chosen: radioCountry.wrappedValue, isPro: pro.isOn)
    }

    private var request: Request {
        Request(section: section, text: searchText, countries: radioCountries, genre: genre, retry: retry)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                SearchWays(
                    onSound: { isSoundSearchPresented = true },
                    onName: { section = .music; isSearchFieldActive = true }
                )
                Picker("Show", selection: $section) {
                    Text("Music").tag(Section.music)
                    Text("Radio").tag(Section.radio)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                switch section {
                case .music: OnlineMusicList(searchText: searchText, heardSong: heardSong, genre: $genre) { retry += 1 }
                case .radio: RadioList(country: radioCountry, isSearching: !searchText.isEmpty) { retry += 1 }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AuroraTheme.background)
            .navigationTitle("Online")
            .navigationDestination(for: OnlineAlbum.self) { OnlineAlbumView(album: $0) }
            .navigationDestination(for: MusicCollection.self) { CollectionView(collection: $0) }
            .searchable(
                text: $searchText,
                isPresented: $isSearchFieldActive,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: section == .music ? "Song or artist" : "Radio stations"
            )
            .autocorrectionDisabled()
        }
        .onAppear { downloads.refresh() }
        .task(id: request) { await load() }
        .sheet(isPresented: $isSoundSearchPresented) { SoundSearchView() }
        .onChange(of: requestedSearch, initial: true) { _, way in
            guard let way else { return }
            requestedSearch = nil
            switch way {
            case .sound: isSoundSearchPresented = true
            case .name: section = .music; isSearchFieldActive = true
            }
        }
        .onChange(of: recognition.outcome, initial: true) { _, outcome in
            switch outcome {
            case let .found(song):
                section = .music
                heardSong = song
                searchText = song
                isSoundSearchPresented = false
                recognition.outcome = nil
            case .nothing, .failed, .keyRejected, .limitReached, .trialUsedUp, .trialRefused,
                 .microphoneDenied, .microphoneBusy, .noConnection:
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
        if !searchText.isEmpty && searchText != heardSong && !force {
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
        }
        switch section {
        case .music:
            async let chart: Void = loadChart(force: force)
            await browser.loadMusic(matching: searchText, genre: genre, force: force)
            await chart
        case .radio: await browser.loadStations(named: OnlineBrowser.query(searchText), countries: radioCountries, force: force)
        }
    }
}

private extension OnlineView {
    func loadChart(force: Bool) async {
        if searchText.isEmpty { await browser.loadChart(of: nil, force: force) }
    }
}

enum SearchWay: Hashable { case sound, name }

/// The two ways to find a song, side by side. Both lead to the same results.
struct SearchWays: View {
    let onSound: () -> Void
    let onName: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            button("By sound", symbol: "waveform", action: onSound)
                .background(
                    LinearGradient(colors: [AuroraTheme.violet, AuroraTheme.blue], startPoint: .leading, endPoint: .trailing),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .accessibilityLabel("Find a song by its sound")
            button("By name", symbol: "magnifyingglass", action: onName)
                .background(AuroraTheme.elevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityLabel("Find a song by its name")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

    private func button(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 56)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct OnlineMusicList: View {
    @Environment(OnlineBrowser.self) private var browser
    @Environment(SongRecognition.self) private var recognition
    @Query(sort: \Track.title) private var library: [Track]
    let searchText: String
    let heardSong: String?
    @Binding var genre: MusicGenre?
    let onRetry: () -> Void

    private var isSearching: Bool { !searchText.isEmpty }
    private var isHeard: Bool { isSearching && searchText == heardSong }

    /// Shown instead of suggestions when these cannot be loaded, for example without internet.
    private var savedSongs: [Track] {
        guard !isSearching, case .failed = browser.songs else { return [] }
        return library.filter { $0.onlineID != nil }
    }

    @State private var showsAllSongs = false
    private static let shortList = 10

    private var songs: OnlineBrowser.Content<OnlineTrack> {
        guard isSearching, case let .loaded(songs) = browser.songs else { return browser.songs }
        return .loaded(OnlineBrowser.matchesFirst(for: searchText, in: songs))
    }

    private var libraryMatches: [Track] {
        Array(library.filter {
            OnlineBrowser.contains(query: searchText, in: "\($0.displayArtist) \($0.title)")
        }.prefix(5))
    }

    var body: some View {
        List {
            if isHeard {
                HeardSongCard(
                    name: HeardSongName(searchText),
                    catalog: browser.famousSongs.items,
                    songPage: recognition.links[searchText]
                )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            if isSearching {
                let owned = libraryMatches
                if !owned.isEmpty {
                    Section {
                        ForEach(owned) { TrackRow(track: $0, playbackQueue: owned) }
                            .listRowBackground(Color.clear)
                    } header: {
                        SectionTitle("In your library")
                    }
                }
            }
            if !savedSongs.isEmpty {
                let saved = savedSongs
                Section {
                    ForEach(saved) { TrackRow(track: $0, playbackQueue: saved) }
                        .listRowBackground(Color.clear)
                } header: {
                    SectionTitle("Saved, play without internet")
                }
            }
            if !isSearching {
                Section {
                    CollectionShelf().listRowBackground(Color.clear).listRowSeparator(.hidden)
                } header: {
                    SectionTitle("AURORA playlists")
                }
                popularSongs
                ChoiceBar(
                    everything: "All music", values: MusicGenre.allCases, name: \.title, selection: $genre
                )
            }
            if isHeard && browser.songs == .loaded([]) {
                // Nothing to download: what can be heard comes first.
                famousSongs
            } else {
                downloadableSongs
            }
            // An empty result of a search is told once, for the songs.
            if !isSearching || browser.albums != .loaded([]) {
                Section {
                    ContentRows(content: browser.albums, onRetry: onRetry) { album, _ in
                        NavigationLink(value: album) { OnlineAlbumRow(album: album) }
                    }
                } header: {
                    SectionTitle("Albums to download")
                }
            }
            if isSearching ? browser.concerts != .loaded([]) : genre == nil {
                Section {
                    ContentRows(content: browser.concerts, onRetry: onRetry) { concert, _ in
                        NavigationLink(value: concert) { OnlineAlbumRow(album: concert) }
                    }
                    NoteRow("Whole concerts, recorded and shared with the artists' permission.")
                } header: {
                    SectionTitle("Live concerts to download")
                }
            }
            if isSearching ? browser.records != .loaded([]) : genre == nil {
                Section {
                    ContentRows(content: browser.records, onRetry: onRetry) { record, _ in
                        NavigationLink(value: record) { OnlineAlbumRow(album: record) }
                    }
                    NoteRow("Songs from old records, from the first years of recorded music.")
                } header: {
                    SectionTitle("Old records to download")
                }
            }
            if isSearching && !(isHeard && browser.songs == .loaded([])) { famousSongs }
            if browser.listening != .loaded([]) {
                Section {
                    ContentRows(content: browser.listening, onRetry: onRetry) { song, songs in
                        OnlineTrackRow(track: song, queue: songs)
                    }
                } header: {
                    SectionTitle("Only for listening")
                }
            }
        }
        .onChange(of: searchText) { showsAllSongs = false }
        .onChange(of: genre) { showsAllSongs = false }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .playerBarSpace()
        .scrollDismissesKeyboard(.immediately)
    }

    /// The first places of the world's list; the page behind it has all of them, and countries.
    private var popularSongs: some View {
        Section {
            ContentRows(content: browser.chart(of: nil).first(5), onRetry: onRetry) { song, songs in
                ChartRow(place: (songs.firstIndex(of: song) ?? 0) + 1, song: song)
            }
            NavigationLink { ChartView() } label: {
                Text("All popular songs and countries")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AuroraTheme.violet)
                    .frame(minHeight: 36)
            }
            .listRowBackground(Color.clear)
        } header: {
            SectionTitle("Popular in the world")
        }
    }

    private var famousSongs: some View {
        Section {
            ContentRows(content: browser.famousSongs, onRetry: onRetry) { song, _ in
                CatalogSongRow(song: song)
            }
            // The card of a recognized song already has these.
            if !isHeard {
                SearchElsewhereRow(text: OnlineBrowser.query(searchText))
                    .listRowBackground(Color.clear)
            }
            NoteRow("Tap a song to hear half a minute of it. Whole song opens YouTube here: choose a video there. YouTube may show ads, and these songs cannot be downloaded.")
        } header: {
            SectionTitle("Well-known songs")
        }
    }

    private var downloadableSongs: some View {
        let all = songs.items
        return Section {
            if !isSearching && all.count > 1 {
                DownloadBar(tracks: all).listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            ContentRows(content: showsAllSongs ? songs : songs.first(Self.shortList), onRetry: onRetry) { song, _ in
                OnlineTrackRow(track: song, queue: all)
            }
            if !showsAllSongs && all.count > Self.shortList {
                Button("Show all songs: \(all.count)") { showsAllSongs = true }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AuroraTheme.violet)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .listRowBackground(Color.clear)
            }
        } header: {
            SectionTitle("Download for free")
        }
    }
}

private extension OnlineBrowser.Content {
    func first(_ count: Int) -> Self {
        if case let .loaded(items) = self { .loaded(Array(items.prefix(count))) } else { self }
    }
}

private struct RadioList: View {
    @Environment(OnlineBrowser.self) private var browser
    @Environment(FavoriteStations.self) private var favorites
    @Environment(ProAccess.self) private var pro
    @Binding var country: String?
    let isSearching: Bool
    let onRetry: () -> Void

    /// What the user wanted to open when the page of Pro appeared.
    private struct LockedChoice: Identifiable {
        let country: String?
        var id: String { country ?? "" }
    }

    @State private var lockedChoice: LockedChoice?

    private func isLocked(_ country: String?) -> Bool {
        guard !pro.isOn else { return false }
        return country.map { !OnlineBrowser.freeCountries().contains($0) } ?? true
    }

    private var choice: Binding<String?> {
        Binding(
            get: { country },
            set: { if isLocked($0) { lockedChoice = LockedChoice(country: $0) } else { country = $0 } }
        )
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
                ChoiceBar(
                    everything: "Whole world",
                    values: OnlineBrowser.countries(),
                    name: { Locale.current.localizedString(forRegionCode: $0) ?? $0 },
                    isLocked: { isLocked($0) },
                    selection: choice
                )
                ContentRows(content: browser.stations, onRetry: onRetry) { station, stations in
                    OnlineTrackRow(track: station, queue: stations)
                }
                if !pro.isOn {
                    Button { lockedChoice = LockedChoice(country: nil) } label: {
                        LabeledContent { ProBadge() } label: {
                            Label("Radio of the whole world", systemImage: "globe")
                        }
                    }
                    .foregroundStyle(.white)
                    .listRowBackground(Color.clear)
                }
            } header: {
                SectionTitle(isSearching ? "Stations" : "Popular stations")
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .playerBarSpace()
        .scrollDismissesKeyboard(.immediately)
        .sheet(item: $lockedChoice) { locked in
            NavigationStack {
                ProView().toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Close") { lockedChoice = nil } }
                }
            }
            .onChange(of: pro.isOn) { _, isOn in
                guard isOn else { return }
                country = locked.country
                lockedChoice = nil
            }
        }
    }
}

/// A section footer would have a background of its own.
struct NoteRow: View {
    let text: LocalizedStringKey

    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(AuroraTheme.secondaryText)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

struct SectionTitle: View {
    let title: LocalizedStringKey

    init(_ title: LocalizedStringKey) { self.title = title }

    var body: some View {
        Text(title).font(.title3.bold()).foregroundStyle(.white).textCase(nil)
    }
}

/// The rows of one source, or its progress, its error or a note that nothing was found.
struct ContentRows<Item: Identifiable & Equatable & Sendable, Row: View>: View {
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
