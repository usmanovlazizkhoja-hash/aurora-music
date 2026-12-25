import AVFAudio
import XCTest
@testable import AURORAMusic

@MainActor
final class PreciseEqualizerTests: XCTestCase {
    private let text = """
    Preamp: -6.0 dB
    Filter 1: ON LSC Fc 105 Hz Gain 2.6 dB Q 0.70
    Filter 2: ON PK Fc 514 Hz Gain -4.4 dB Q 0.68
    Filter 3: OFF PK Fc 900 Hz Gain 9 dB Q 1
    Filter 4: ON HSC Fc 10000 Hz Gain -0.5 dB Q 0.70
    """

    func testReadsTheCommonTextFormat() throws {
        let result = try XCTUnwrap(PreciseEqualizer(text: text))
        XCTAssertEqual(result.preamp, -6)
        XCTAssertEqual(result.filters.map(\.kind), [.lowShelf, .peak, .highShelf])
        XCTAssertEqual(result.filters.map(\.frequency), [105, 514, 10_000])
        XCTAssertEqual(result.filters.map(\.gain), [2.6, -4.4, -0.5])
        XCTAssertEqual(result.filters.map(\.q), [0.7, 0.68, 0.7])
        XCTAssertTrue(result.isEnabled)
        XCTAssertNil(PreciseEqualizer(text: "404: Not Found"))
    }

    func testCatalogFindsHeadphonesAndTheirFilters() async throws {
        let http = FakeHTTPClient()
        http.answer("INDEX.md", """
        # Index
        - [Apple AirPods Pro](./crinacle/711%20in-ear/Apple%20AirPods%20Pro) by crinacle on 711
        - [Apple AirPods Pro 2 (ANC)](./Lab/in-ear/Apple%20AirPods%20Pro%202%20(ANC)) by Lab
        - [Other Phones](./Lab/in-ear/Other%20Phones) by Lab
        """)
        http.answer("Apple%20AirPods%20Pro%202%20(ANC)/Apple%20AirPods%20Pro%202%20(ANC)%20ParametricEQ.txt", text)
        let catalog = HeadphoneCatalog(client: http)
        let entries = try await catalog.entries()
        XCTAssertEqual(entries.count, 3)
        let found = HeadphoneCatalog.matches("pro airpods", in: entries)
        XCTAssertEqual(found.map(\.name), ["Apple AirPods Pro", "Apple AirPods Pro 2 (ANC)"])
        let equalizer = try await catalog.equalizer(for: found[1])
        XCTAssertEqual(equalizer.headphones, "Apple AirPods Pro 2 (ANC)")
        XCTAssertEqual(equalizer.source, "Lab")
        XCTAssertEqual(equalizer.filters.count, 3)
    }

    func testSettingsFromBeforeStillLoadAndOddValuesAreClamped() throws {
        let old = try JSONDecoder().decode(AudioSettings.self, from: Data(#"{"isEqualizerEnabled":true}"#.utf8))
        XCTAssertEqual(old.precise, PreciseEqualizer())
        var settings = AudioSettings()
        settings.precise.filters = (0..<12).map { _ in .init(frequency: 90_000, gain: 99, q: 0) }
        let loaded = try JSONDecoder().decode(AudioSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(loaded.precise.filters.count, 10)
        XCTAssertEqual(loaded.precise.filters.first?.frequency, 20_000)
        XCTAssertEqual(loaded.precise.filters.first?.gain, 20)
        XCTAssertEqual(loaded.precise.filters.first?.q, 0.2)
    }

    /// The library's equalizer unit and the one of streams must sound alike, and as the filters say.
    func testBothPlayersFollowTheFilters() throws {
        var worst = 0.0
        for kind in PreciseEqualizer.Filter.Kind.allCases {
            for (frequency, gain, q) in [(105.0, 6.0, 0.7), (1_000, -8, 1.4), (6_000, 5, 0.7)] {
                var settings = AudioSettings()
                settings.precise = PreciseEqualizer(isEnabled: true, preamp: -3, filters: [.init(kind: kind, frequency: frequency, gain: gain, q: q)])
                for tone in [50.0, 105, 300, 1_000, 2_500, 6_000, 12_000] {
                    let expected = settings.precise.level(at: tone, sampleRate: 44_100)
                    let library = try libraryChange(of: tone, settings)
                    let stream = try streamChange(of: tone, settings)
                    XCTAssertEqual(stream, expected, accuracy: 0.2, "stream \(kind) \(frequency) at \(tone)")
                    XCTAssertEqual(library, expected, accuracy: 1, "library \(kind) \(frequency) at \(tone)")
                    worst = max(worst, abs(library - expected))
                }
            }
        }
        print("Largest difference of the library's equalizer: \(worst) dB")
    }

    private func buffer(_ tone: Double, _ format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 22_050))
        buffer.frameLength = 22_050
        let data = try XCTUnwrap(buffer.floatChannelData)
        for frame in 0..<22_050 {
            let value = 0.1 * Float(sin(2 * Double.pi * tone * Double(frame) / format.sampleRate))
            data[0][frame] = value
            data[1][frame] = value
        }
        return buffer
    }

    /// The second half only: filters need a moment to settle.
    private func level(_ buffer: AVAudioPCMBuffer) throws -> Double {
        let data = try XCTUnwrap(buffer.floatChannelData)[0]
        let frames = 11_025..<Int(buffer.frameLength)
        let power = frames.reduce(0.0) { $0 + Double(data[$1] * data[$1]) } / Double(frames.count)
        return 10 * log10(power / 0.005)
    }

    private func streamChange(of tone: Double, _ settings: AudioSettings) throws -> Double {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let buffer = try buffer(tone, format)
        var processor = StreamProcessor(sampleRate: 44_100, settings: settings)
        processor.process(UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList), frames: 22_050)
        return try level(buffer)
    }

    private func libraryChange(of tone: Double, _ settings: AudioSettings) throws -> Double {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let effects = EffectsChain()
        engine.attach(player)
        effects.attach(to: engine)
        effects.connect(player, in: engine, format: format)
        effects.apply(settings)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4_096)
        try engine.start()
        player.scheduleBuffer(try buffer(tone, format))
        player.play()
        let part = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_096))
        let output = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 20_480))
        for _ in 0..<5 {
            XCTAssertEqual(try engine.renderOffline(4_096, to: part), .success)
            let start = Int(output.frameLength)
            for frame in 0..<Int(part.frameLength) {
                try XCTUnwrap(output.floatChannelData)[0][start + frame] = try XCTUnwrap(part.floatChannelData)[0][frame]
            }
            output.frameLength += part.frameLength
        }
        engine.stop()
        return try level(output)
    }
}
