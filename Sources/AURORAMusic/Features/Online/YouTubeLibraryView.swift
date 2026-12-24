import SwiftUI

/// Leads to the user's YouTube, or connects it.
struct YouTubeEntryRow: View {
    @Environment(YouTubeAccount.self) private var account

    var body: some View {
        if account.isConnected {
            NavigationLink { YouTubeLibraryView() } label: {
                caption("My YouTube", detail: "Liked songs and playlists")
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Button { Task { await account.connect() } } label: {
                    HStack {
                        caption("Connect YouTube", detail: "Your playlists will appear here")
                        Spacer(minLength: 0)
                        if account.isConnecting { ProgressView() }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(account.isConnecting)
                if let problem = account.problem {
                    Text(verbatim: problem).font(.footnote).foregroundStyle(AuroraTheme.secondaryText)
                }
            }
        }
    }

    private func caption(_ title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "play.rectangle.fill")
                .font(.title2)
                .foregroundStyle(AuroraTheme.violet)
                .frame(width: 48, height: 48)
                .background(AuroraTheme.elevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.body.weight(.semibold)).foregroundStyle(.white)
                Text(detail).font(.subheadline).foregroundStyle(AuroraTheme.secondaryText)
            }
        }
    }
}

/// The user's playlists on YouTube.
struct YouTubeLibraryView: View {
    @Environment(YouTubeAccount.self) private var account
    @State private var attempt = 0

    var body: some View {
        List {
            Group {
                row(for: .liked, symbol: "heart.fill")
                switch account.playlists {
                case .loading:
                    ProgressView().frame(maxWidth: .infinity, minHeight: 56)
                case let .failed(message):
                    HStack {
                        Text(verbatim: message).font(.subheadline).foregroundStyle(AuroraTheme.secondaryText)
                        Spacer()
                        if account.isConnected { Button("Try again") { attempt += 1 }.buttonStyle(.bordered) }
                    }
                case let .loaded(playlists):
                    ForEach(playlists) { row(for: $0, symbol: "music.note.list") }
                }
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(AuroraTheme.background)
        .navigationTitle("My YouTube")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) { await account.loadPlaylists() }
    }

    private func row(for playlist: YouTubePlaylist, symbol: String) -> some View {
        NavigationLink { YouTubePlaylistView(playlist: playlist) } label: {
            HStack(spacing: 12) {
                RemoteArtworkView(url: playlist.artworkURL, cornerRadius: 8, placeholderSymbol: symbol)
                    .frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: playlist.title).font(.body.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                    if let count = playlist.count {
                        Text("\(count) videos").font(.subheadline).foregroundStyle(AuroraTheme.secondaryText)
                    }
                }
            }
        }
    }
}

struct YouTubePlaylistView: View {
    let playlist: YouTubePlaylist
    @Environment(YouTubeAccount.self) private var account
    @State private var content: OnlineBrowser.Content<YouTubeVideo> = .loading
    @State private var queue: YouTubeQueue?
    @State private var attempt = 0

    var body: some View {
        List {
            Group {
                switch content {
                case .loading:
                    ProgressView().frame(maxWidth: .infinity, minHeight: 56)
                case let .failed(message):
                    HStack {
                        Text(verbatim: message).font(.subheadline).foregroundStyle(AuroraTheme.secondaryText)
                        Spacer()
                        if account.isConnected { Button("Try again") { attempt += 1 }.buttonStyle(.bordered) }
                    }
                case let .loaded(videos):
                    if videos.isEmpty {
                        Text("No songs yet").foregroundStyle(AuroraTheme.secondaryText)
                    }
                    ForEach(videos) { video in
                        YouTubeVideoRow(video: video) { queue = YouTubeQueue(videos: videos, startingAt: video) }
                    }
                }
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(AuroraTheme.background)
        .navigationTitle(Text(verbatim: playlist.title))
        .navigationBarTitleDisplayMode(.inline)
        .youTube($queue)
        .task(id: attempt) { await load() }
    }

    private func load() async {
        // Returning from the player must not load the list again.
        if case .loaded = content { return }
        content = .loading
        do {
            content = .loaded(try await account.videos(in: playlist))
        } catch is CancellationError {
            return
        } catch {
            content = .failed(error.localizedDescription)
        }
    }
}

/// Connects and disconnects YouTube in the settings.
struct YouTubeSettingsSection: View {
    @Environment(YouTubeAccount.self) private var account
    @State private var isAskingToDisconnect = false

    var body: some View {
        Section {
            if account.isConnected {
                LabeledContent("YouTube") { Text("Connected") }
                Button("Disconnect YouTube", role: .destructive) { isAskingToDisconnect = true }
                    .confirmationDialog("Disconnect YouTube?", isPresented: $isAskingToDisconnect, titleVisibility: .visible) {
                        Button("Disconnect YouTube", role: .destructive) { Task { await account.disconnect() } }
                    } message: {
                        Text("Your playlists stay on YouTube. AURORA will no longer see them.")
                    }
            } else {
                Button { Task { await account.connect() } } label: {
                    LabeledContent("Connect YouTube") { if account.isConnecting { ProgressView() } }
                }
                .disabled(account.isConnecting)
            }
            if let problem = account.problem {
                Text(verbatim: problem).font(.footnote).foregroundStyle(AuroraTheme.secondaryText)
            }
            if let terms = URL(string: "https://www.youtube.com/t/terms") { Link("YouTube terms of service", destination: terms) }
            if let privacy = URL(string: "https://policies.google.com/privacy") { Link("Google privacy policy", destination: privacy) }
            if let access = URL(string: "https://myaccount.google.com/connections") { Link("Access in your Google account", destination: access) }
        } header: {
            Text("Accounts")
        } footer: {
            Text("You sign in on Google's page, and AURORA does not see your password. It can only read your playlists and cannot change them. By connecting, you agree to the YouTube terms of service.")
        }
    }
}
