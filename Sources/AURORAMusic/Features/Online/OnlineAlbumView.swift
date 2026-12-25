import SwiftUI

struct OnlineAlbumView: View {
    let album: OnlineAlbum

    @Environment(OnlineBrowser.self) private var browser
    @Environment(OnlinePlayer.self) private var player
    @State private var tracks: [OnlineTrack] = []
    @State private var errorMessage: String?
    @State private var attempt = 0

    var body: some View {
        List {
            VStack(spacing: 14) {
                RemoteArtworkView(url: album.artworkURL, cornerRadius: 16, placeholderSymbol: "square.stack")
                    .frame(width: 200)
                Text(album.title).font(.title2.bold()).multilineTextAlignment(.center)
                Text(album.displayArtist).foregroundStyle(AuroraTheme.secondaryText)
                if !tracks.isEmpty {
                    Button { player.play(tracks) } label: {
                        // Not a `Label`: a list would move its icon away from the text.
                        HStack(spacing: 8) {
                            Image(systemName: "play.fill").accessibilityHidden(true)
                            Text("Play")
                        }
                        .frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(.white)
                    .foregroundStyle(.black)
                    DownloadBar(tracks: tracks)
                }
            }
            .frame(maxWidth: 420)
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            if let errorMessage {
                ContentUnavailableView {
                    Label("Could not open the album", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button("Try again") { attempt += 1 }.buttonStyle(.bordered)
                }
                .listRowBackground(Color.clear)
            } else if tracks.isEmpty {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
            }
            ForEach(tracks) { OnlineTrackRow(track: $0, queue: tracks) }
                .listRowBackground(Color.clear)
            if let first = tracks.first {
                SourceCredit(track: first).listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .playerBarSpace()
        .background(AuroraTheme.background)
        .navigationTitle(album.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) {
            guard tracks.isEmpty else { return }
            errorMessage = nil
            do {
                tracks = try await browser.tracks(of: album)
            } catch is CancellationError {
                return
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

/// Where a song comes from and on what terms, as open licences require.
struct SourceCredit: View {
    let track: OnlineTrack

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let page = track.pageURL {
                Link("Source: \(track.source.name)", destination: page)
            } else {
                Text("Source: \(track.source.name)")
            }
            if let license = track.license, !license.isEmpty { LicenseLabel(license: license) }
        }
        .font(.footnote)
        .foregroundStyle(AuroraTheme.secondaryText)
    }
}

struct LicenseLabel: View {
    let license: String

    var body: some View {
        if let url = Self.address(license) {
            Link("License: \(Self.name(license))", destination: url)
        } else {
            Text("License: \(license)")
        }
    }

    static func address(_ license: String) -> URL? {
        URL(secure: license.replacingOccurrences(of: "http://", with: "https://"))
    }

    /// "CC BY-NC-SA" for the address of a Creative Commons licence.
    static func name(_ license: String) -> String {
        guard let url = address(license) else { return license }
        let parts = url.pathComponents
        if let index = parts.firstIndex(of: "licenses"), parts.indices.contains(index + 1) {
            return "CC \(parts[index + 1].uppercased())"
        }
        return parts.contains("publicdomain") ? "Public Domain" : url.host() ?? license
    }
}
