import Foundation
import SwiftData

/// How long one song or station was heard on one day. Kept on this iPhone only.
@Model
final class ListeningEntry {
    /// Start of the day.
    var day: Date = Date.distantPast
    /// Tells songs apart; the same song has the same key every day.
    var key: String = ""
    var title: String = ""
    var artist: String = ""
    var seconds: Double = 0
    /// Times the song was heard for at least half a minute, or to its end if it is shorter.
    var plays: Int = 0
    var isRadio: Bool = false

    init(day: Date, key: String, title: String, artist: String, isRadio: Bool) {
        self.day = day
        self.key = key
        self.title = title
        self.artist = artist
        self.isRadio = isRadio
    }
}
