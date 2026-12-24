import Foundation
import Observation

/// The user's account in AURORA. Everything that plays music works without it.
@MainActor
@Observable
final class AuroraAccount {
    /// Shown in the settings; empty when the service named none.
    private(set) var email: String
    private(set) var isSignedIn: Bool
    private(set) var isBusy = false
    /// What went wrong, until the next attempt.
    var problem: String?

    /// `false` in a copy that was built without the project's key.
    var isAvailable: Bool { service != nil }
    var canUseGoogle: Bool { service != nil && google != nil }

    /// Called when the user has signed out or deleted the account.
    @ObservationIgnored var onForget: (@MainActor () -> Void)?
    /// Removes what is kept for the account; the account itself stays when this fails.
    @ObservationIgnored var beforeDelete: (@MainActor (AccountSession) async throws -> Void)?

    @ObservationIgnored private let service: FirebaseAuth?
    @ObservationIgnored private let google: GoogleClient?
    @ObservationIgnored private let http: any HTTPClient
    @ObservationIgnored private let web: any WebSignIn
    /// Holds the token that renews the session.
    @ObservationIgnored private let keys: any RecognitionKeyStoring
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var session: AccountSession?
    @ObservationIgnored private var renewal: Task<AccountSession, any Error>?
    private static let emailKey = "aurora.account.email"

    init(
        service: FirebaseAuth?, google: GoogleClient?, http: any HTTPClient, web: any WebSignIn,
        keys: any RecognitionKeyStoring, defaults: UserDefaults = .standard
    ) {
        self.service = service
        self.google = google
        self.http = http
        self.web = web
        self.keys = keys
        self.defaults = defaults
        isSignedIn = service != nil && keys.key != nil
        email = defaults.string(forKey: Self.emailKey) ?? ""
    }

    func createAccount(email: String, password: String) async {
        await attempt { service in
            // Firebase accepts six characters; that is too easy to guess.
            guard password.count >= 8 else { throw AccountError.weakPassword }
            return try await service.createAccount(email: Self.trimmed(email), password: password)
        }
    }

    func signIn(email: String, password: String) async {
        await attempt { try await $0.signIn(email: Self.trimmed(email), password: password) }
    }

    func signInWithGoogle() async {
        guard let google else { return }
        let (web, http) = (web, http)
        await attempt { service in
            let page = GoogleAuthorization(client: google)
            guard let address = page.page else { throw AccountError.unavailable }
            let answer = try await web.open(address, returningTo: google.scheme)
            let identity = try await GoogleTokenService(http: http, client: google)
                .identity(code: try page.code(from: answer), verifier: page.verifier)
            return try await service.signIn(googleIdentity: identity)
        }
    }

    /// `true` when the message was sent. Whether the address has an account is not told.
    func sendPasswordReset(to email: String) async -> Bool {
        guard let service, !isBusy else { return false }
        isBusy = true
        problem = nil
        defer { isBusy = false }
        do {
            try await service.sendPasswordReset(to: Self.trimmed(email))
            return true
        } catch AccountError.wrongLogin {
            return true
        } catch {
            problem = error.localizedDescription
            return false
        }
    }

    func signOut() {
        problem = nil
        do { try forget() } catch { problem = error.localizedDescription }
    }

    /// Removes the account and everything AURORA keeps for it.
    func deleteAccount() async {
        guard let service, !isBusy else { return }
        isBusy = true
        problem = nil
        defer { isBusy = false }
        do {
            let session = try await currentSession()
            try await beforeDelete?(session)
            try await service.delete(session)
            try forget()
        } catch is CancellationError {
            return
        } catch {
            problem = error.localizedDescription
        }
    }

    /// A session that is still valid.
    func currentSession() async throws -> AccountSession {
        if let session, session.expires > .now { return session }
        guard let service, let refresh = keys.key else { throw AccountError.signInAgain }
        // Questions asked at the same time share one renewal.
        let task = renewal ?? Task { try await service.renewed(refresh: refresh) }
        renewal = task
        defer { renewal = nil }
        do {
            let renewed = try await task.value
            // The user has signed out in the meantime.
            guard keys.key == refresh else { throw CancellationError() }
            if renewed.refresh != refresh { try keys.save(renewed.refresh) }
            session = renewed
            return renewed
        } catch AccountError.signInAgain {
            try? forget()
            throw AccountError.signInAgain
        }
    }

    private func attempt(_ work: @MainActor (FirebaseAuth) async throws -> AccountSession) async {
        guard let service, !isBusy else { return }
        isBusy = true
        problem = nil
        defer { isBusy = false }
        do {
            let received = try await work(service)
            try keys.save(received.refresh)
            session = received
            email = received.email ?? ""
            defaults.set(email, forKey: Self.emailKey)
            isSignedIn = true
        } catch is CancellationError {
            // The user closed Google's page.
        } catch {
            problem = error.localizedDescription
        }
    }

    private func forget() throws {
        try keys.save(nil)
        session = nil
        email = ""
        defaults.removeObject(forKey: Self.emailKey)
        isSignedIn = false
        onForget?()
    }

    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}
