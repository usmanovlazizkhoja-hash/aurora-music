import AVFoundation
import SwiftData
import XCTest
@testable import AURORAMusic

/// Imports generated audio files and plays them through both engines the app ships with.
/// Only system integration (audio session, lock screen) is replaced by fakes.
@MainActor
final class RealPlaybackTests: XCTestCase {
    private var directory = URL.temporaryDirectory

    override func setUp() async throws {
        directory = URL.temporaryDirectory.appending(path: "RealPlayback-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeTone(named name: String, frequency: Double, seconds: Double) throws -> URL {
        let url = directory.appending(path: name)
        let isAAC = url.pathExtension == "m4a"
        let settings: [String: Any] = [
            AVFormatIDKey: isAAC ? kAudioFormatMPEG4AAC : kAudioFormatLinearPCM,
            AVSampleRateKey: 44_100.0,
            AVNumberOfChannelsKey: 1,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let frames = AVAudioFrameCount(seconds * 44_100)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames))
        buffer.frameLength = frames
        let samples = try XCTUnwrap(buffer.floatChannelData)[0]
        for frame in 0..<Int(frames) {
            samples[frame] = Float(sin(2 * Double.pi * frequency * Double(frame) / 44_100) * 0.1)
        }
        try file.write(from: buffer)
        return url
    }

    private func makeController(
        engine: any PlaybackEngine,
        persistence: any PlaybackQueuePersisting
    ) -> PlayerController {
        PlayerController(
            engine: engine,
            audioSession: FakeAudioSession(),
            sessionEvents: FakeAudioSessionEvents(),
            nowPlaying: FakeNowPlaying(),
            remoteCommands: FakeRemoteCommands(),
            queuePersistence: persistence
        )
    }

    func testImportedFilesPlaySeekAndAdvance() async throws {
        try await checkImportedFiles(with: AudioGraphEngine())
    }

    func testImportedFilesPlaySeekAndAdvanceInTheSimplePlayer() async throws {
        try await checkImportedFiles(with: AVAudioPlayerEngine())
    }

    private func checkImportedFiles(with engine: any PlaybackEngine) async throws {
        let sources = [
            try makeTone(named: "First.wav", frequency: 440, seconds: 3),
            try makeTone(named: "Second.m4a", frequency: 660, seconds: 20),
        ]
        let store = LibraryStore(musicDirectory: directory.appending(path: "Library", directoryHint: .isDirectory))
        let container = try ModelContainer(
            for: Track.self, Playlist.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )

        let summary = try await store.importFiles(from: sources, into: container.mainContext)
        XCTAssertEqual(summary, LibraryStore.ImportSummary(importedCount: 2))
        let repeated = try await store.importFiles(from: sources, into: container.mainContext)
        XCTAssertEqual(repeated, LibraryStore.ImportSummary(duplicateCount: 2))

        let tracks = try container.mainContext.fetch(FetchDescriptor<Track>(sortBy: [SortDescriptor(\.title)]))
        XCTAssertEqual(tracks.map(\.title), ["First", "Second"])
        XCTAssertEqual(tracks[0].duration, 3, accuracy: 0.1)

        let persistence = FakePlaybackQueuePersistence()
        let controller = makeController(engine: engine, persistence: persistence)
        await controller.playQueue(tracks.map(store.playable))
        XCTAssertNil(controller.playbackError)
        XCTAssertEqual(controller.status, .playing)
        let moved = await waitUntil(timeout: .seconds(10)) { controller.currentTime > 0.3 }
        XCTAssertTrue(moved, "The playhead must move while playing")

        controller.seek(to: 2)
        XCTAssertEqual(controller.currentTime, 2, accuracy: 0.2)

        let advanced = await waitUntil(timeout: .seconds(15)) {
            controller.currentTrack?.title == "Second" && controller.status == .playing
        }
        XCTAssertTrue(advanced, "The next track must start by itself")

        controller.seek(to: 8)
        controller.pause()
        let position = controller.currentTime
        XCTAssertEqual(position, 8, accuracy: 0.5)
        controller.stop()
        XCTAssertEqual(controller.status, .idle)
    }

    func testRelaunchContinuesFromTheSavedPosition() async throws {
        let url = try makeTone(named: "Song.wav", frequency: 440, seconds: 20)
        let track = PlayableTrack(
            id: UUID(), title: "Song", artist: "Artist", album: "Album", fileURL: url, duration: 20
        )
        let persistence = FakePlaybackQueuePersistence()
        let first = makeController(engine: AudioGraphEngine(), persistence: persistence)
        await first.play(track)
        first.seek(to: 12)
        first.pause()

        let second = makeController(engine: AudioGraphEngine(), persistence: persistence)
        XCTAssertEqual(second.status, .paused)
        XCTAssertEqual(second.currentTrack?.title, "Song")
        await second.resume()

        XCTAssertEqual(second.status, .playing)
        XCTAssertEqual(second.currentTime, 12, accuracy: 0.5)
        second.stop()
    }

    func testTheEngineMovesToTheNextTrackWithoutLoadingItAgain() async throws {
        let tracks = try ["One", "Two"].map { name in
            PlayableTrack(
                id: UUID(), title: name, artist: "Artist", album: "Album",
                fileURL: try makeTone(named: "\(name).wav", frequency: 440, seconds: 2), duration: 2
            )
        }
        let engine = AudioGraphEngine()
        var events: [PlaybackEngineEvent] = []
        engine.onEvent = { events.append($0) }

        try await engine.load(tracks[0])
        engine.setUpcoming(tracks[1])
        XCTAssertTrue(engine.play())
        let start = ContinuousClock.now
        let advanced = await waitUntil(timeout: .seconds(10)) { !events.isEmpty }
        XCTAssertTrue(advanced)
        XCTAssertEqual(events, [.advanced(to: tracks[1].id)])
        XCTAssertLessThan(engine.currentTime, 1)
        let finished = await waitUntil(timeout: .seconds(10)) { events.count == 2 }
        XCTAssertTrue(finished)
        XCTAssertEqual(events.last, .finished(successfully: true))
        let elapsed = ContinuousClock.now - start
        XCTAssertGreaterThan(elapsed, .seconds(3.5))
        engine.stop()
    }

    func testPauseHoldsThePositionAndResumeContinuesFromIt() async throws {
        let url = try makeTone(named: "Long.wav", frequency: 440, seconds: 20)
        let engine = AudioGraphEngine()
        try await engine.load(PlayableTrack(
            id: UUID(), title: "Long", artist: "Artist", album: "Album", fileURL: url, duration: 20
        ))
        engine.seek(to: 5)
        XCTAssertTrue(engine.play())
        let moved = await waitUntil(timeout: .seconds(10)) { engine.currentTime > 5.5 }
        XCTAssertTrue(moved)

        engine.pause()
        let position = engine.currentTime
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(engine.currentTime, position, "The position must not drift during the fade-out")

        XCTAssertTrue(engine.play())
        let continued = await waitUntil(timeout: .seconds(10)) { engine.currentTime > position + 0.3 }
        XCTAssertTrue(continued)
        XCTAssertLessThan(engine.currentTime, position + 3)
        engine.stop()
    }
}
