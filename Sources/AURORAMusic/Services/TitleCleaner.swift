import Foundation

/// Finds what download sites add to song names, such as "(muzod.net)" or "mp3".
/// Other text in brackets, for example "(Remix)" or "(prod.by …)", is kept.
enum TitleCleaner {
    struct Name: Equatable, Sendable {
        var title: String
        var artist: String

        var displayArtist: String {
            artist == Track.unknownArtist ? String(localized: "Unknown Artist") : artist
        }
    }

    private static let domain = #"(?<![\p{L}\d])(?!(?:feat|ft|prod|vs|dj|mc|mr|dr|st)\.)(?:https?://)?(?:www\.)?[\p{L}\d][\p{L}\d-]*(?:\.[\p{L}\d-]+)*\.(?:net|com|ru|org|me|uz|info|cc|biz|pro|fm|tv|xyz|online|site|club|top|su|ua|kz|by|io|co|рф)(?![\p{L}\d])"#
    private static let mark = #"(?:\#(domain)|(?<![\p{L}\d])mp3(?![\p{L}\d])|скачать|\d{2,3}\s*kbps)"#

    private static let rules: [String] = [
        // "(muzod.net)", "[mp3 320 kbps]". The closing bracket may be cut off.
        #"\s*[(\[{][^()\[\]{}]*\#(mark)[^()\[\]{}]*(?:[)\]}]|$)"#,
        // "Song - muzod.net", "Song_muzod.net"
        #"[\s_|–—-]+\#(domain)\s*$"#,
        #"^\s*\#(domain)[\s_|–—-]+"#,
        // "Song.mp3", "Song mp3"
        #"[\s._-]+mp3\s*$"#,
    ]

    static func clean(_ text: String) -> String {
        var result = text
        for _ in 0..<3 {
            let before = result
            for rule in rules {
                result = result.replacingOccurrences(of: rule, with: " ", options: [.regularExpression, .caseInsensitive])
            }
            result = trim(result)
            if result == before { break }
        }
        // "My_Song" is a file name rather than a title.
        if !result.contains(" ") { result = trim(result.replacingOccurrences(of: "_", with: " ")) }
        result = result.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        // A name that consists of nothing else is kept as it is.
        return result.contains(where: { $0.isLetter || $0.isNumber }) ? result : text
    }

    /// Names that say nothing about the song.
    private static let genericTitles: Set<String> = [
        "песня", "трек", "музыка", "аудио", "без названия", "song", "track", "music", "audio", "untitled", "unknown", "qo'shiq",
    ]

    /// `nil` when there is nothing to improve.
    static func suggestion(title: String, artist: String) -> Name? {
        var name = Name(title: clean(title), artist: artist == Track.unknownArtist ? artist : clean(artist))
        // "песня (muzod.net)" by "Real name": the site wrote the name into the artist field.
        // Without the site's mark it may be a song that is really called that.
        if name.title != title, genericTitles.contains(name.title.lowercased()), name.artist != Track.unknownArtist {
            name = Name(title: name.artist, artist: Track.unknownArtist)
        }
        if name.artist == Track.unknownArtist {
            // Files without tags are usually named "Artist - Title".
            let parts = name.title.components(separatedBy: " - ").map(trim)
            if parts.count == 2, parts.allSatisfy({ $0.contains(where: \.isLetter) }) {
                name = Name(title: parts[1], artist: parts[0])
            }
        }
        return name == Name(title: title, artist: artist) ? nil : name
    }

    private static func trim(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet(charactersIn: " _\t\n"))
    }
}
