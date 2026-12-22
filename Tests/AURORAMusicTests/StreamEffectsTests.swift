import AVFAudio
import XCTest
@testable import AURORAMusic

/// Measures what the equalizer of streams does to pure tones.
final class StreamEffectsTests: XCTestCase {
    private let rate = 44_100.0

    /// Level change in decibels of a tone, per side.
    private func change(of frequency: Double, level: Float = 0.1, _ edit: (inout AudioSettings) -> Void) throws -> [Double] {
        var settings = AudioSettings()
        edit(&settings)
        var processor = StreamProcessor(sampleRate: rate, settings: settings)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100))
        buffer.frameLength = 44_100
        let data = try XCTUnwrap(buffer.floatChannelData)
        for frame in 0..<44_100 {
            let value = level * Float(sin(2 * Double.pi * frequency * Double(frame) / rate))
            data[0][frame] = value
            data[1][frame] = value
        }
        processor.process(UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList), frames: 44_100)
        // The first half is left out: the filters need a moment to settle.
        return (0..<2).map { channel in
            let peak = (22_050..<44_100).map { abs(data[channel][$0]) }.max() ?? 0
            return 20 * log10(Double(max(peak, 1e-6) / level))
        }
    }

    func testEachBandChangesItsOwnFrequency() throws {
        for (index, frequency) in AudioSettings.bandFrequencies.enumerated() {
            for gain in [-9.0, 9.0] {
                let result = try change(of: frequency) { $0.isEqualizerEnabled = true; $0.bandGains[index] = gain }
                XCTAssertEqual(result[0], gain, accuracy: 0.6, "\(frequency) Hz")
                XCTAssertEqual(result[1], result[0], accuracy: 0.001)
            }
        }
        let far = try change(of: 8_000) { $0.isEqualizerEnabled = true; $0.bandGains[1] = 9 }
        XCTAssertEqual(far[0], 0, accuracy: 0.1)
    }

    func testNothingChangesWhenTheEqualizerIsOff() throws {
        let result = try change(of: 1_000) { $0.bandGains = EqualizerPreset.bass.bandGains; $0.preamp = 6 }
        XCTAssertEqual(result, try change(of: 1_000) { _ in })
        XCTAssertEqual(result[0], 0, accuracy: 0.001)
    }

    func testBalance() throws {
        let result = try change(of: 1_000) { $0.balance = 1 }
        XCTAssertLessThan(result[0], -60)
        XCTAssertEqual(result[1], 0, accuracy: 0.001)
    }

    func testStrongBoostsDoNotClip() throws {
        let result = try change(of: 1_000, level: 0.9) {
            $0.isEqualizerEnabled = true
            $0.preamp = 12
            $0.bandGains = [Double](repeating: 12, count: 10)
        }
        XCTAssertLessThanOrEqual(0.9 * pow(10, result[0] / 20), 0.981)
    }

    func testAlternatingChannels() {
        var settings = AudioSettings()
        settings.balance = -1
        var processor = StreamProcessor(sampleRate: rate, settings: settings)
        var samples: [Float] = [0.5, 0.5, 0.25, 0.25]
        samples.withUnsafeMutableBytes { bytes in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: 2, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress
            ))
            withUnsafeMutablePointer(to: &list) {
                processor.process(UnsafeMutableAudioBufferListPointer($0), frames: 2)
            }
        }
        XCTAssertEqual(samples, [0.5, 0, 0.25, 0])
    }
}
