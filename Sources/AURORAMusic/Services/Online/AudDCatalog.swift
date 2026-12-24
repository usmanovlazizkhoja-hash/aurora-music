import Foundation

/// Names a song from a recording with the AudD service. Needs the user's own key.
struct AudDCatalog: Sendable {
    private static let address = URL(string: "https://api.audd.io/")

    let client: any HTTPClient

    func song(in recording: Data, key: String) async throws -> ListenResult {
        guard let address = Self.address else { return .nothing }
        let boundary = "aurora-\(UUID().uuidString)"
        let data = try await client.post(
            Self.form(recording: recording, key: key, boundary: boundary),
            contentType: "multipart/form-data; boundary=\(boundary)",
            to: address
        )
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else {
            AppLog.online.error("Unexpected answer of AudD")
            throw OnlineError.unavailable(service: "AudD")
        }
        return Self.result(of: answer)
    }

    static func form(recording: Data, key: String, boundary: String) -> Data {
        var form = Data()
        func add(_ text: String) { form.append(Data(text.utf8)) }
        add("--\(boundary)\r\nContent-Disposition: form-data; name=\"api_token\"\r\n\r\n\(key)\r\n")
        add("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"sound.wav\"\r\n")
        add("Content-Type: audio/wav\r\n\r\n")
        form.append(recording)
        add("\r\n--\(boundary)--\r\n")
        return form
    }

    private static func result(of answer: Answer) -> ListenResult {
        guard answer.status == "success" else {
            let code = answer.error?.error_code ?? 0
            let reason = answer.error?.error_message ?? ""
            AppLog.online.error("AudD refused: \(code)")
            switch code {
            case 900, 903: return .keyRejected
            case 901, 902: return .limitReached
            // The recording was silent or too short to compare.
            case 300: return .nothing
            default: return .unavailable("\(reason) (\(code))")
            }
        }
        let names = [answer.song?.title, answer.song?.artist].compactMap { $0 }.filter { !$0.isEmpty }
        return names.isEmpty ? .nothing : .found(names.joined(separator: " – "), link: URL(secure: answer.song?.song_link))
    }

    private struct Answer: Decodable {
        struct Song: Decodable {
            let title: String?
            let artist: String?
            let song_link: String?
        }
        struct Refusal: Decodable {
            let error_code: Int?
            let error_message: String?
        }
        let status: String
        let song: Song?
        let error: Refusal?

        private enum CodingKeys: String, CodingKey { case status, result, error }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            status = try container.decode(String.self, forKey: .status)
            // Without a match, `result` is null or an empty list.
            song = try? container.decode(Song.self, forKey: .result)
            error = try? container.decode(Refusal.self, forKey: .error)
        }
    }
}
