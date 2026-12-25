import Foundation
import SwiftData

@Model
final class Playlist {
    @Attribute(.unique) var id: UUID
    var name: String
    var createdAt: Date
    /// Membership only: SwiftData does not keep the order of to-many relationships.
    /// Read `orderedTracks` and change membership through the methods below.
    @Relationship(deleteRule: .nullify, inverse: \Track.playlists) var tracks: [Track]
    var trackOrder: [UUID] = []

    init(id: UUID = UUID(), name: String, createdAt: Date = .now, tracks: [Track] = []) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.createdAt = createdAt
        self.tracks = tracks
        self.trackOrder = tracks.map(\.id)
    }

    /// Tracks in the user's order. Tracks missing from `trackOrder` (playlists created
    /// before it existed) follow at the end, oldest first.
    var orderedTracks: [Track] {
        let positions = Dictionary(
            trackOrder.enumerated().map { ($0.element, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )
        return tracks.sorted { lhs, rhs in
            let left = positions[lhs.id] ?? Int.max
            let right = positions[rhs.id] ?? Int.max
            return left == right ? lhs.dateAdded < rhs.dateAdded : left < right
        }
    }

    func contains(_ track: Track) -> Bool {
        tracks.contains { $0.id == track.id }
    }

    func add(_ track: Track) {
        guard !contains(track) else { return }
        let order = orderedTracks.map(\.id) + [track.id]
        tracks.append(track)
        trackOrder = order
    }

    /// Adds a downloaded song at its place in `order`, a list of `onlineID`s: songs of a
    /// playlist arrive in any order.
    func add(_ track: Track, following order: [String]) {
        guard !contains(track) else { return }
        func place(_ track: Track) -> Int { track.onlineID.flatMap { order.firstIndex(of: $0) } ?? .max }
        let present = orderedTracks
        let own = place(track)
        let position = present.firstIndex { place($0) > own } ?? present.count
        var ids = present.map(\.id)
        ids.insert(track.id, at: position)
        tracks.append(track)
        trackOrder = ids
    }

    /// Puts `replacement` where `track` was, or only removes `track` if it is here already.
    func replace(_ track: Track, with replacement: Track) {
        guard contains(track) else { return }
        let isPresent = contains(replacement)
        let order = orderedTracks.map(\.id)
        tracks.removeAll { $0.id == track.id }
        if !isPresent { tracks.append(replacement) }
        trackOrder = order.compactMap { $0 == track.id ? (isPresent ? nil : replacement.id) : $0 }
    }

    /// `offsets` refer to `orderedTracks`.
    func removeTracks(at offsets: IndexSet) {
        let ordered = orderedTracks
        let removed = Set(offsets.filter { ordered.indices.contains($0) }.map { ordered[$0].id })
        tracks.removeAll { removed.contains($0.id) }
        trackOrder = ordered.map(\.id).filter { !removed.contains($0) }
    }

    /// Offsets follow the `onMove` convention and refer to `orderedTracks`.
    func moveTracks(from source: IndexSet, to destination: Int) {
        var order = orderedTracks.map(\.id)
        let moving = source.map { order[$0] }
        let insertion = destination - source.filter { $0 < destination }.count
        for index in source.sorted(by: >) { order.remove(at: index) }
        order.insert(contentsOf: moving, at: insertion)
        trackOrder = order
    }
}
