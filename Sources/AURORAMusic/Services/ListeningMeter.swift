import Foundation
import SwiftData

/// Measures how long music is really heard. It looks at the players every few seconds, so
/// pauses are not counted and songs left after a moment do not count as played.
@MainActor
final class ListeningMeter {
    struct Song: Equatable {
        let title: String
        let artist: String
        var duration: Double = 0
        var isRadio = false

        /// A song heard online and the same song from the library count together.
        var key: String { (isRadio ? "radio|" : "") + "\(title)|\(artist)".lowercased() }
    }

    static let interval = 5.0
    private static let playThreshold = 30.0

    private let context: ModelContext
    private let calendar: Calendar
    /// The song that is heard at this moment.
    private let current: () -> Song?
    private var last: (song: Song, date: Date)?
    private var lastKey: String?
    private var heard = 0.0
    private var isCounted = false
    private var unsaved = 0.0

    init(context: ModelContext, calendar: Calendar = .current, current: @escaping () -> Song?) {
        self.context = context
        self.calendar = calendar
        self.current = current
    }

    func run() async {
        while !Task.isCancelled {
            sample()
            try? await Task.sleep(for: .seconds(Self.interval), tolerance: .seconds(1))
        }
    }

    func sample(at date: Date = .now) {
        guard let song = current() else {
            last = nil
            save()
            return
        }
        let previous = last
        last = (song, date)
        // The key outlives pauses, so that a song continued after one is not counted twice.
        if song.key != lastKey {
            lastKey = song.key
            heard = 0
            isCounted = false
        }
        guard let previous, previous.song.key == song.key else { return }
        // A longer gap means that the app was asleep, not that music was playing.
        let seconds = date.timeIntervalSince(previous.date)
        guard seconds > 0, seconds < Self.interval * 4 else { return }
        do {
            let entry = try entry(for: song, on: calendar.startOfDay(for: date))
            entry.seconds += seconds
            heard += seconds
            let needed = song.duration > 0 ? min(Self.playThreshold, song.duration * 0.8) : Self.playThreshold
            if !isCounted, heard >= needed {
                isCounted = true
                entry.plays += 1
            }
            if song.duration > 0, heard >= song.duration { heard = 0; isCounted = false }
            unsaved += seconds
            if unsaved >= 30 { save() }
        } catch {
            AppLog.library.error("Could not record listening: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func entry(for song: Song, on day: Date) throws -> ListeningEntry {
        let key = song.key
        let found = try context.fetch(FetchDescriptor<ListeningEntry>(predicate: #Predicate { $0.key == key && $0.day == day })).first
        if let found { return found }
        let entry = ListeningEntry(day: day, key: key, title: song.title, artist: song.artist, isRadio: song.isRadio)
        context.insert(entry)
        return entry
    }

    private func save() {
        guard unsaved > 0 else { return }
        unsaved = 0
        do {
            try context.save()
        } catch {
            AppLog.library.error("Could not save listening: \(error.localizedDescription, privacy: .public)")
        }
    }
}
