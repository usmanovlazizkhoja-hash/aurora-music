import Foundation
import SwiftData

/// Records play counts and dates in the library. Driven by `PlayerController` rather
/// than by a view, so tracks that start while the app is in the background count too.
@MainActor
struct PlaybackHistoryRecorder {
    let context: ModelContext

    func recordStart(of trackID: UUID, at date: Date = .now) {
        do {
            let descriptor = FetchDescriptor<Track>(predicate: #Predicate { $0.id == trackID })
            guard let track = try context.fetch(descriptor).first else { return }
            track.playCount += 1
            track.lastPlayedAt = date
            try context.save()
        } catch {
            AppLog.library.error("Could not record playback history: \(error.localizedDescription, privacy: .public)")
        }
    }
}
