import AVFoundation
import XCTest
@testable import AURORAMusic

/// Plays `AudioGraphEngine` at normal speed without an audio device and keeps every sample
/// it outputs. Unlike a tap on the device output, this neither loses samples when the
/// engine pauses nor records dropouts of an overloaded test machine.
@MainActor
final class OutputRecorder {
    let engine: AudioGraphEngine
    let sampleRate = 48_000.0
    private(set) var samples: [Float] = []
    private var task: Task<Void, Never>?
    private static let slice: AVAudioFrameCount = 512

    init() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        engine = AudioGraphEngine { engine in
            do {
                try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: Self.slice)
            } catch {
                XCTFail("Manual rendering is unavailable: \(error)")
            }
        }
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: Self.slice))
        task = Task { [weak self] in
            let start = ContinuousClock.now
            var rendered = 0.0
            while !Task.isCancelled {
                guard let self else { return }
                let elapsed = ContinuousClock.now - start
                let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
                while rendered < seconds {
                    self.renderSlice(into: buffer)
                    rendered += Double(Self.slice) / self.sampleRate
                    // Lets the engine schedule more audio if the machine fell behind.
                    await Task.yield()
                }
                try? await Task.sleep(for: .milliseconds(4))
            }
        }
    }

    private func renderSlice(into buffer: AVAudioPCMBuffer) {
        // A paused engine outputs nothing.
        guard engine.engine.isRunning,
              (try? engine.engine.renderOffline(Self.slice, to: buffer)) == .success,
              let data = buffer.floatChannelData else { return }
        samples += UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength))
    }

    var recording: Recording { Recording(samples: samples, sampleRate: sampleRate) }

    /// Stops the output: nothing plays any more after this.
    func stop() -> Recording {
        task?.cancel()
        return recording
    }
}

struct Recording {
    let samples: [Float]
    let sampleRate: Double

    /// From the first to the last audible sample.
    var audible: ArraySlice<Float> {
        guard let first = samples.firstIndex(where: { abs($0) > 0.001 }),
              let last = samples.lastIndex(where: { abs($0) > 0.001 }) else { return [] }
        return samples[first...last]
    }

    var audibleSeconds: Double { Double(audible.count) / sampleRate }

    /// The sharpest bend of the waveform. For the low tones used here it stays near
    /// amplitude × (2πf/rate)², about 0.0002, while a click is a jump of 0.01 and more.
    var sharpestBend: Float {
        let part = Array(audible)
        guard part.count > 2 else { return 0 }
        return (2..<part.count).map { abs(part[$0] - 2 * part[$0 - 1] + part[$0 - 2]) }.max() ?? 0
    }

    /// Where the waveform bends more sharply than `limit`, in seconds from the beginning.
    func clicks(above limit: Float) -> [Double] {
        var found: [Double] = []
        for index in samples.indices.dropFirst(2)
        where abs(samples[index] - 2 * samples[index - 1] + samples[index - 2]) > limit {
            let time = Double(index) / sampleRate
            if time - (found.last ?? -1) > 0.01 { found.append(time) }
        }
        return found
    }

    /// Level of the quietest stretch of `seconds` within the audible part.
    func quietest(seconds: Double) -> Float {
        let part = audible
        let length = Int(seconds * sampleRate)
        guard part.count > length else { return 0 }
        return stride(from: part.startIndex, to: part.endIndex - length, by: length / 2)
            .map { StereoSamples.rms(part[$0..<($0 + length)]) }
            .min() ?? 0
    }

    /// The strongest of `frequencies` around a point of the audible part.
    func dominant(of frequencies: [Double], at seconds: Double) -> Double? {
        let start = audible.startIndex + Int((seconds - 0.1) * sampleRate)
        let end = start + Int(0.2 * sampleRate)
        guard start >= audible.startIndex, end <= audible.endIndex else { return nil }
        let window = samples[start..<end]
        return frequencies.max {
            StereoSamples.amplitude(of: $0, in: window, sampleRate: sampleRate)
                < StereoSamples.amplitude(of: $1, in: window, sampleRate: sampleRate)
        }
    }
}
