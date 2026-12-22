import Foundation

/// Integrated loudness after ITU-R BS.1770-4 (K-weighting and two-stage gating) for
/// stereo audio at 48 kHz, plus the sample peak.
struct LoudnessMeter {
    static let sampleRate = 48_000.0

    private struct Biquad {
        let b0, b1, b2, a1, a2: Double
        var z1 = 0.0
        var z2 = 0.0

        init(b0: Double, b1: Double, b2: Double, a1: Double, a2: Double) {
            (self.b0, self.b1, self.b2, self.a1, self.a2) = (b0, b1, b2, a1, a2)
        }

        mutating func process(_ input: Double) -> Double {
            let output = b0 * input + z1
            z1 = b1 * input - a1 * output + z2
            z2 = b2 * input - a2 * output
            return output
        }
    }

    // Coefficients from the recommendation, valid at 48 kHz only.
    private static let shelf = Biquad(
        b0: 1.53512485958697, b1: -2.69169618940638, b2: 1.19839281085285,
        a1: -1.69065929318241, a2: 0.73248077421585
    )
    private static let highPass = Biquad(b0: 1, b1: -2, b2: 1, a1: -1.99004745483398, a2: 0.99007225036621)

    private var leftShelf = shelf
    private var rightShelf = shelf
    private var leftHighPass = highPass
    private var rightHighPass = highPass
    /// Mean square per 100 ms. Four neighbours form one 400 ms measurement block.
    private var steps: [Double] = []
    private var stepEnergy = 0.0
    private var stepFrames = 0
    private static let framesPerStep = 4_800

    private(set) var peak = 0.0

    mutating func add(left: Float, right: Float) {
        let left = Double(left)
        let right = Double(right)
        peak = max(peak, abs(left), abs(right))
        let weightedLeft = leftHighPass.process(leftShelf.process(left))
        let weightedRight = rightHighPass.process(rightShelf.process(right))
        stepEnergy += weightedLeft * weightedLeft + weightedRight * weightedRight
        stepFrames += 1
        if stepFrames == Self.framesPerStep {
            steps.append(stepEnergy / Double(Self.framesPerStep))
            stepEnergy = 0
            stepFrames = 0
        }
    }

    /// Loudness in LUFS, or `nil` for silence and for audio shorter than 400 ms.
    var integratedLoudness: Double? {
        guard steps.count >= 4 else { return nil }
        let blocks = (0...(steps.count - 4)).map { steps[$0..<($0 + 4)].reduce(0, +) / 4 }
        let audible = blocks.filter { Self.loudness(of: $0) > -70 }
        guard !audible.isEmpty else { return nil }
        let threshold = Self.loudness(of: Self.mean(audible)) - 10
        let gated = audible.filter { Self.loudness(of: $0) > threshold }
        return gated.isEmpty ? nil : Self.loudness(of: Self.mean(gated))
    }

    private static func mean(_ values: [Double]) -> Double {
        values.reduce(0, +) / Double(values.count)
    }

    private static func loudness(of energy: Double) -> Double {
        energy > 0 ? -0.691 + 10 * log10(energy) : -.infinity
    }
}
