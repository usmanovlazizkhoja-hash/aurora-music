import AVFoundation
import MediaToolbox
import os

/// Equalizer, preamp, balance and a peak limiter for streams.
///
/// `AVPlayer` cannot be connected to `EffectsChain`, so its sound passes through a processing
/// tap that uses the same bands and settings.
final class StreamEffects: Sendable {
    private struct State {
        var settings = AudioSettings()
        var processor: StreamProcessor?
        var processedFrames = 0
    }

    // Held only for the length of one block, and by the interface only to copy settings.
    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    /// Frames that have passed through so far. Exposed for tests.
    var processedFrames: Int { state.withLockUnchecked { $0.processedFrames } }

    func apply(_ settings: AudioSettings) {
        state.withLockUnchecked {
            $0.settings = settings
            $0.processor?.apply(settings)
        }
    }

    func makeMix(for track: AVAssetTrack) -> AVAudioMix? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passRetained(self).toOpaque(),
            init: { _, clientInfo, storage in storage.pointee = clientInfo },
            finalize: { tap in
                Unmanaged<StreamEffects>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
            },
            prepare: { tap, _, format in StreamEffects.from(tap).prepare(format.pointee) },
            unprepare: nil,
            process: { tap, frames, _, buffers, framesOut, flagsOut in
                let status = MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut)
                guard status == noErr else { return }
                StreamEffects.from(tap).process(UnsafeMutableAudioBufferListPointer(buffers), frames: framesOut.pointee)
            }
        )
        var tap: Unmanaged<MTAudioProcessingTap>?
        let status = MTAudioProcessingTapCreate(
            kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap
        )
        guard status == noErr, let tap else {
            Unmanaged.passUnretained(self).release()
            AppLog.online.error("The equalizer could not be added to a stream: \(status)")
            return nil
        }
        let parameters = AVMutableAudioMixInputParameters(track: track)
        parameters.audioTapProcessor = tap.takeRetainedValue()
        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]
        return mix
    }

    private static func from(_ tap: MTAudioProcessingTap) -> StreamEffects {
        Unmanaged<StreamEffects>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    }

    private func prepare(_ format: AudioStreamBasicDescription) {
        let isFloat = format.mFormatFlags & kAudioFormatFlagIsFloat != 0 && format.mBitsPerChannel == 32
        state.withLockUnchecked {
            // Anything but Float32 passes through unchanged.
            $0.processor = isFloat && format.mSampleRate > 0
                ? StreamProcessor(sampleRate: format.mSampleRate, settings: $0.settings)
                : nil
        }
    }

    private func process(_ buffers: UnsafeMutableAudioBufferListPointer, frames: CMItemCount) {
        state.withLockUnchecked {
            $0.processedFrames += frames
            $0.processor?.process(buffers, frames: frames)
        }
    }
}

/// The arithmetic of `StreamEffects`: one peak filter per equalizer band.
struct StreamProcessor {
    private struct Band {
        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0

        /// The peaking filter of the "Audio EQ Cookbook" with a bandwidth of one octave.
        init(frequency: Double, gain: Double, sampleRate: Double) {
            guard gain != 0, frequency < sampleRate * 0.45 else { return }
            let amplitude = pow(10, gain / 40)
            let omega = 2 * Double.pi * frequency / sampleRate
            let alpha = sin(omega) * sinh(log(2) / 2 * omega / sin(omega))
            let a0 = 1 + alpha / amplitude
            b0 = (1 + alpha * amplitude) / a0
            b1 = -2 * cos(omega) / a0
            b2 = (1 - alpha * amplitude) / a0
            a1 = b1
            a2 = (1 - alpha / amplitude) / a0
        }
    }

    private static let ceiling = 0.98

    private let sampleRate: Double
    private var bands: [Band] = []
    private var isActive = false
    private var preamp = 1.0
    private var sides = (left: 1.0, right: 1.0)
    /// Two values per band and channel.
    private var memory = [Double](repeating: 0, count: AudioSettings.bandFrequencies.count * 2 * 2)
    private var envelope = 0.0
    private let release: Double

    init(sampleRate: Double, settings: AudioSettings) {
        self.sampleRate = sampleRate
        release = exp(-1 / (0.15 * sampleRate))
        apply(settings)
    }

    mutating func apply(_ settings: AudioSettings) {
        let equalizes = settings.isEqualizerEnabled
        bands = zip(AudioSettings.bandFrequencies, settings.bandGains).map {
            Band(frequency: $0, gain: equalizes ? $1 : 0, sampleRate: sampleRate)
        }
        preamp = equalizes ? pow(10, settings.preamp / 20) : 1
        sides = (min(1, 1 - settings.balance), min(1, 1 + settings.balance))
        isActive = equalizes || settings.balance != 0
    }

    /// Handles separate channel buffers as well as one buffer with alternating channels.
    mutating func process(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int) {
        guard isActive, let first = buffers.first else { return }
        let isInterleaved = buffers.count == 1
        let stride = isInterleaved ? max(Int(first.mNumberChannels), 1) : 1
        // Surround streams keep their other channels unchanged.
        let channels = min(isInterleaved ? stride : buffers.count, 2)
        var samples: [UnsafeMutablePointer<Float>] = []
        for channel in 0..<channels {
            guard let data = buffers[isInterleaved ? 0 : channel].mData else { return }
            samples.append(data.assumingMemoryBound(to: Float.self) + (isInterleaved ? channel : 0))
        }
        for frame in 0..<frames {
            var values = (0.0, 0.0)
            values.0 = filter(Double(samples[0][frame * stride]), channel: 0) * (channels == 2 ? sides.left : 1)
            if channels == 2 { values.1 = filter(Double(samples[1][frame * stride]), channel: 1) * sides.right }
            envelope = max(abs(values.0), abs(values.1), envelope * release)
            let gain = envelope > Self.ceiling ? Self.ceiling / envelope : 1
            samples[0][frame * stride] = Float(values.0 * gain)
            if channels == 2 { samples[1][frame * stride] = Float(values.1 * gain) }
        }
    }

    private mutating func filter(_ input: Double, channel: Int) -> Double {
        var value = input * preamp
        for index in bands.indices {
            let band = bands[index]
            let slot = (index * 2 + channel) * 2
            let output = band.b0 * value + memory[slot]
            memory[slot] = band.b1 * value - band.a1 * output + memory[slot + 1]
            memory[slot + 1] = band.b2 * value - band.a2 * output
            value = output
        }
        return value
    }
}
