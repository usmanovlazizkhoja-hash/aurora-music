import Foundation

/// Sums of `ListeningEntry` for a period.
struct ListeningStatistics: Equatable {
    enum Period: String, CaseIterable, Identifiable {
        case week, month, year
        var id: Self { self }
        /// Days, today included.
        var days: Int {
            switch self {
            case .week: 7
            case .month: 30
            case .year: 365
            }
        }
    }

    struct Row: Identifiable, Equatable {
        let id: String
        let title: String
        let subtitle: String
        var seconds: Double
        var plays: Int
    }

    struct Bar: Identifiable, Equatable {
        let date: Date
        var minutes: Double
        var id: Date { date }
    }

    var seconds = 0.0
    var plays = 0
    var songs: [Row] = []
    var artists: [Row] = []
    /// One per day, or one per month for a year.
    var bars: [Bar] = []
    /// Days in a row with music, up to today or yesterday.
    var streak = 0

    init(entries: [ListeningEntry], period: Period, now: Date = .now, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        let first = calendar.date(byAdding: .day, value: 1 - period.days, to: today) ?? today
        var songs: [String: Row] = [:]
        var artists: [String: Row] = [:]
        let unit: Calendar.Component = period == .year ? .month : .day
        var bars: [Date: Double] = [:]
        var date = calendar.dateInterval(of: unit, for: first)?.start ?? first
        while date <= today {
            bars[date] = 0
            guard let next = calendar.date(byAdding: unit, value: 1, to: date) else { break }
            date = next
        }
        for entry in entries where entry.day >= first && entry.day <= today {
            seconds += entry.seconds
            plays += entry.isRadio ? 0 : entry.plays
            let bar = calendar.dateInterval(of: unit, for: entry.day)?.start ?? entry.day
            bars[bar, default: 0] += entry.seconds / 60
            guard !entry.isRadio else { continue }
            songs[entry.key, default: Row(id: entry.key, title: entry.title, subtitle: entry.artist, seconds: 0, plays: 0)].seconds += entry.seconds
            songs[entry.key]?.plays += entry.plays
            guard ![Track.unknownArtist, String(localized: "Unknown Artist"), ""].contains(entry.artist) else { continue }
            let artist = entry.artist.lowercased()
            artists[artist, default: Row(id: artist, title: entry.artist, subtitle: "", seconds: 0, plays: 0)].seconds += entry.seconds
            artists[artist]?.plays += entry.plays
        }
        self.songs = Self.top(songs)
        self.artists = Self.top(artists)
        self.bars = bars.map { Bar(date: $0.key, minutes: $0.value) }.sorted { $0.date < $1.date }

        let days = Set(entries.filter { $0.seconds >= 60 }.map(\.day))
        var day = days.contains(today) ? today : calendar.date(byAdding: .day, value: -1, to: today) ?? today
        while days.contains(day), let previous = calendar.date(byAdding: .day, value: -1, to: day) {
            streak += 1
            day = previous
        }
    }

    private static func top(_ rows: [String: Row]) -> [Row] {
        Array(rows.values.filter { $0.seconds >= 30 }.sorted { ($0.seconds, $1.title) > ($1.seconds, $0.title) }.prefix(10))
    }
}
