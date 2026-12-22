import Foundation

/// Errors surfaced by the playback layer. Associated values are strings (not `Error`)
/// so the type stays `Equatable` and `Sendable`.
enum PlaybackError: Error, Equatable, Sendable {
    /// The track's audio file does not exist in the library folder.
    case fileNotFound(fileName: String)
    /// The file exists but the current playback engine could not open or prepare it.
    /// This does not distinguish "unsupported format" from "corrupt file".
    case cannotOpenFile(fileName: String, reason: String)
    /// `AVAudioSession` could not be configured or activated (for example, because a
    /// higher-priority session such as a phone call is active).
    case sessionActivationFailed(reason: String)
    /// The engine had a loaded file but refused to start playback.
    case playbackStartFailed
    /// Decoding failed or stopped unexpectedly during playback.
    case decodingFailed(reason: String)
}

extension PlaybackError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .fileNotFound:
            return String(localized: "The audio file for this track could not be found in your library.")
        case let .cannotOpenFile(_, reason):
            return String(localized: "This file could not be opened by the current playback engine. \(reason)")
        case let .sessionActivationFailed(reason):
            return String(localized: "Audio playback could not start because the audio session is unavailable. \(reason)")
        case .playbackStartFailed:
            return String(localized: "Playback could not be started.")
        case let .decodingFailed(reason):
            return String(localized: "Playback stopped because the audio could not be decoded. \(reason)")
        }
    }
}
