import AVFoundation
import XCTest
@testable import AURORAMusic

/// Stereo samples used to inspect what the audio code produced.
struct StereoSamples {
    var left: [Float] = []
    var right: [Float] = []

    mutating func append(_ buffer: AVAudioPCMBuffer) {
        guard let data = buffer.floatChannelData else { return }
        let count = Int(buffer.frameLength)
        left += UnsafeBufferPointer(start: data[0], count: count)
        right += UnsafeBufferPointer(start: data[1], count: count)
    }

    static func rms(_ samples: ArraySlice<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        return (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
    }

    /// Amplitude of one frequency, measured with a Fourier sum.
    static func amplitude(of frequency: Double, in samples: ArraySlice<Float>, sampleRate: Double) -> Double {
        var real = 0.0
        var imaginary = 0.0
        for (index, sample) in samples.enumerated() {
            let angle = 2 * Double.pi * frequency * Double(index) / sampleRate
            real += Double(sample) * cos(angle)
            imaginary += Double(sample) * sin(angle)
        }
        return 2 * (real * real + imaginary * imaginary).squareRoot() / Double(samples.count)
    }
}

/// Writes a 32-bit float WAV file, so that values are read back exactly.
func writeWAV(
    to url: URL,
    seconds: Double,
    sampleRate: Double = 44_100,
    channels: AVAudioChannelCount = 2,
    sample: (_ time: Double) -> Float
) throws {
    let file = try AVAudioFile(forWriting: url, settings: [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: sampleRate,
        AVNumberOfChannelsKey: channels,
        AVLinearPCMBitDepthKey: 32,
        AVLinearPCMIsFloatKey: true,
    ])
    let frames = AVAudioFrameCount((seconds * sampleRate).rounded())
    let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames))
    buffer.frameLength = frames
    let data = try XCTUnwrap(buffer.floatChannelData)
    for frame in 0..<Int(frames) {
        let value = sample(Double(frame) / sampleRate)
        for channel in 0..<Int(channels) { data[channel][frame] = value }
    }
    try file.write(from: buffer)
}

/// Renders until the stream ends, always announcing `upcoming` until it was reached.
func renderAll(
    _ renderer: TrackRenderer,
    upcoming: PlayableTrack?,
    settings: AudioSettings = AudioSettings(),
    epoch: Int = 0,
    toleratingErrors: Bool = false
) async throws -> (samples: StereoSamples, transitionFrames: [Int]) {
    var samples = StereoSamples()
    var transitions: [Int] = []
    var upcoming = upcoming
    // The limit turns an endless stream into a test failure.
    for _ in 0..<2_000 {
        let rendered: RenderedBlock?
        do {
            rendered = try await renderer.nextBlock(upcoming: upcoming, settings: settings, epoch: epoch)
        } catch where toleratingErrors {
            return (samples, transitions)
        }
        let block = try XCTUnwrap(rendered)
        if let transition = block.transition {
            transitions.append(samples.left.count + transition.frameOffset)
            upcoming = nil
        }
        samples.append(block.buffer)
        if block.isLast { return (samples, transitions) }
    }
    XCTFail("The stream never ended")
    return (samples, transitions)
}
