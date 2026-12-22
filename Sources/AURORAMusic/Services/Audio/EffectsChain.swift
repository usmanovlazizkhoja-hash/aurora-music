import AVFoundation

/// Speed, equalizer, limiter and balance, connected between the players and the
/// engine's main mixer. Parameters can change while audio is playing.
@MainActor
final class EffectsChain {
    private let timePitch = AVAudioUnitTimePitch()
    private let equalizer = AVAudioUnitEQ(numberOfBands: AudioSettings.bandFrequencies.count)
    /// Keeps equalizer boosts and overlapping tracks from clipping.
    private let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: kAudioUnitSubType_PeakLimiter,
        componentManufacturer: kAudioUnitManufacturer_Apple,
        componentFlags: 0,
        componentFlagsMask: 0
    ))
    private let balanceMixer = AVAudioMixerNode()

    private var nodes: [AVAudioNode] { [timePitch, equalizer, limiter, balanceMixer] }

    init() {
        for (band, frequency) in zip(equalizer.bands, AudioSettings.bandFrequencies) {
            band.filterType = .parametric
            band.frequency = Float(frequency)
            band.bandwidth = 1
            band.bypass = false
        }
    }

    func attach(to engine: AVAudioEngine) {
        nodes.forEach(engine.attach)
    }

    /// Speed changes are part of the chain only when needed: even when bypassed, the unit
    /// delays the sound by about 75 ms and recovers badly when the device is overloaded.
    /// Connect again after `setRate(_:)` crossed normal speed.
    func connect(_ source: AVAudioNode, in engine: AVAudioEngine, format: AVAudioFormat) {
        var previous = source
        engine.disconnectNodeInput(timePitch)
        engine.disconnectNodeOutput(timePitch)
        for node in nodes where node !== timePitch || timePitch.rate != 1 {
            engine.connect(previous, to: node, format: format)
            previous = node
        }
        engine.connect(previous, to: engine.mainMixerNode, format: format)
    }

    func apply(_ settings: AudioSettings) {
        equalizer.bypass = !settings.isEqualizerEnabled
        equalizer.globalGain = Float(settings.preamp)
        for (band, gain) in zip(equalizer.bands, settings.bandGains) {
            band.gain = Float(gain)
        }
        balanceMixer.pan = Float(settings.balance)
    }

    func setRate(_ rate: Float) {
        timePitch.rate = rate
    }
}
