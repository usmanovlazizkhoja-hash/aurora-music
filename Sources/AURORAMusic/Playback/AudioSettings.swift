import Foundation

/// The user's sound preferences. Value-only, so it can cross actors freely.
struct AudioSettings: Codable, Equatable, Sendable {
    /// Centre frequencies of the ten equalizer bands, one octave apart.
    static let bandFrequencies: [Double] = [32, 64, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000]
    static let gainRange: ClosedRange<Double> = -12...12
    static let crossfadeRange: ClosedRange<Double> = 0...12

    var isEqualizerEnabled = false
    /// One gain in decibels per entry of `bandFrequencies`.
    var bandGains = [Double](repeating: 0, count: bandFrequencies.count)
    var preamp = 0.0
    /// -1 is fully left, 1 fully right.
    var balance = 0.0
    /// 0 plays tracks back to back without a gap.
    var crossfadeSeconds = 0.0
    /// Plays every analysed track at a similar loudness.
    var normalizesVolume = true

    /// Free filters, usually a correction for the user's headphones.
    var precise = PreciseEqualizer()

    init() {}

    private enum CodingKeys: String, CodingKey {
        case isEqualizerEnabled, bandGains, preamp, balance, crossfadeSeconds, normalizesVolume, precise
    }

    /// Missing values take their defaults, so settings saved by another version still load.
    /// Values outside the supported ranges are clamped.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        isEqualizerEnabled = try values.decodeIfPresent(Bool.self, forKey: .isEqualizerEnabled) ?? false
        normalizesVolume = try values.decodeIfPresent(Bool.self, forKey: .normalizesVolume) ?? true
        preamp = Self.clamp(try values.decodeIfPresent(Double.self, forKey: .preamp) ?? 0, to: Self.gainRange)
        balance = Self.clamp(try values.decodeIfPresent(Double.self, forKey: .balance) ?? 0, to: -1...1)
        crossfadeSeconds = Self.clamp(
            try values.decodeIfPresent(Double.self, forKey: .crossfadeSeconds) ?? 0,
            to: Self.crossfadeRange
        )
        precise = (try values.decodeIfPresent(PreciseEqualizer.self, forKey: .precise) ?? PreciseEqualizer()).normalized
        let gains = try values.decodeIfPresent([Double].self, forKey: .bandGains) ?? []
        if gains.count == Self.bandFrequencies.count {
            bandGains = gains.map { Self.clamp($0, to: Self.gainRange) }
        }
    }

    private static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

enum EqualizerPreset: String, CaseIterable, Identifiable {
    case flat, bass, treble, vocal, rock, electronic, acoustic, quiet

    var id: Self { self }

    var title: String {
        switch self {
        case .flat: String(localized: "Flat")
        case .bass: String(localized: "More bass")
        case .treble: String(localized: "More treble")
        case .vocal: String(localized: "Vocals")
        case .rock: String(localized: "Rock")
        case .electronic: String(localized: "Electronic")
        case .acoustic: String(localized: "Acoustic")
        case .quiet: String(localized: "Quiet listening")
        }
    }

    var bandGains: [Double] {
        switch self {
        case .flat: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        case .bass: [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]
        case .treble: [0, 0, 0, 0, 0, 1, 2, 4, 5, 6]
        case .vocal: [-3, -2, -1, 1, 3, 4, 4, 2, 0, -1]
        case .rock: [4, 3, 2, 0, -1, -1, 1, 3, 4, 4]
        case .electronic: [5, 4, 1, 0, -2, 1, 1, 2, 4, 5]
        case .acoustic: [3, 3, 2, 1, 1, 1, 2, 3, 2, 1]
        case .quiet: [6, 4, 2, 0, -1, 0, 1, 2, 4, 5]
        }
    }

    /// The preset that matches `gains` exactly, if any.
    static func matching(_ gains: [Double]) -> EqualizerPreset? {
        allCases.first { $0.bandGains == gains }
    }
}
