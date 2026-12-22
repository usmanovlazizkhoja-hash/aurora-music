import Foundation

enum StreamEvent: Equatable, Sendable {
    case buffering
    case playing
    case progress(TimeInterval)
    /// What a radio station says it is playing.
    case announcement(String)
    case finished
    case failed
}

/// Plays one address from the internet. Separate from `PlaybackEngine`, which decodes files of
/// the library. The equalizer and balance work here too; crossfade, speed and volume levelling
/// need the whole file and do not.
@MainActor
protocol StreamEngine: AnyObject {
    var onEvent: (@MainActor (StreamEvent) -> Void)? { get set }
    var currentTime: TimeInterval { get }
    /// 0 when unknown or endless.
    var duration: TimeInterval { get }
    /// Only the equalizer, preamp and balance apply.
    var audioSettings: AudioSettings { get set }
    func load(_ url: URL)
    func play()
    func pause()
    func seek(to time: TimeInterval)
    func stop()
}
