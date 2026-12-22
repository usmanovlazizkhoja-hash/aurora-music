import AVFoundation
import XCTest
@testable import AURORAMusic

/// Records what `AudioGraphEngine` sends to the device, after every effect.
@MainActor
final class OutputRecorder {
    /// `@unchecked Sendable`: every access holds the lock.
    private final class Storage: @unchecked Sendable {
        private let lock = NSLock()
        private var samples: [Float] = []
        private var rate = 0.0

        func append(_ buffer: AVAudioPCMBuffer) {
            guard let data = buffer.floatChannelData else { return }
            lock.lock()
            defer { lock.unlock() }
            rate = buffer.format.sampleRate
            samples += UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength))
        }

        /// Known once audio arrived: the output rate can change when the engine starts.
        var sampleRate: Double {
            lock.lock()
            defer { lock.unlock() }
            return rate
        }

        var all: [Float] {
            lock.lock()
            defer { lock.unlock() }
            return samples
        }
    }

    private let storage = Storage()
    private let node: AVAudioNode

    /// Call after the first track was loaded: the output format is known only then.
    init(_ engine: AudioGraphEngine) {
        node = engine.engine.mainMixerNode
        node.installTap(onBus: 0, bufferSize: 4_096, format: nil, block: Self.block(for: storage))
    }

    /// Made outside the main actor, because the tap runs on an audio thread.
    private nonisolated static func block(for storage: Storage) -> AVAudioNodeTapBlock {
        { buffer, _ in storage.append(buffer) }
    }

    var samples: [Float] { storage.all }

    func stop() -> Recording {
        node.removeTap(onBus: 0)
        return Recording(samples: storage.all, sampleRate: storage.sampleRate)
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
