import Foundation

/// A signed-in user as Firebase describes them.
struct AccountSession: Equatable, Sendable {
    let userID: String
    let email: String?
    let token: String
    let expires: Date
    /// Renews `token`.
    let refresh: String
}

/// AURORA's accounts, kept by Firebase Authentication and used through its web interface.
/// Passwords go to Google only; AURORA does not store them.
struct FirebaseAuth: Sendable {
    /// Names the project (`FIREBASE_KEY` in project.yml). Not a secret: it permits only what the
    /// project's rules permit to everybody.
    let key: String
    let http: any HTTPClient

    /// `nil` in a copy that was built without the key.
    init?(key: String?, http: any HTTPClient) {
        guard let key, !key.isEmpty else { return nil }
        self.key = key
        self.http = http
    }

    static var bundledKey: String? { Bundle.main.object(forInfoDictionaryKey: "AuroraFirebaseKey") as? String }

    func createAccount(email: String, password: String) async throws -> AccountSession {
        try await session("signUp", ["email": email, "password": password, "returnSecureToken": true])
    }

    func signIn(email: String, password: String) async throws -> AccountSession {
        try await session("signInWithPassword", ["email": email, "password": password, "returnSecureToken": true])
    }

    func signIn(googleIdentity: String) async throws -> AccountSession {
        try await session("signInWithIdp", [
            "postBody": "id_token=\(googleIdentity)&providerId=google.com",
            "requestUri": "http://localhost", "returnSecureToken": true,
        ])
    }

    func sendPasswordReset(to email: String) async throws {
        _ = try await ask("sendOobCode", ["requestType": "PASSWORD_RESET", "email": email])
    }

    func delete(_ session: AccountSession) async throws {
        _ = try await ask("delete", ["idToken": session.token])
    }

    func renewed(refresh: String) async throws -> AccountSession {
        guard let url = address("https://securetoken.googleapis.com/v1/token") else { throw AccountError.unavailable }
        let data = try await http.post(
            GoogleTokenService.form(["grant_type": "refresh_token", "refresh_token": refresh]),
            contentType: "application/x-www-form-urlencoded", to: url
        )
        try Self.check(data)
        guard let answer = try? JSONDecoder().decode(Renewal.self, from: data) else { throw AccountError.unavailable }
        return AccountSession(
            userID: answer.user_id, email: nil, token: answer.id_token, expires: Self.end(answer.expires_in),
            refresh: answer.refresh_token
        )
    }

    private func session(_ name: String, _ fields: [String: any Sendable]) async throws -> AccountSession {
        let data = try await ask(name, fields)
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw AccountError.unavailable }
        return AccountSession(
            userID: answer.localId, email: answer.email, token: answer.idToken, expires: Self.end(answer.expiresIn),
            refresh: answer.refreshToken
        )
    }

    private func ask(_ name: String, _ fields: [String: any Sendable]) async throws -> Data {
        guard let url = address("https://identitytoolkit.googleapis.com/v1/accounts:\(name)") else { throw AccountError.unavailable }
        let body = try JSONSerialization.data(withJSONObject: fields)
        let data = try await http.post(body, contentType: "application/json", to: url)
        try Self.check(data)
        return data
    }

    private func address(_ text: String) -> URL? {
        URL(string: text)?.appending(queryItems: [URLQueryItem(name: "key", value: key)])
    }

    /// A minute early, so that a token does not end on its way.
    private static func end(_ seconds: String?) -> Date { .now.addingTimeInterval((seconds.flatMap(Double.init) ?? 3600) - 60) }

    private static func check(_ data: Data) throws {
        guard let refusal = try? JSONDecoder().decode(Refusal.self, from: data) else { return }
        // For example "WEAK_PASSWORD : Password should be at least 6 characters".
        let code = refusal.error.message.split(separator: " ").first.map(String.init) ?? ""
        AppLog.online.error("Firebase refused: \(code, privacy: .public)")
        switch code {
        case "EMAIL_EXISTS": throw AccountError.emailTaken
        case "INVALID_LOGIN_CREDENTIALS", "EMAIL_NOT_FOUND", "INVALID_PASSWORD": throw AccountError.wrongLogin
        case "WEAK_PASSWORD", "MISSING_PASSWORD", "PASSWORD_DOES_NOT_MEET_REQUIREMENTS": throw AccountError.weakPassword
        case "INVALID_EMAIL", "MISSING_EMAIL": throw AccountError.badEmail
        case "TOO_MANY_ATTEMPTS_TRY_LATER": throw AccountError.tooManyAttempts
        case "CREDENTIAL_TOO_OLD_LOGIN_AGAIN", "TOKEN_EXPIRED", "USER_NOT_FOUND", "USER_DISABLED",
             "INVALID_REFRESH_TOKEN", "INVALID_ID_TOKEN": throw AccountError.signInAgain
        default: throw AccountError.refused(refusal.error.message)
        }
    }

    private struct Answer: Decodable {
        let localId: String
        let email: String?
        let idToken: String
        let refreshToken: String
        let expiresIn: String?
    }

    private struct Renewal: Decodable {
        let user_id: String
        let id_token: String
        let refresh_token: String
        let expires_in: String?
    }

    private struct Refusal: Decodable {
        struct Details: Decodable { let message: String }
        let error: Details
    }
}
