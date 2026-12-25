import Charts
import SwiftData
import SwiftUI

/// What was listened to, for how long, and which songs and artists most.
struct StatisticsView: View {
    @Query private var entries: [ListeningEntry]
    @State private var period = ListeningStatistics.Period.week

    var body: some View {
        let statistics = ListeningStatistics(entries: entries, period: period)
        List {
            Section {
                Picker("Period", selection: $period) {
                    Text("Week").tag(ListeningStatistics.Period.week)
                    Text("Month").tag(ListeningStatistics.Period.month)
                    Text("Year").tag(ListeningStatistics.Period.year)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            Section {
                HStack(alignment: .top) {
                    tile(Text(verbatim: Self.time(statistics.seconds)), "Listened", symbol: "headphones")
                    tile(Text(verbatim: statistics.plays.formatted()), "Songs played", symbol: "music.note")
                    tile(Text(verbatim: statistics.streak.formatted()), "Days in a row", symbol: "flame.fill")
                }
                Chart(statistics.bars) { bar in
                    BarMark(
                        x: .value("Date", bar.date, unit: period == .year ? .month : .day),
                        y: .value("Minutes", bar.minutes)
                    )
                    .foregroundStyle(LinearGradient(colors: [AuroraTheme.blue, AuroraTheme.violet], startPoint: .bottom, endPoint: .top))
                    .cornerRadius(4)
                }
                .chartYAxisLabel { Text("Minutes") }
                .frame(height: 190)
                .padding(.vertical, 6)
            } footer: {
                Text("Counted from the version that has this page. The numbers stay on this iPhone.")
            }
            .listRowBackground(AuroraTheme.surface)
            if statistics.songs.isEmpty {
                ContentUnavailableView("Nothing here yet", systemImage: "chart.bar.fill", description: Text("Play some music, and your favorites will appear here."))
                    .listRowBackground(Color.clear)
            } else {
                rows("Top songs", statistics.songs)
                if !statistics.artists.isEmpty { rows("Top artists", statistics.artists) }
            }
        }
        .scrollContentBackground(.hidden)
        .playerBarSpace()
        .background(AuroraTheme.background)
        .navigationTitle("Statistics")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func tile(_ value: Text, _ title: LocalizedStringKey, symbol: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(AuroraTheme.violet).accessibilityHidden(true)
            value.font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.6)
            Text(title).font(.caption).foregroundStyle(AuroraTheme.secondaryText).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func rows(_ title: LocalizedStringKey, _ rows: [ListeningStatistics.Row]) -> some View {
        Section(title) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                HStack(spacing: 14) {
                    Text(verbatim: "\(index + 1)").font(.headline.monospacedDigit()).foregroundStyle(AuroraTheme.violet).frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: row.title).lineLimit(1)
                        if !row.subtitle.isEmpty {
                            Text(verbatim: row.subtitle).font(.subheadline).foregroundStyle(AuroraTheme.secondaryText).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    Text(verbatim: Self.time(row.seconds)).font(.subheadline.monospacedDigit()).foregroundStyle(AuroraTheme.secondaryText)
                }
            }
        }
        .listRowBackground(AuroraTheme.surface)
    }

    static func time(_ seconds: Double) -> String {
        Duration.seconds(max(seconds, 0)).formatted(
            .units(allowed: [.hours, .minutes], width: .narrow, zeroValueUnits: .hide, fractionalPart: .hide(rounded: .down))
        )
    }
}
