import Foundation

/// Filters with a freely chosen frequency, gain and width, on top of the ten fixed bands.
/// Used for the corrections made for particular headphones.
struct PreciseEqualizer: Codable, Equatable, Sendable {
    struct Filter: Codable, Equatable, Identifiable, Sendable {
        enum Kind: String, Codable, CaseIterable, Sendable { case peak, lowShelf, highShelf }

        var id = UUID()
        var kind = Kind.peak
        /// Hertz.
        var frequency = 1_000.0
        /// Decibels.
        var gain = 0.0
        /// Quality: the higher, the narrower.
        var q = 1.0
    }

    static let maximumFilters = 10
    static let frequencyRange: ClosedRange<Double> = 20...20_000
    static let gainRange: ClosedRange<Double> = -20...20
    static let qRange: ClosedRange<Double> = 0.2...10
    static let preampRange: ClosedRange<Double> = -20...12

    var isEnabled = false
    /// The headphones the filters were made for, and who measured them.
    var headphones: String?
    var source: String?
    var preamp = 0.0
    var filters: [Filter] = []

    var canAddFilter: Bool { filters.count < Self.maximumFilters }

    /// Values outside the supported ranges are clamped, surplus filters dropped.
    var normalized: PreciseEqualizer {
        var result = self
        result.preamp = Self.clamp(preamp, to: Self.preampRange)
        result.filters = filters.prefix(Self.maximumFilters).map {
            var filter = $0
            filter.frequency = Self.clamp(filter.frequency, to: Self.frequencyRange)
            filter.gain = Self.clamp(filter.gain, to: Self.gainRange)
            filter.q = Self.clamp(filter.q, to: Self.qRange)
            return filter
        }
        return result
    }

    private static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : range.lowerBound
    }

    /// Decibels at a frequency, preamp included.
    func level(at frequency: Double, sampleRate: Double = 48_000) -> Double {
        filters.reduce(preamp) { $0 + Biquad($1, sampleRate: sampleRate).level(at: frequency, sampleRate: sampleRate) }
    }
}

extension PreciseEqualizer {
    /// Reads the text format of Equalizer APO, which AutoEq and other collections use:
    /// `Preamp: -6.0 dB` and `Filter 1: ON PK Fc 105 Hz Gain 2.6 dB Q 0.70`.
    init?(text: String) {
        var filters: [Filter] = []
        var preamp = 0.0
        for line in text.split(whereSeparator: \.isNewline) {
            let words = line.split(whereSeparator: \.isWhitespace).map { String($0) }
            func number(after word: String) -> Double? {
                guard let index = words.firstIndex(where: { $0.caseInsensitiveCompare(word) == .orderedSame }),
                      words.indices.contains(index + 1) else { return nil }
                return Double(words[index + 1])
            }
            if let value = number(after: "Preamp:") { preamp = value }
            guard words.contains("ON"), let frequency = number(after: "Fc"), let gain = number(after: "Gain") else { continue }
            let kind: Filter.Kind
            if words.contains("PK") {
                kind = .peak
            } else if words.contains("LSC") || words.contains("LS") {
                kind = .lowShelf
            } else if words.contains("HSC") || words.contains("HS") {
                kind = .highShelf
            } else {
                continue
            }
            filters.append(Filter(kind: kind, frequency: frequency, gain: gain, q: number(after: "Q") ?? 0.707))
        }
        guard !filters.isEmpty else { return nil }
        self = PreciseEqualizer(isEnabled: true, preamp: preamp, filters: filters).normalized
    }
}

/// One second-order filter from the "Audio EQ Cookbook" by Robert Bristow-Johnson.
struct Biquad: Sendable {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0

    init(_ filter: PreciseEqualizer.Filter, sampleRate: Double) {
        let omega = 2 * Double.pi * filter.frequency / sampleRate
        self.init(kind: filter.kind, frequency: filter.frequency, gain: filter.gain, alpha: sin(omega) / (2 * filter.q), sampleRate: sampleRate)
    }

    /// A peak with a bandwidth of one octave.
    init(octaveAt frequency: Double, gain: Double, sampleRate: Double) {
        let omega = 2 * Double.pi * frequency / sampleRate
        let alpha = sin(omega) * sinh(log(2) / 2 * omega / sin(omega))
        self.init(kind: .peak, frequency: frequency, gain: gain, alpha: alpha, sampleRate: sampleRate)
    }

    private init(kind: PreciseEqualizer.Filter.Kind, frequency: Double, gain: Double, alpha: Double, sampleRate: Double) {
        guard gain != 0, frequency < sampleRate * 0.45 else { return }
        let a = pow(10, gain / 40)
        let cosine = cos(2 * Double.pi * frequency / sampleRate)
        let a0: Double
        switch kind {
        case .peak:
            a0 = 1 + alpha / a
            b0 = 1 + alpha * a
            b1 = -2 * cosine
            b2 = 1 - alpha * a
            a1 = -2 * cosine
            a2 = 1 - alpha / a
        case .lowShelf, .highShelf:
            let sign = kind == .lowShelf ? 1.0 : -1.0
            let slope = 2 * a.squareRoot() * alpha
            a0 = (a + 1) + sign * (a - 1) * cosine + slope
            b0 = a * ((a + 1) - sign * (a - 1) * cosine + slope)
            b1 = sign * 2 * a * ((a - 1) - sign * (a + 1) * cosine)
            b2 = a * ((a + 1) - sign * (a - 1) * cosine - slope)
            a1 = sign * -2 * ((a - 1) + sign * (a + 1) * cosine)
            a2 = (a + 1) + sign * (a - 1) * cosine - slope
        }
        b0 /= a0
        b1 /= a0
        b2 /= a0
        a1 /= a0
        a2 /= a0
    }

    /// Decibels at a frequency.
    func level(at frequency: Double, sampleRate: Double) -> Double {
        let omega = 2 * Double.pi * frequency / sampleRate
        func power(_ c0: Double, _ c1: Double, _ c2: Double) -> Double {
            let real = c0 + c1 * cos(omega) + c2 * cos(2 * omega)
            let imaginary = c1 * sin(omega) + c2 * sin(2 * omega)
            return real * real + imaginary * imaginary
        }
        return 10 * log10(max(power(b0, b1, b2), 1e-12) / max(power(1, a1, a2), 1e-12))
    }
}
