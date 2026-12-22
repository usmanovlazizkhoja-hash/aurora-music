import MediaPlayer
import UIKit

/// `NowPlayingInfoPublishing` backed by `MPNowPlayingInfoCenter`.
///
/// Published only on state changes and seeks, not on every progress tick: the system
/// extrapolates the elapsed time from `elapsedTime` and `playbackRate`.
@MainActor
final class SystemNowPlayingInfoPublisher: NowPlayingInfoPublishing {
    private let center: MPNowPlayingInfoCenter
    /// The most recent cover, kept so that pausing or seeking does not read it again.
    private var cachedArtwork: (url: URL, artwork: MPMediaItemArtwork)?

    init(center: MPNowPlayingInfoCenter = .default()) {
        self.center = center
    }

    func publish(_ info: NowPlayingInfo?) {
        guard let info else {
            center.nowPlayingInfo = nil
            return
        }
        var values: [String: Any] = [
            MPMediaItemPropertyTitle: info.title,
            MPMediaItemPropertyArtist: info.artist,
            MPMediaItemPropertyAlbumTitle: info.album,
            MPMediaItemPropertyPlaybackDuration: info.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: info.elapsedTime,
            MPNowPlayingInfoPropertyPlaybackRate: info.playbackRate,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let url = info.artworkURL, let artwork = artwork(at: url) {
            values[MPMediaItemPropertyArtwork] = artwork
        }
        center.nowPlayingInfo = values
    }

    private func artwork(at url: URL) -> MPMediaItemArtwork? {
        if let cachedArtwork, cachedArtwork.url == url { return cachedArtwork.artwork }
        // Covers are stored at 800 pixels at most, so reading one here is quick.
        guard let image = UIImage(contentsOfFile: url.path(percentEncoded: false)) else { return nil }
        let artwork = Self.makeArtwork(image)
        cachedArtwork = (url, artwork)
        return artwork
    }

    /// `nonisolated` because MediaPlayer calls the request handler on its own queue.
    nonisolated private static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
}
