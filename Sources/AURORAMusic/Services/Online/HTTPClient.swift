import Foundation

/// The network as the online services see it. Tests answer with prepared responses.
protocol HTTPClient: Sendable {
    func data(from url: URL) async throws -> Data
    /// Returns the answer whatever its status is: services explain refusals in it.
    func post(_ body: Data, contentType: String, to url: URL) async throws -> Data
    /// Asks on behalf of a signed-in user. Returns the answer whatever its status is, like `post`.
    func data(from url: URL, token: String) async throws -> Data
}

struct URLSessionHTTPClient: HTTPClient {
    /// Says what kind of program is asking, without anything about the user or device.
    static let userAgent = "OfflineMusicPlayer/1.0 (iOS)"

    private let session: URLSession

    init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.httpAdditionalHeaders = ["User-Agent": Self.userAgent]
        configuration.timeoutIntervalForRequest = 20
        configuration.httpCookieStorage = nil
        session = URLSession(configuration: configuration)
    }

    func data(from url: URL) async throws -> Data {
        do {
            let (data, response) = try await session.data(from: url)
            try Self.check(response, from: url)
            return data
        } catch {
            throw Self.translate(error, url: url)
        }
    }

    func post(_ body: Data, contentType: String, to url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        do {
            return try await session.upload(for: request, from: body).0
        } catch {
            throw Self.translate(error, url: url)
        }
    }

    func data(from url: URL, token: String) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        do {
            return try await session.data(for: request).0
        } catch {
            throw Self.translate(error, url: url)
        }
    }

    static func check(_ response: URLResponse, from url: URL?) throws {
        guard let response = response as? HTTPURLResponse, 200..<300 ~= response.statusCode else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            AppLog.online.error("\(url?.host() ?? "?", privacy: .public) answered \(code)")
            throw OnlineError.unavailable(service: url?.host() ?? "")
        }
    }

    static func translate(_ error: Error, url: URL?) -> Error {
        guard let error = error as? URLError else { return error }
        switch error.code {
        case .cancelled: return CancellationError()
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: return OnlineError.noConnection
        default:
            AppLog.online.error("\(url?.host() ?? "?", privacy: .public): \(error.localizedDescription, privacy: .public)")
            return OnlineError.unavailable(service: url?.host() ?? "")
        }
    }
}

extension HTTPClient {
    func json<Value: Decodable>(_ type: Value.Type, from url: URL) async throws -> Value {
        let data = try await data(from: url)
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            AppLog.online.error("Unexpected answer of \(url.host() ?? "?", privacy: .public): \(String(describing: error), privacy: .public)")
            throw OnlineError.unavailable(service: url.host() ?? "")
        }
    }
}

/// Decodes the entries it understands, so that one odd entry does not hide the others.
struct LossyArray<Element: Decodable>: Decodable {
    let elements: [Element]

    private struct Entry: Decodable {
        let value: Element?
        init(from decoder: Decoder) { value = try? Element(from: decoder) }
    }

    init(from decoder: Decoder) throws {
        elements = try [Entry](from: decoder).compactMap(\.value)
    }
}

extension URL {
    /// `nil` unless the text is a complete https address: iOS blocks plain http.
    init?(secure text: String?) {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: text), url.scheme?.lowercased() == "https", url.host() != nil else { return nil }
        self = url
    }
}
