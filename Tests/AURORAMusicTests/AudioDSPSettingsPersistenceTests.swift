import XCTest
@testable import AURORAMusic

final class AudioDSPSettingsPersistenceTests: XCTestCase {
    private func makePersistence() -> (UserDefaults, UserDefaultsAudioDSPSettingsPersistence, String) {
        let suite = "aurora.audio.dsp-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let persistence = UserDefaultsAudioDSPSettingsPersistence(defaults: defaults, key: "settings")
        return (defaults, persistence, suite)
    }

    func testMissingSettingsUseNeutralDefaults() {
        let (defaults, persistence, suite) = makePersistence()
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(persistence.load(), AudioDSPSettings())
    }

    func testSettingsRoundTrip() {
        let (defaults, persistence, suite) = makePersistence()
        defer { defaults.removePersistentDomain(forName: suite) }
        let expected = AudioDSPSettings(
            preampDecibels: -4.5,
            balance: 0.25,
            equalizerBands: [
                AudioEqualizerBand(frequency: 60, gainDecibels: 3, bandwidth: 1.2),
                AudioEqualizerBand(frequency: 8_000, gainDecibels: -2, bandwidth: 0.8)
            ]
        )

        persistence.save(expected)

        XCTAssertEqual(persistence.load(), expected)
    }

    func testCorruptedPayloadFallsBackToNeutralDefaults() {
        let (defaults, persistence, suite) = makePersistence()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data("not-json".utf8), forKey: "settings")

        XCTAssertEqual(persistence.load(), AudioDSPSettings())
    }

    func testUnknownVersionFallsBackToNeutralDefaults() {
        let (defaults, persistence, suite) = makePersistence()
        defer { defaults.removePersistentDomain(forName: suite) }
        let data = Data(#"{"version":999,"settings":{"preampDecibels":5,"balance":0,"equalizerBands":[]}}"#.utf8)
        defaults.set(data, forKey: "settings")

        XCTAssertEqual(persistence.load(), AudioDSPSettings())
    }

    func testResetRemovesPersistedSettings() {
        let (defaults, persistence, suite) = makePersistence()
        defer { defaults.removePersistentDomain(forName: suite) }
        persistence.save(AudioDSPSettings(preampDecibels: 6))
        persistence.reset()

        XCTAssertNil(defaults.data(forKey: "settings"))
        XCTAssertEqual(persistence.load(), AudioDSPSettings())
    }
}
