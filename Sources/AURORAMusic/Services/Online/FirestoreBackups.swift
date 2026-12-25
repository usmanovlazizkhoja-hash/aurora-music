import Foundation

/// Keeps one backup for each account in Cloud Firestore. The project's rules let every user reach
/// only their own.
struct FirestoreBackups: Sendable {
    let project: String
    let http: any HTTPClient

    init?(project: String?, http: any HTTPClient) {
        guard let project, !project.isEmpty else { return nil }
        self.project = project
        self.http = http
    }

    static var bundledProject: String? { Bundle.main.object(forInfoDictionaryKey: "AuroraFirebaseProject") as? String }

    /// `nil` when the account has none yet.
    func load(for session: AccountSession) async throws -> (backup: LibraryBackup, date: Date)? {
        let (data, status) = try await ask(session, "GET", body: nil)
        if status == 404, (try? JSONDecoder().decode(Refusal.self, from: data))?.error.status == "NOT_FOUND" { return nil }
        try Self.check(data, status)
        guard let document = try? JSONDecoder().decode(Document.self, from: data),
              let backup = try? JSONDecoder().decode(LibraryBackup.self, from: Data(document.fields.library.stringValue.utf8))
        else { throw AccountError.unavailable }
        let time = document.updateTime.replacing(#/\.\d+/#, with: "")
        return (backup, (try? Date(time, strategy: .iso8601)) ?? .now)
    }

    func save(_ backup: LibraryBackup, for session: AccountSession) async throws {
        let text = String(decoding: try JSONEncoder().encode(backup), as: UTF8.self)
        let body = try JSONEncoder().encode(Document.Content(fields: .init(library: .init(stringValue: text))))
        let (data, status) = try await ask(session, "PATCH", body: body)
        try Self.check(data, status)
    }

    func delete(for session: AccountSession) async throws {
        let (data, status) = try await ask(session, "DELETE", body: nil)
        try Self.check(data, status)
    }

    private func ask(_ session: AccountSession, _ method: String, body: Data?) async throws -> (Data, Int) {
        guard let url = URL(string: "https://firestore.googleapis.com/v1/projects/\(project)/databases/(default)/documents/users")?
            .appending(path: session.userID) else { throw AccountError.unavailable }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("Bearer \(session.token)", forHTTPHeaderField: "Authorization")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        return try await http.answer(to: request)
    }

    private static func check(_ data: Data, _ status: Int) throws {
        guard !(200..<300 ~= status) else { return }
        let refusal = (try? JSONDecoder().decode(Refusal.self, from: data))?.error
        AppLog.online.error("Firestore answered \(status) \(refusal?.status ?? "", privacy: .public)")
        if status == 401 { throw AccountError.signInAgain }
        throw refusal.map { AccountError.refused($0.message ?? $0.status) } ?? AccountError.unavailable
    }

    private struct Document: Decodable {
        struct Content: Codable { let fields: Fields }
        struct Fields: Codable { let library: Text }
        struct Text: Codable { let stringValue: String }
        let fields: Fields
        let updateTime: String
    }

    private struct Refusal: Decodable {
        struct Details: Decodable { let message: String?; let status: String }
        let error: Details
    }
}
