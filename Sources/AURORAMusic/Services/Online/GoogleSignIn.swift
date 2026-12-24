import AuthenticationServices
import CryptoKit
import Foundation
import UIKit

/// AURORA as Google knows it. The identifier is not a secret: Google gives apps for iPhone no secret.
struct GoogleClient: Equatable, Sendable {
    private static let ending = ".apps.googleusercontent.com"

    let id: String

    init?(id: String?) {
        guard let id, id.hasSuffix(Self.ending), id.count > Self.ending.count else { return nil }
        self.id = id
    }

    /// The identifier this copy was built with (`GOOGLE_CLIENT_ID` in project.yml).
    static var bundled: GoogleClient? {
        GoogleClient(id: Bundle.main.object(forInfoDictionaryKey: "AuroraGoogleClientID") as? String)
    }

    /// Google returns to the app through this scheme.
    var scheme: String { "com.googleusercontent.apps.\(id.dropLast(Self.ending.count))" }
    var redirect: String { "\(scheme):/oauth2redirect" }
}

/// One attempt to sign in: Google's page and the check of what comes back from it (OAuth with PKCE).
struct GoogleAuthorization: Sendable {
    static let scope = "https://www.googleapis.com/auth/youtube.readonly"

    let client: GoogleClient
    /// Proves that the program that asks for the tokens is the one that opened the page.
    let verifier: String
    let state: String

    init(client: GoogleClient, verifier: String = Self.randomText(), state: String = Self.randomText()) {
        self.client = client
        self.verifier = verifier
        self.state = state
    }

    var page: URL? {
        URL(string: "https://accounts.google.com/o/oauth2/v2/auth")?.appending(queryItems: [
            URLQueryItem(name: "client_id", value: client.id),
            URLQueryItem(name: "redirect_uri", value: client.redirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: Self.scope),
            URLQueryItem(name: "code_challenge", value: Self.challenge(for: verifier)),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
        ])
    }

    func code(from answer: URL) throws -> String {
        let items = URLComponents(url: answer, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard value("state") == state else { throw YouTubeError.signInNeeded }
        if let error = value("error") {
            throw error == "access_denied" ? CancellationError() : YouTubeError.refused(error)
        }
        guard let code = value("code"), !code.isEmpty else { throw YouTubeError.signInNeeded }
        return code
    }

    static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func randomText() -> String {
        // The system's generator is cryptographically secure.
        base64URL(Data((0..<32).map { _ in UInt8.random(in: .min ... .max) }))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

struct GoogleTokens: Equatable, Sendable {
    let access: String
    let expires: Date
    /// Present only in the first answer after signing in.
    let refresh: String?
}

/// Exchanges, renews and returns the permission to read the user's playlists.
struct GoogleTokenService: Sendable {
    private static let address = URL(string: "https://oauth2.googleapis.com/token")
    private static let revocation = URL(string: "https://oauth2.googleapis.com/revoke")

    let http: any HTTPClient
    let client: GoogleClient

    func tokens(code: String, verifier: String) async throws -> GoogleTokens {
        try await tokens([
            "grant_type": "authorization_code", "code": code, "code_verifier": verifier,
            "client_id": client.id, "redirect_uri": client.redirect,
        ])
    }

    func renewed(refresh: String) async throws -> GoogleTokens {
        try await tokens(["grant_type": "refresh_token", "refresh_token": refresh, "client_id": client.id])
    }

    func revoke(_ token: String) async throws {
        guard let address = Self.revocation else { return }
        let data = try await post(["token": token], to: address)
        // `invalid_token`: the permission has already ended.
        if let error = (try? JSONDecoder().decode(Answer.self, from: data))?.error, error != "invalid_token" {
            throw YouTubeError.refused(error)
        }
    }

    private func tokens(_ fields: [String: String]) async throws -> GoogleTokens {
        guard let address = Self.address else { throw YouTubeError.signInNeeded }
        let data = try await post(fields, to: address)
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else {
            throw OnlineError.unavailable(service: "Google")
        }
        if let error = answer.error {
            AppLog.online.error("Google refused the sign-in: \(error, privacy: .public)")
            throw error == "invalid_grant" ? YouTubeError.signInNeeded : YouTubeError.refused(answer.error_description ?? error)
        }
        guard let access = answer.access_token else { throw OnlineError.unavailable(service: "Google") }
        // The user can sign in without ticking the box for the playlists.
        if let scope = answer.scope, !scope.split(separator: " ").contains(Substring(GoogleAuthorization.scope)) {
            throw YouTubeError.accessNotGranted
        }
        // A minute early, so that a token does not end on its way.
        return GoogleTokens(
            access: access, expires: .now.addingTimeInterval((answer.expires_in ?? 3600) - 60), refresh: answer.refresh_token
        )
    }

    private func post(_ fields: [String: String], to url: URL) async throws -> Data {
        try await http.post(Self.form(fields), contentType: "application/x-www-form-urlencoded", to: url)
    }

    static func form(_ fields: [String: String]) -> Data {
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let text = fields.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: safe) ?? "")" }
            .joined(separator: "&")
        return Data(text.utf8)
    }

    private struct Answer: Decodable {
        let access_token: String?
        let expires_in: Double?
        let refresh_token: String?
        let scope: String?
        let error: String?
        let error_description: String?
    }
}

/// Shows a sign-in page and returns the address it ends with. Tests answer at once.
@MainActor
protocol WebSignIn: AnyObject {
    /// Throws `CancellationError` when the user closes the page.
    func open(_ page: URL, returningTo scheme: String) async throws -> URL
}

/// The system's own sign-in window: AURORA does not see the password.
@MainActor
final class SystemWebSignIn: NSObject, WebSignIn, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    func open(_ page: URL, returningTo scheme: String) async throws -> URL {
        defer { session = nil }
        return try await withCheckedThrowingContinuation { continuation in
            let finish: @Sendable (URL?, (any Error)?) -> Void = { answer, error in
                if let answer {
                    continuation.resume(returning: answer)
                } else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                    continuation.resume(throwing: CancellationError())
                } else {
                    continuation.resume(throwing: error ?? YouTubeError.signInNeeded)
                }
            }
            let session = ASWebAuthenticationSession(url: page, callbackURLScheme: scheme, completionHandler: finish)
            session.presentationContextProvider = self
            self.session = session
            // When it cannot start, the system still calls the handler with the reason.
            session.start()
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive }?.keyWindow ?? ASPresentationAnchor()
    }
}
