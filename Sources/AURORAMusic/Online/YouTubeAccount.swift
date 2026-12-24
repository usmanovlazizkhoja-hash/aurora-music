import Foundation
import Observation

/// The user's own YouTube, connected with a Google sign-in. AURORA may only read the playlists.
/// The permission is kept in the Keychain of this device; what YouTube answers is not stored.
@MainActor
@Observable
final class YouTubeAccount {
    private(set) var isConnected: Bool
    private(set) var isConnecting = false
    /// Why connecting or disconnecting did not work, until the next attempt.
    var problem: String?
    private(set) var playlists: OnlineBrowser.Content<YouTubePlaylist> = .loading

    /// `false` in a copy of AURORA that was built without Google's identifier.
    let isAvailable: Bool

    @ObservationIgnored private let client: GoogleClient?
    @ObservationIgnored private let tokens: GoogleTokenService?
    @ObservationIgnored private let catalog: YouTubeCatalog
    @ObservationIgnored private let web: any WebSignIn
    /// Holds the token that renews the permission.
    @ObservationIgnored private let keys: any RecognitionKeyStoring
    @ObservationIgnored private var current: GoogleTokens?
    @ObservationIgnored private var renewal: Task<GoogleTokens, any Error>?

    init(client: GoogleClient?, http: any HTTPClient, web: any WebSignIn, keys: any RecognitionKeyStoring) {
        self.client = client
        self.web = web
        self.keys = keys
        tokens = client.map { GoogleTokenService(http: http, client: $0) }
        catalog = YouTubeCatalog(http: http)
        isAvailable = client != nil
        isConnected = client != nil && keys.key != nil
    }

    func connect() async {
        guard let client, let tokens, !isConnecting else { return }
        isConnecting = true
        problem = nil
        defer { isConnecting = false }
        do {
            let attempt = GoogleAuthorization(client: client)
            guard let page = attempt.page else { return }
            let answer = try await web.open(page, returningTo: client.scheme)
            let received = try await tokens.tokens(code: try attempt.code(from: answer), verifier: attempt.verifier)
            guard let refresh = received.refresh else { throw YouTubeError.signInNeeded }
            try keys.save(refresh)
            current = received
            playlists = .loading
            isConnected = true
        } catch is CancellationError {
            // The user closed Google's page.
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Returns the permission to Google and forgets everything about the account.
    func disconnect() async {
        problem = nil
        let refresh = keys.key
        do {
            try forget()
        } catch {
            problem = error.localizedDescription
            return
        }
        guard let refresh, let tokens else { return }
        do {
            try await tokens.revoke(refresh)
        } catch {
            problem = String(localized: "AURORA has forgotten the account, but Google could not be told. You can remove the access in your Google account.")
        }
    }

    func loadPlaylists() async {
        if case .failed = playlists { playlists = .loading }
        do {
            let found = try await ask { try await $0.playlists(token: $1) }
            // Nothing of an account that was disconnected meanwhile may appear again.
            if isConnected { playlists = .loaded(found) }
        } catch is CancellationError {
            return
        } catch {
            playlists = .failed(error.localizedDescription)
        }
    }

    func videos(in playlist: YouTubePlaylist) async throws -> [YouTubeVideo] {
        try await ask { try await $0.videos(in: playlist, token: $1) }
    }

    func videos(for song: String) async throws -> [YouTubeVideo] {
        try await ask { try await $0.videos(for: OnlineBrowser.query(song), token: $1) }
    }

    private func ask<Answer: Sendable>(
        _ question: @Sendable (YouTubeCatalog, String) async throws -> Answer
    ) async throws -> Answer {
        do {
            return try await question(catalog, try await accessToken())
        } catch YouTubeError.signInNeeded {
            // Google ended the permission, or the user removed it there.
            if isConnected { try? forget() }
            throw YouTubeError.signInNeeded
        }
    }

    private func accessToken() async throws -> String {
        if let current, current.expires > .now { return current.access }
        guard let tokens, let refresh = keys.key else { throw YouTubeError.signInNeeded }
        // Questions asked at the same time share one renewal.
        let task = renewal ?? Task { try await tokens.renewed(refresh: refresh) }
        renewal = task
        defer { renewal = nil }
        let renewed = try await task.value
        // The user has disconnected in the meantime.
        guard keys.key == refresh else { throw CancellationError() }
        current = renewed
        return renewed.access
    }

    private func forget() throws {
        try keys.save(nil)
        current = nil
        playlists = .loading
        isConnected = false
    }
}
