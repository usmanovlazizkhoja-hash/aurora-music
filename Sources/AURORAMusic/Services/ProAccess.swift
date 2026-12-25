import Foundation
import Observation

/// Whether the functions of AURORA Pro are on. There is no purchase yet: while Pro is being
/// tested, everybody can switch it on and off to compare both versions.
@MainActor
@Observable
final class ProAccess {
    var isOn: Bool {
        didSet {
            guard isOn != oldValue else { return }
            defaults.set(isOn, forKey: Self.key)
            onChange?()
        }
    }

    @ObservationIgnored var onChange: (@MainActor () -> Void)?
    @ObservationIgnored private let defaults: UserDefaults
    private static let key = "aurora.pro.on"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isOn = defaults.bool(forKey: Self.key)
    }
}

extension AudioSettings {
    /// What the player really uses. The user's choices stay saved and come back with Pro.
    func available(withPro isPro: Bool) -> AudioSettings {
        guard !isPro else { return self }
        var free = self
        free.crossfadeSeconds = 0
        free.normalizesVolume = false
        free.precise.isEnabled = false
        return free
    }
}
