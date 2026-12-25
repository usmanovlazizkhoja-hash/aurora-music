import SwiftData
import XCTest
@testable import AURORAMusic

@MainActor
final class ListeningTests: XCTestCase {
    private var container: ModelContainer!
    private var calendar = Calendar(identifier: .gregorian)
    private let start = Date(timeIntervalSince1970: 1_798_200_000)

    override func setUp() async throws {
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        container = try ModelContainer(for: ListeningEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private func entries() throws -> [ListeningEntry] {
        try container.mainContext.fetch(FetchDescriptor<ListeningEntry>(sortBy: [SortDescriptor(\.title)]))
    }

    func testOnlyMusicThatIsHeardCounts() throws {
        var song: ListeningMeter.Song? = .init(title: "A", artist: "X", duration: 60)
        let meter = ListeningMeter(context: container.mainContext, calendar: calendar) { song }
        var now = start
        func listen(_ seconds: Int) {
            meter.sample(at: now)
            for _ in 0..<(seconds / 5) { now += 5; meter.sample(at: now) }
        }
        listen(20)
        song = nil
        meter.sample(at: now) // Paused for ten minutes.
        now += 600
        song = .init(title: "A", artist: "X", duration: 60)
        listen(20)
        song = .init(title: "B", artist: "X", duration: 200)
        listen(10) // Skipped after a moment.
        now += 3_600 // The app was asleep.
        meter.sample(at: now)
        song = nil
        meter.sample(at: now)

        let entries = try entries()
        XCTAssertEqual(entries.map(\.title), ["A", "B"])
        XCTAssertEqual(entries.map(\.seconds), [40, 10])
        XCTAssertEqual(entries.map(\.plays), [1, 0])
        XCTAssertFalse(container.mainContext.hasChanges)
    }

    func testARepeatedSongCountsAgain() throws {
        let meter = ListeningMeter(context: container.mainContext, calendar: calendar) { .init(title: "A", artist: "X", duration: 60) }
        for step in 0...24 { meter.sample(at: start + Double(step) * 5) }
        XCTAssertEqual(try entries().first?.plays, 2)
    }

    func testStatisticsOfAPeriod() throws {
        let today = calendar.startOfDay(for: start)
        func entry(_ title: String, _ artist: String, daysAgo: Int, minutes: Double, plays: Int = 1, radio: Bool = false) throws -> ListeningEntry {
            let day = try XCTUnwrap(calendar.date(byAdding: .day, value: -daysAgo, to: today))
            let entry = ListeningEntry(day: day, key: title, title: title, artist: artist, isRadio: radio)
            entry.seconds = minutes * 60
            entry.plays = plays
            return entry
        }
        let entries = try [
            entry("A", "X", daysAgo: 1, minutes: 4), entry("A", "X", daysAgo: 2, minutes: 4), entry("B", "Y", daysAgo: 1, minutes: 5),
            entry("C", "x", daysAgo: 6, minutes: 3), entry("Radio", "", daysAgo: 1, minutes: 30, radio: true),
            entry("Old", "Z", daysAgo: 7, minutes: 100, plays: 9),
        ]
        let week = ListeningStatistics(entries: entries, period: .week, now: start, calendar: calendar)
        XCTAssertEqual(week.seconds, 46 * 60)
        XCTAssertEqual(week.plays, 4)
        XCTAssertEqual(week.songs.map(\.title), ["A", "B", "C"])
        XCTAssertEqual(week.artists.map(\.title.localizedLowercase), ["x", "y"])
        XCTAssertEqual(week.bars.count, 7)
        XCTAssertEqual(week.bars.map(\.minutes), [3, 0, 0, 0, 4, 39, 0])
        XCTAssertEqual(week.streak, 2)
        XCTAssertEqual(ListeningStatistics(entries: entries, period: .month, now: start, calendar: calendar).songs.first?.title, "Old")
        let year = ListeningStatistics(entries: entries, period: .year, now: start, calendar: calendar)
        XCTAssertEqual(year.bars.reduce(0) { $0 + $1.minutes }, 146, accuracy: 0.001)
        XCTAssertLessThanOrEqual(year.bars.count, 13)
    }
}
