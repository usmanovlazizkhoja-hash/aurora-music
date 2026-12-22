import AVFoundation
import Observation
import SwiftData

/// Measures the loudness of library tracks in the background, one at a time.
@MainActor
@Observable
final class LoudnessAnalyzer {
    struct Measurement: Equatable, Sendable {
        let loudness: Double
        let peak: Double
    }

    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private let libraryStore: LibraryStore
    /// Tracks that cannot be measured (silent, very short or unreadable) in this launch.
    @ObservationIgnored private var skippedIDs: Set<UUID> = []
    @ObservationIgnored private var isRunning = false
    /// Called with a track's id and its new normalisation gain.
    @ObservationIgnored var onMeasured: (@MainActor (UUID, Double) -> Void)?

    init(context: ModelContext, libraryStore: LibraryStore) {
        self.context = context
        self.libraryStore = libraryStore
    }

    /// Analyses every track that has no measurement yet. Does nothing if already running;
    /// tracks added meanwhile are picked up by the running pass.
    func analyzeMissing() async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        do {
            while let track = try nextTrack() {
                let id = track.id
                let url = libraryStore.url(for: track)
                let measurement = await Task.detached(priority: .utility) { try? Self.measure(url) }.value
                // The track may have been deleted in the meantime.
                guard let measurement, let track = try self.track(id: id) else {
                    skippedIDs.insert(id)
                    continue
                }
                track.loudness = measurement.loudness
                track.peak = measurement.peak
                try context.save()
                if let gain = track.normalizationGain { onMeasured?(id, gain) }
            }
        } catch {
            AppLog.library.error("Loudness analysis stopped: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func nextTrack() throws -> Track? {
        try context.fetch(FetchDescriptor<Track>(predicate: #Predicate { $0.loudness == nil }))
            .first { !skippedIDs.contains($0.id) }
    }

    private func track(id: UUID) throws -> Track? {
        try context.fetch(FetchDescriptor<Track>(predicate: #Predicate { $0.id == id })).first
    }

    /// Returns `nil` when the file is silent or shorter than 400 ms.
    nonisolated static func measure(_ url: URL) throws -> Measurement? {
        let reader = try PCMFileReader(url: url, sampleRate: LoudnessMeter.sampleRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: reader.format, frameCapacity: 16_384),
              let samples = buffer.floatChannelData else { return nil }
        var meter = LoudnessMeter()
        while true {
            let count = try reader.read(16_384, into: buffer, at: 0)
            for frame in 0..<count { meter.add(left: samples[0][frame], right: samples[1][frame]) }
            if count < 16_384 { break }
        }
        return meter.integratedLoudness.map { Measurement(loudness: $0, peak: meter.peak) }
    }
}
