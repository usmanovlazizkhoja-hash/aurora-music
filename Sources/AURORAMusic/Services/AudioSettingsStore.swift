import Foundation
import Observation

/// Holds the sound preferences, saves every change and passes it to the engine.
@MainActor
@Observable
final class AudioSettingsStore {
    var settings: AudioSettings {
        didSet {
            guard settings != oldValue else { return }
            save()
            onChange?(settings)
        }
    }

    /// Plays through the system's simple player instead of the audio graph. Read once at
    /// launch, so a change applies the next time the app starts.
    var usesCompatibilityPlayer: Bool {
        didSet { defaults.set(usesCompatibilityPlayer, forKey: Self.compatibilityKey) }
    }

    @ObservationIgnored var onChange: (@MainActor (AudioSettings) -> Void)?
    @ObservationIgnored private let defaults: UserDefaults
    private static let settingsKey = "aurora.audio.settings"
    private static let compatibilityKey = "aurora.audio.compatibility-player"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.data(forKey: Self.settingsKey)
        // Unreadable settings must not keep the app from starting; fall back to defaults.
        settings = saved.flatMap { try? JSONDecoder().decode(AudioSettings.self, from: $0) } ?? AudioSettings()
        usesCompatibilityPlayer = defaults.bool(forKey: Self.compatibilityKey)
    }

    private func save() {
        do {
            defaults.set(try JSONEncoder().encode(settings), forKey: Self.settingsKey)
        } catch {
            AppLog.playback.error("Could not save sound settings: \(error.localizedDescription, privacy: .public)")
        }
    }
}
