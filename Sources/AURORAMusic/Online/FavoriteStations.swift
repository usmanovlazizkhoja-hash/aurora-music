import Foundation
import Observation

/// Radio stations the user marked, kept on the device.
@MainActor
@Observable
final class FavoriteStations {
    private(set) var stations: [OnlineTrack]
    @ObservationIgnored private let defaults: UserDefaults
    private static let key = "aurora.radio.favorites"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        stations = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([OnlineTrack].self, from: $0) } ?? []
    }

    func contains(_ station: OnlineTrack) -> Bool { stations.contains { $0.id == station.id } }

    func toggle(_ station: OnlineTrack) {
        if contains(station) {
            stations.removeAll { $0.id == station.id }
        } else {
            stations.insert(station, at: 0)
        }
        do {
            defaults.set(try JSONEncoder().encode(stations), forKey: Self.key)
        } catch {
            AppLog.online.error("Could not save the stations: \(error.localizedDescription, privacy: .public)")
        }
    }
}
