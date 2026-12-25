import Foundation

/// Corrections for thousands of headphones from the open AutoEq project (MIT licence,
/// github.com/jaakkopasanen/AutoEq). Loaded only when the user looks for headphones.
struct HeadphoneCatalog: Sendable {
    struct Entry: Identifiable, Hashable, Sendable {
        /// Folder of the measurement, percent-encoded.
        let id: String
        let name: String
        /// Who measured the headphones, and on what.
        let source: String
    }

    private static let base = "https://raw.githubusercontent.com/jaakkopasanen/AutoEq/master/results"
    let client: any HTTPClient

    func entries() async throws -> [Entry] {
        guard let url = URL(string: Self.base + "/INDEX.md") else { return [] }
        return Self.parse(String(decoding: try await client.data(from: url), as: UTF8.self))
    }

    func equalizer(for entry: Entry) async throws -> PreciseEqualizer {
        guard let folder = entry.id.split(separator: "/").last,
              let url = URL(string: "\(Self.base)/\(entry.id)/\(folder)%20ParametricEQ.txt") else { throw OnlineError.unavailable(service: "AutoEq") }
        guard var equalizer = PreciseEqualizer(text: String(decoding: try await client.data(from: url), as: UTF8.self))
        else { throw OnlineError.unavailable(service: "AutoEq") }
        equalizer.headphones = entry.name
        equalizer.source = entry.source
        return equalizer
    }

    /// Lines look like `- [Name](./source/type/Name) by source`. Names and paths may contain brackets.
    static func parse(_ index: String) -> [Entry] {
        index.split(separator: "\n").compactMap { line in
            guard line.hasPrefix("- ["), let middle = line.range(of: "](./"),
                  let end = line.range(of: ") by ", options: .backwards), middle.upperBound < end.lowerBound else { return nil }
            return Entry(
                id: String(line[middle.upperBound..<end.lowerBound]),
                name: String(line[line.index(line.startIndex, offsetBy: 3)..<middle.lowerBound]),
                source: String(line[end.upperBound...])
            )
        }
    }

    /// Entries whose name contains every word, exact names first.
    static func matches(_ query: String, in entries: [Entry]) -> [Entry] {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return [] }
        let found = entries.filter { entry in words.allSatisfy { entry.name.localizedCaseInsensitiveContains($0) } }
        return found.sorted { ($0.name.count, $0.name) < ($1.name.count, $1.name) }
    }
}
