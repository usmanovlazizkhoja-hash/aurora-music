import Foundation
import Observation

/// Finds out which song is playing nearby.
///
/// Shazam's own library needs a capability that only paid developer accounts can be sure to
/// have, so the system's Shortcuts app listens instead: AURORA runs a shortcut the user has made
/// from the "Recognize Music" action, and Shortcuts returns its text to AURORA's own address.
@MainActor
@Observable
final class SongRecognition {
    /// The name the user gives to the shortcut.
    static let shortcutName = "Aurora"
    static let scheme = "auroramusic"

    enum Outcome: Equatable, Sendable {
        case found(String)
        case nothing
        case failed(String)
    }

    /// The latest answer, until the interface has handled it.
    var outcome: Outcome?
    /// Songs found earlier, newest first.
    private(set) var history: [String] {
        didSet { defaults.set(history, forKey: Self.historyKey) }
    }

    @ObservationIgnored private let defaults: UserDefaults
    private static let historyKey = "aurora.recognition.history"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        history = defaults.stringArray(forKey: Self.historyKey) ?? []
    }

    /// Opens Shortcuts, which listens and comes back to AURORA.
    static var requestURL: URL? {
        URL(string: "shortcuts://x-callback-url/run-shortcut")?.appending(queryItems: [
            URLQueryItem(name: "name", value: shortcutName),
            URLQueryItem(name: "x-success", value: "\(scheme)://recognized"),
            URLQueryItem(name: "x-cancel", value: "\(scheme)://cancelled"),
            URLQueryItem(name: "x-error", value: "\(scheme)://failed"),
        ])
    }

    /// - Returns: `false` when the address is not an answer of Shortcuts.
    func handle(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == Self.scheme else { return false }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        switch url.host()?.lowercased() {
        case "recognized": accept(value("result") ?? "")
        case "failed": outcome = .failed(value("errorMessage") ?? "")
        case "cancelled": outcome = nil
        default: return false
        }
        return true
    }

    /// Takes the name of a song in any of the forms Shortcuts, Shazam or the clipboard use.
    func accept(_ text: String) {
        guard let song = Self.songName(in: text) else { outcome = .nothing; return }
        history = Array(([song] + history.filter { $0 != song }).prefix(30))
        outcome = .found(song)
    }

    func clearHistory() { history = [] }

    /// `nil` when `text` names no song.
    static func songName(in text: String) -> String? {
        var names: [String] = []
        for line in text.components(separatedBy: .newlines) {
            let words = line.split(separator: " ").filter { word in
                guard word.contains("://") else { return true }
                // An address of Shazam ends with the song's name; others say nothing useful.
                if let name = nameInShazamAddress(String(word)) { names.append(name) }
                return false
            }
            names.append(words.joined(separator: " "))
        }
        var seen = Set<String>()
        let parts = names.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " -–—|,\t\r")) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        let name = parts.joined(separator: " – ")
        return name.isEmpty ? nil : String(name.prefix(200))
    }

    private static func nameInShazamAddress(_ text: String) -> String? {
        guard let url = URL(string: text), url.host()?.hasSuffix("shazam.com") == true else { return nil }
        let name = url.lastPathComponent
        guard name.contains(where: \.isLetter), name != "track", name != "song" else { return nil }
        return name.replacingOccurrences(of: "-", with: " ")
    }
}
