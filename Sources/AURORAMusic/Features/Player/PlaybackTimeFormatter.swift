import Foundation

/// Formats playback positions as `m:ss` or `h:mm:ss`.
enum PlaybackTimeFormatter {
    static func string(from time: TimeInterval) -> String {
        guard time.isFinite else { return "--:--" }
        // Clamp before converting: `Int(_: Double)` traps on out-of-range values.
        let clamped = min(max(time, 0), Double(Int32.max))
        let totalSeconds = Int(clamped.rounded(.down))
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }
}
