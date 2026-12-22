import Foundation
import OSLog

/// Unified-logging categories. Use these instead of `print` so messages are filterable
/// in Console.app and carry privacy redaction.
enum AppLog {
    private static let subsystem = Bundle.main.bundleIdentifier ?? "AURORAMusic"

    static let playback = Logger(subsystem: subsystem, category: "Playback")
    static let audioSession = Logger(subsystem: subsystem, category: "AudioSession")
    static let library = Logger(subsystem: subsystem, category: "Library")
    static let online = Logger(subsystem: subsystem, category: "Online")
}
