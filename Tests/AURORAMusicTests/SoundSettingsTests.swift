import AVFoundation
import XCTest
@testable import AURORAMusic

@MainActor
final class SoundSettingsTests: XCTestCase {
    private func makeDefaults() throws -> UserDefaults {
        let name = "SoundSettings-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    func testSettingsAreSavedAndReported() throws {
        let defaults = try makeDefaults()
        let store = AudioSettingsStore(defaults: defaults)
        XCTAssertEqual(store.settings, AudioSettings())
        var reported: [AudioSettings] = []
        store.onChange = { reported.append($0) }

        store.settings.isEqualizerEnabled = true
        store.settings.bandGains = EqualizerPreset.rock.bandGains
        store.usesCompatibilityPlayer = true

        XCTAssertEqual(reported.count, 2)
        let reloaded = AudioSettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.settings, store.settings)
        XCTAssertTrue(reloaded.usesCompatibilityPlayer)
    }

    func testIncompleteAndInvalidSavedValuesAreRepaired() throws {
        let json = Data(#"{"preamp": 90, "bandGains": [1, 2], "crossfadeSeconds": -3}"#.utf8)
        let settings = try JSONDecoder().decode(AudioSettings.self, from: json)
        XCTAssertEqual(settings.preamp, 12)
        XCTAssertEqual(settings.crossfadeSeconds, 0)
        XCTAssertEqual(settings.bandGains, AudioSettings().bandGains)
        XCTAssertTrue(settings.normalizesVolume)
    }

    func testProFunctionsStaySilentWithoutPro() throws {
        var settings = AudioSettings()
        settings.isEqualizerEnabled = true
        settings.bandGains = EqualizerPreset.bass.bandGains
        settings.crossfadeSeconds = 6
        settings.precise.isEnabled = true
        let free = settings.available(withPro: false)
        XCTAssertEqual(free.crossfadeSeconds, 0)
        XCTAssertFalse(free.normalizesVolume)
        XCTAssertFalse(free.precise.isEnabled)
        XCTAssertTrue(free.isEqualizerEnabled)
        XCTAssertEqual(free.bandGains, settings.bandGains)
        XCTAssertEqual(settings.available(withPro: true), settings)
    }

    @MainActor
    func testProIsOffAtFirstAndTheChoiceIsKept() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "Pro-\(UUID().uuidString)"))
        let pro = ProAccess(defaults: defaults)
        XCTAssertFalse(pro.isOn)
        var changes = 0
        pro.onChange = { changes += 1 }
        pro.isOn = true
        XCTAssertEqual(changes, 1)
        XCTAssertTrue(ProAccess(defaults: defaults).isOn)
    }

    func testPresetsFitTheEqualizer() {
        for preset in EqualizerPreset.allCases {
            XCTAssertEqual(preset.bandGains.count, AudioSettings.bandFrequencies.count)
            XCTAssertTrue(preset.bandGains.allSatisfy(AudioSettings.gainRange.contains))
            XCTAssertEqual(EqualizerPreset.matching(preset.bandGains), preset)
        }
    }

    // MARK: - Effects, rendered offline through the graph used for playback

    private func render(_ settings: AudioSettings, frequency: Double, level: Float = 0.1) throws -> StereoSamples {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let engine = AVAudioEngine()
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4_096)
        let player = AVAudioPlayerNode()
        let effects = EffectsChain()
        engine.attach(player)
        effects.attach(to: engine)
        effects.connect(player, in: engine, format: format)
        effects.setRate(1)
        effects.apply(settings)
        try engine.start()
        defer { engine.stop() }

        let source = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100))
        source.frameLength = 44_100
        let data = try XCTUnwrap(source.floatChannelData)
        for frame in 0..<44_100 {
            let value = level * Float(sin(2 * Double.pi * frequency * Double(frame) / 44_100))
            data[0][frame] = value
            data[1][frame] = value
        }
        player.scheduleBuffer(source, completionHandler: nil)
        player.play()

        var samples = StereoSamples()
        let output = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_096))
        while samples.left.count < 40_000 {
            guard try engine.renderOffline(4_096, to: output) == .success else { break }
            samples.append(output)
        }
        XCTAssertGreaterThanOrEqual(samples.left.count, 40_000)
        return samples
    }

    /// Level change in decibels once the filters have settled.
    private func change(_ settings: AudioSettings, frequency: Double) throws -> Double {
        let samples = try render(settings, frequency: frequency)
        let level = StereoSamples.amplitude(of: frequency, in: samples.left[20_000..<37_640], sampleRate: 44_100)
        return 20 * log10(level / 0.1)
    }

    func testEqualizerChangesOnlyTheChosenBand() throws {
        var settings = AudioSettings()
        settings.bandGains[5] = 6
        let bypassed = try change(settings, frequency: 1_000)
        XCTAssertEqual(bypassed, 0, accuracy: 0.3)

        settings.isEqualizerEnabled = true
        let boosted = try change(settings, frequency: 1_000)
        XCTAssertEqual(boosted, 6, accuracy: 0.7)
        let distant = try change(settings, frequency: 125)
        XCTAssertEqual(distant, 0, accuracy: 0.7)

        settings.bandGains[5] = 0
        settings.preamp = -6
        let lowered = try change(settings, frequency: 1_000)
        XCTAssertEqual(lowered, -6, accuracy: 0.5)
    }

    func testBalanceMovesTheSound() throws {
        var settings = AudioSettings()
        settings.balance = 1
        let samples = try render(settings, frequency: 440)
        XCTAssertLessThan(StereoSamples.rms(samples.left[20_000..<37_640]), 0.001)
        XCTAssertGreaterThan(StereoSamples.rms(samples.right[20_000..<37_640]), 0.05)
    }

    func testStrongBoostDoesNotClip() throws {
        var settings = AudioSettings()
        settings.isEqualizerEnabled = true
        settings.bandGains[5] = 12
        settings.preamp = 6
        let samples = try render(settings, frequency: 1_000, level: 0.8)
        let peak = samples.left[20_000..<37_640].map(abs).max() ?? 2
        XCTAssertLessThanOrEqual(peak, 1.01)
    }

    // MARK: - Loudness

    func testLoudnessOfTheReferenceTone() throws {
        // EBU Tech 3341: a stereo 1 kHz sine with a peak of -23 dBFS measures -23 LUFS.
        var meter = LoudnessMeter()
        let level = pow(10, -23.0 / 20)
        for frame in 0..<(48_000 * 5) {
            let value = Float(level * sin(2 * Double.pi * 1_000 * Double(frame) / 48_000))
            meter.add(left: value, right: value)
        }
        let loudness = try XCTUnwrap(meter.integratedLoudness)
        XCTAssertEqual(loudness, -23, accuracy: 0.1)
        XCTAssertEqual(meter.peak, level, accuracy: 0.001)
    }

    func testSilenceHasNoLoudness() {
        var meter = LoudnessMeter()
        for _ in 0..<48_000 { meter.add(left: 0, right: 0) }
        XCTAssertNil(meter.integratedLoudness)
    }

    func testGainNeverRaisesTheLoudestSampleAboveFullScale() {
        let track = Track(title: "T", fileName: "t.wav")
        XCTAssertNil(track.normalizationGain)
        track.loudness = -8
        track.peak = 1
        XCTAssertEqual(track.normalizationGain, -6)
        track.loudness = -30
        track.peak = 0.5
        XCTAssertEqual(track.normalizationGain ?? 0, 6.02, accuracy: 0.01)
    }
}
