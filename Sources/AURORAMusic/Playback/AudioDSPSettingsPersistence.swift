import Foundation

/// Persistence boundary for user audio-processing preferences. Kept separate from
/// queue/transport persistence so a queue restore can never overwrite sound settings.
protocol AudioDSPSettingsPersisting: AnyObject {
    func load() -> AudioDSPSettings
    func save(_ settings: AudioDSPSettings)
    func reset()
}

/// Versioned UserDefaults storage. Invalid or unknown payloads fail closed to the
/// neutral profile rather than preventing the player from launching.
final class UserDefaultsAudioDSPSettingsPersistence: AudioDSPSettingsPersisting {
    private struct Snapshot: Codable {
        let version: Int
        let settings: AudioDSPSettings
    }

    private static let currentVersion = 1
    private let defaults: UserDefaults
    private let key: String

    init(defaults: UserDefaults = .standard, key: String = "aurora.audio.dsp-settings") {
        self.defaults = defaults
        self.key = key
    }

    func load() -> AudioDSPSettings {
        guard let data = defaults.data(forKey: key),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
              snapshot.version == Self.currentVersion else {
            return AudioDSPSettings()
        }
        return snapshot.settings
    }

    func save(_ settings: AudioDSPSettings) {
        let snapshot = Snapshot(version: Self.currentVersion, settings: settings)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: key)
    }

    func reset() {
        defaults.removeObject(forKey: key)
    }
}
