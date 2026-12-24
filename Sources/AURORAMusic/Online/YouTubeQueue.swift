import Foundation
import Observation

/// The videos that YouTube's player shows one after another.
@MainActor
@Observable
final class YouTubeQueue: Identifiable {
    /// What YouTube's player reports. The numbers are those of its programming interface.
    enum Report: Equatable {
        case ready
        case state(Int)
        case error(Int)

        init?(name: String, value: Int) {
            switch name {
            case "ready": self = .ready
            case "state": self = .state(value)
            case "error": self = .error(value)
            default: return nil
            }
        }
    }

    let videos: [YouTubeVideo]
    private(set) var index: Int
    /// The current video cannot be shown inside AURORA.
    private(set) var isRefused: Bool

    init(videos: [YouTubeVideo], startingAt start: YouTubeVideo? = nil) {
        self.videos = videos
        let first = start.flatMap { videos.firstIndex(of: $0) } ?? 0
        index = first
        isRefused = videos.indices.contains(first) && !videos[first].isEmbeddable
    }

    var current: YouTubeVideo? { videos.indices.contains(index) ? videos[index] : nil }
    var canGoBack: Bool { neighbour(before: index) != nil }
    var canGoForward: Bool { neighbour(after: index) != nil }

    func show(_ video: YouTubeVideo) {
        guard let position = videos.firstIndex(of: video) else { return }
        index = position
        isRefused = !video.isEmbeddable
    }

    func next() { neighbour(after: index).map { show(videos[$0]) } }
    func previous() { neighbour(before: index).map { show(videos[$0]) } }

    func handle(_ report: Report) {
        switch report {
        case .state(0): next()
        case .error: isRefused = true
        case .ready, .state: break
        }
    }

    private func neighbour(after index: Int) -> Int? {
        videos.indices.first { $0 > index && videos[$0].isEmbeddable }
    }

    private func neighbour(before index: Int) -> Int? {
        videos.indices.last { $0 < index && videos[$0].isEmbeddable }
    }
}
