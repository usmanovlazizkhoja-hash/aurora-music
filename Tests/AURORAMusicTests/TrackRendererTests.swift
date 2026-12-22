import AVFoundation
import XCTest
@testable import AURORAMusic

final class TrackRendererTests: XCTestCase {
    private var directory = URL.temporaryDirectory

    override func setUpWithError() throws {
        directory = URL.temporaryDirectory.appending(path: "Renderer-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func track(
        level: Float,
        seconds: Double,
        album: String,
        sampleRate: Double = 44_100,
        channels: AVAudioChannelCount = 2,
        gain: Double? = nil
    ) throws -> PlayableTrack {
        let url = directory.appending(path: "\(UUID().uuidString).wav")
        try writeWAV(to: url, seconds: seconds, sampleRate: sampleRate, channels: channels) { _ in level }
        return PlayableTrack(
            id: UUID(), title: "T", artist: "A", album: album, fileURL: url,
            duration: seconds, normalizationGain: gain
        )
    }

    func testTracksAreJoinedWithoutLosingOrAddingASample() async throws {
        let first = try track(level: 0.25, seconds: 0.5, album: "X")
        let second = try track(level: 0.5, seconds: 0.5, album: "X")

        let result = try await renderAll(TrackRenderer(track: first), upcoming: second)

        XCTAssertEqual(result.transitionFrames, [22_050])
        XCTAssertEqual(result.samples.left.count, 44_100)
        XCTAssertTrue(result.samples.left[..<22_050].allSatisfy { $0 == 0.25 })
        XCTAssertTrue(result.samples.left[22_050...].allSatisfy { $0 == 0.5 })
        XCTAssertEqual(result.samples.left, result.samples.right)
    }

    func testCrossfadeOverlapsTracksOfDifferentAlbums() async throws {
        let first = try track(level: 0.4, seconds: 4, album: "X")
        let second = try track(level: 0.4, seconds: 4, album: "Y")
        var settings = AudioSettings()
        settings.crossfadeSeconds = 1

        let result = try await renderAll(TrackRenderer(track: first), upcoming: second, settings: settings)

        XCTAssertEqual(result.transitionFrames, [3 * 44_100])
        XCTAssertEqual(result.samples.left.count, 7 * 44_100)
        // Halfway, both tracks are at sin(45°) of their level.
        XCTAssertEqual(result.samples.left[Int(3.5 * 44_100)], 0.4 * 2 * sin(.pi / 4), accuracy: 0.001)
        XCTAssertEqual(result.samples.left[44_100], 0.4, accuracy: 0.0001)
        XCTAssertEqual(result.samples.left[6 * 44_100], 0.4, accuracy: 0.0001)
    }

    func testAlbumTracksAreNotCrossfaded() async throws {
        let first = try track(level: 0.4, seconds: 1, album: "X")
        let second = try track(level: 0.4, seconds: 1, album: "X")
        var settings = AudioSettings()
        settings.crossfadeSeconds = 5

        let result = try await renderAll(TrackRenderer(track: first), upcoming: second, settings: settings)

        XCTAssertEqual(result.samples.left.count, 2 * 44_100)
    }

    func testNormalizationGainIsAppliedPerTrackAndCanBeTurnedOff() async throws {
        let first = try track(level: 0.5, seconds: 0.5, album: "X", gain: -6.0206)
        let second = try track(level: 0.25, seconds: 0.5, album: "X")
        var result = try await renderAll(TrackRenderer(track: first), upcoming: second)
        XCTAssertEqual(result.samples.left[1_000], 0.25, accuracy: 0.0001)
        XCTAssertEqual(result.samples.left[40_000], 0.25, accuracy: 0.0001)

        var settings = AudioSettings()
        settings.normalizesVolume = false
        result = try await renderAll(TrackRenderer(track: first), upcoming: second, settings: settings)
        XCTAssertEqual(result.samples.left[1_000], 0.5, accuracy: 0.0001)
    }

    func testMonoAndOtherSampleRatesAreConvertedToTheStreamFormat() async throws {
        let first = try track(level: 0.25, seconds: 1, album: "X")
        let second = try track(level: 0.5, seconds: 1, album: "X", sampleRate: 48_000, channels: 1)

        let result = try await renderAll(TrackRenderer(track: first), upcoming: second)

        XCTAssertEqual(result.samples.left.count, 88_200, accuracy: 64)
        XCTAssertEqual(result.samples.left[66_000], 0.5, accuracy: 0.001)
        XCTAssertEqual(result.samples.right[66_000], 0.5, accuracy: 0.001)
    }

    func testRestartContinuesAtTheRequestedTimeAndInvalidatesOldRequests() async throws {
        let first = try track(level: 0.25, seconds: 2, album: "X")
        let renderer = try TrackRenderer(track: first)
        _ = try await renderer.nextBlock(upcoming: nil, settings: AudioSettings(), epoch: 0)

        try await renderer.restart(with: first, at: 1.5, epoch: 1)

        let stale = try await renderer.nextBlock(upcoming: nil, settings: AudioSettings(), epoch: 0)
        XCTAssertNil(stale)
        let result = try await renderAll(renderer, upcoming: nil, epoch: 1)
        XCTAssertEqual(result.samples.left.count, 22_050)
    }

    func testAnUnreadableNextTrackEndsTheStreamAfterTheCurrentOne() async throws {
        let first = try track(level: 0.25, seconds: 0.5, album: "X")
        let missing = PlayableTrack.fixture(title: "Missing")

        let result = try await renderAll(TrackRenderer(track: first), upcoming: missing)

        XCTAssertEqual(result.samples.left.count, 22_050)
        XCTAssertEqual(result.transitionFrames, [])
    }
}
