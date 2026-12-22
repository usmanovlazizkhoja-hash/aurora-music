import AVFoundation

/// A block of finished PCM, ready to be scheduled.
///
/// `@unchecked Sendable` is sound because the renderer creates the buffer, hands it over
/// and keeps no reference to it.
struct RenderedBlock: @unchecked Sendable {
    /// The point inside a block where the next track starts to be heard.
    struct Transition {
        let track: PlayableTrack
        let frameOffset: Int
        let duration: TimeInterval
    }

    let buffer: AVAudioPCMBuffer
    let transition: Transition?
    /// `true` when nothing follows this block.
    let isLast: Bool
}

/// Turns a sequence of tracks into one continuous PCM stream.
///
/// Joining happens on samples, before anything is scheduled: consecutive tracks are
/// written to the same block with no gap, or overlapped for a crossfade. Loudness
/// normalisation is applied here too, because it differs from track to track.
actor TrackRenderer {
    private struct Source {
        let track: PlayableTrack
        let reader: PCMFileReader

        var remainingFrames: Int64 { max(reader.totalFrames - reader.position, 0) }
    }

    /// The stream is always stereo Float32 at this rate.
    nonisolated let sampleRate: Double
    nonisolated let firstTrackDuration: TimeInterval

    static let blockFrames = 8_192

    private let format: AVAudioFormat
    private var current: Source
    private var next: Source?
    /// The outgoing track of a crossfade in progress, with the fade's position and length.
    private var fade: (outgoing: Source, position: Int, length: Int)?
    /// Frames left of the short fade-in that avoids a click when starting inside a track.
    private var fadeInRemaining = 0
    private static let fadeInFrames = 256
    /// An upcoming track that could not be opened; it is not tried again for this stream.
    private var unreadableID: UUID?
    /// Identifies the stream since the last `restart`. Requests for an older one are stale.
    private var epoch = 0

    init(track: PlayableTrack) throws {
        let reader = try PCMFileReader(
            url: track.fileURL,
            sampleRate: PCMFileReader.preferredSampleRate(for: track.fileURL)
        )
        format = reader.format
        sampleRate = reader.format.sampleRate
        firstTrackDuration = reader.duration
        current = Source(track: track, reader: reader)
    }

    /// Continues with `track` at `time`, discarding everything rendered ahead.
    func restart(with track: PlayableTrack, at time: TimeInterval, epoch: Int) throws {
        guard epoch > self.epoch else { return }
        self.epoch = epoch
        fade = nil
        next = nil
        unreadableID = nil
        if current.track.id != track.id {
            current = try open(track)
        }
        current.reader.seek(to: Int64(time * format.sampleRate))
        fadeInRemaining = time > 0 ? Self.fadeInFrames : 0
    }

    /// Renders the next block, or returns `nil` if `epoch` is stale.
    ///
    /// - Parameter upcoming: The track that follows the current one. It may change
    ///   between calls until the transition to it has been rendered.
    func nextBlock(upcoming: PlayableTrack?, settings: AudioSettings, epoch: Int) throws -> RenderedBlock? {
        guard epoch == self.epoch else { return nil }
        prepare(upcoming)

        let capacity = Self.blockFrames
        guard let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(capacity)),
              let scratch = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(capacity)) else {
            throw PlaybackError.playbackStartFailed
        }
        var filled = 0
        var transition: RenderedBlock.Transition?
        var isLast = false

        while filled < capacity {
            if fade != nil {
                filled += renderFade(into: block, scratch: scratch, at: filled, limit: capacity - filled, settings: settings)
                continue
            }

            let fadeFrames = crossfadeFrames(settings: settings)
            let framesBeforeFade = fadeFrames > 0 ? current.remainingFrames - fadeFrames : Int64.max
            if framesBeforeFade <= 0, let incoming = next {
                let length = Int(min(fadeFrames, current.remainingFrames))
                transition = makeTransition(to: incoming, at: filled)
                fade = (outgoing: current, position: 0, length: length)
                current = incoming
                next = nil
                continue
            }

            let wanted = Int(min(Int64(capacity - filled), framesBeforeFade))
            let read: Int
            do {
                read = try current.reader.read(wanted, into: block, at: filled)
            } catch {
                // The rest of a damaged track is skipped. Without a next track, deliver what
                // was rendered so far; the following call then reports the error.
                AppLog.playback.error("A track is damaged: \(error.localizedDescription, privacy: .public)")
                if next != nil {
                    read = 0
                } else if filled > 0 || transition != nil {
                    break
                } else {
                    throw error
                }
            }
            applyGain(of: current.track, settings: settings, to: block, at: filled, count: read)
            applyFadeIn(to: block, at: filled, count: read)
            filled += read
            if read < wanted {
                guard let incoming = next else {
                    isLast = true
                    break
                }
                transition = makeTransition(to: incoming, at: filled)
                current = incoming
                next = nil
            }
        }

        block.frameLength = AVAudioFrameCount(filled)
        return RenderedBlock(buffer: block, transition: transition, isLast: isLast)
    }

    private func open(_ track: PlayableTrack) throws -> Source {
        Source(track: track, reader: try PCMFileReader(url: track.fileURL, sampleRate: format.sampleRate))
    }

    private func prepare(_ upcoming: PlayableTrack?) {
        guard next?.track != upcoming else { return }
        next = nil
        guard let upcoming, upcoming.id != unreadableID else { return }
        do {
            next = try open(upcoming)
        } catch {
            // The stream simply ends after the current track. The controller then loads
            // the track itself and deals with the failure.
            unreadableID = upcoming.id
            AppLog.playback.error("Could not prepare the next track: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func makeTransition(to source: Source, at offset: Int) -> RenderedBlock.Transition {
        RenderedBlock.Transition(track: source.track, frameOffset: offset, duration: source.reader.duration)
    }

    /// Tracks of one album are never crossfaded: many albums run on from track to track.
    private func crossfadeFrames(settings: AudioSettings) -> Int64 {
        guard let next, settings.crossfadeSeconds > 0 else { return 0 }
        let isSameAlbum = next.track.album == current.track.album
            && next.track.artist == current.track.artist
            && next.track.album != Track.localizedUnknownAlbum
        guard !isSameAlbum else { return 0 }
        let requested = Int64(settings.crossfadeSeconds * format.sampleRate)
        // Short tracks keep at least half of their length outside the overlap.
        return min(requested, current.reader.totalFrames / 2, next.reader.totalFrames / 2)
    }

    /// Mixes the outgoing and incoming tracks with an equal-power curve.
    private func renderFade(
        into block: AVAudioPCMBuffer,
        scratch: AVAudioPCMBuffer,
        at offset: Int,
        limit: Int,
        settings: AudioSettings
    ) -> Int {
        guard var fade, let mixed = block.floatChannelData, let outgoing = scratch.floatChannelData else { return 0 }
        let count = min(limit, fade.length - fade.position)
        guard count > 0 else {
            self.fade = nil
            return 0
        }
        // A damaged track is silent for the rest of the fade and then skipped.
        let incomingCount = (try? current.reader.read(count, into: block, at: offset)) ?? 0
        applyGain(of: current.track, settings: settings, to: block, at: offset, count: incomingCount)
        let outgoingCount = (try? fade.outgoing.reader.read(count, into: scratch, at: 0)) ?? 0
        applyGain(of: fade.outgoing.track, settings: settings, to: scratch, at: 0, count: outgoingCount)

        for frame in 0..<count {
            let angle = Float(fade.position + frame) / Float(fade.length) * .pi / 2
            for channel in 0..<2 {
                let rising = frame < incomingCount ? mixed[channel][offset + frame] * sin(angle) : 0
                let falling = frame < outgoingCount ? outgoing[channel][frame] * cos(angle) : 0
                mixed[channel][offset + frame] = rising + falling
            }
        }
        fade.position += count
        self.fade = fade.position < fade.length ? fade : nil
        return count
    }

    private func applyFadeIn(to buffer: AVAudioPCMBuffer, at offset: Int, count: Int) {
        guard fadeInRemaining > 0, let samples = buffer.floatChannelData else { return }
        let frames = min(count, fadeInRemaining)
        for frame in 0..<frames {
            let gain = Float(Self.fadeInFrames - fadeInRemaining + frame) / Float(Self.fadeInFrames)
            for channel in 0..<2 { samples[channel][offset + frame] *= gain }
        }
        fadeInRemaining -= frames
    }

    private func applyGain(
        of track: PlayableTrack,
        settings: AudioSettings,
        to buffer: AVAudioPCMBuffer,
        at offset: Int,
        count: Int
    ) {
        guard settings.normalizesVolume, let decibels = track.normalizationGain, decibels != 0,
              let samples = buffer.floatChannelData else { return }
        let gain = Float(pow(10, decibels / 20))
        for channel in 0..<2 {
            for frame in offset..<(offset + count) { samples[channel][frame] *= gain }
        }
    }
}
