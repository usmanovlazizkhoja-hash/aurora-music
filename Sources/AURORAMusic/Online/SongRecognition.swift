import Foundation
import Observation

/// Finds out which song is playing nearby.
///
/// AURORA asks Shazam. Apple refuses that to an app signed with a free Apple ID; AURORA then uses
/// the AudD service with the key the user has entered.
@MainActor
@Observable
final class SongRecognition {
    enum Outcome: Equatable, Sendable {
        case found(String)
        case nothing
        /// The service refused; the text is what it said about it.
        case failed(String)
        case keyRejected
        case limitReached
        /// AudD answers a few searches a day without an account; those of today are used up.
        case trialUsedUp
        /// AudD no longer answers without an account.
        case trialRefused
        case microphoneDenied
        case microphoneBusy
        case noConnection
    }

    /// The latest answer, until the interface has handled it.
    var outcome: Outcome?
    private(set) var isListening = false
    /// Why Apple does not serve this copy of AURORA, or `nil` as long as it does.
    private(set) var refusal: String? {
        didSet { defaults.set(refusal, forKey: Self.refusalKey) }
    }
    /// AudD can be used: with a key the user has entered, or as a trial.
    private(set) var hasKey: Bool
    /// AudD is used without an account, for up to 10 searches a day.
    private(set) var isTrial: Bool
    /// Songs found earlier, newest first.
    private(set) var history: [String] {
        didSet { defaults.set(history, forKey: Self.historyKey) }
    }

    /// Pages of the songs recognized since AURORA was opened, by the name of the song.
    private(set) var links: [String: URL] = [:]

    /// Neither Shazam nor AudD can be used yet.
    var needsKey: Bool { refusal != nil && !hasKey }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let shazam: any SongListening
    @ObservationIgnored private let audD: any SongListening
    @ObservationIgnored private let keys: any RecognitionKeyStoring
    /// Not a secret: AudD publishes it at docs.audd.io for trying the service without an account.
    static let trialKey = "test"
    private static let refusalKey = "aurora.recognition.refusal"
    private static let historyKey = "aurora.recognition.history"

    init(
        shazam: any SongListening,
        audD: any SongListening,
        keys: any RecognitionKeyStoring,
        defaults: UserDefaults = .standard
    ) {
        self.shazam = shazam
        self.audD = audD
        self.keys = keys
        self.defaults = defaults
        let key = keys.key
        hasKey = key != nil
        isTrial = key == Self.trialKey
        refusal = defaults.string(forKey: Self.refusalKey)
        history = defaults.stringArray(forKey: Self.historyKey) ?? []
    }

    func listen() async {
        guard !isListening else { return }
        isListening = true
        outcome = nil
        let usesAudD = hasKey
        let isTrial = isTrial
        let result = await (usesAudD ? audD : shazam).listen()
        isListening = false
        if !usesAudD {
            switch result {
            case .found, .nothing: refusal = nil
            case let .unavailable(reason): refusal = reason; return
            default: break
            }
        }
        switch result {
        case let .found(song, link):
            if let link, let name = Self.songName(in: song) { links[name] = link }
            accept(song)
        case .nothing: outcome = .nothing
        case .microphoneDenied: outcome = .microphoneDenied
        case .microphoneBusy: outcome = .microphoneBusy
        case .noConnection: outcome = .noConnection
        case .keyRejected:
            forgetKey()
            outcome = isTrial ? .trialRefused : .keyRejected
        case .limitReached: outcome = isTrial ? .trialUsedUp : .limitReached
        case let .unavailable(reason): outcome = .failed(reason)
        case .cancelled: break
        }
    }

    func stopListening() {
        shazam.cancel()
        audD.cancel()
    }

    /// - Returns: `false` when `text` cannot be a key.
    func useKey(_ text: String) throws -> Bool {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        guard (8...200).contains(key.count), key.unicodeScalars.allSatisfy(allowed.contains) else { return false }
        try save(key)
        return true
    }

    func startTrial() throws {
        try save(Self.trialKey)
    }

    private func save(_ key: String) throws {
        try keys.save(key)
        hasKey = true
        isTrial = key == Self.trialKey
        outcome = nil
    }

    func forgetKey() {
        do {
            try keys.save(nil)
        } catch {
            AppLog.online.error("The key could not be removed: \(error.localizedDescription, privacy: .public)")
        }
        hasKey = false
        isTrial = false
    }

    /// Takes the name of a song in any of the forms Shazam, AudD or the clipboard use.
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
