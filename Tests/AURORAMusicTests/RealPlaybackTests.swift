import AVFoundation
import SwiftData
import XCTest
@testable import AURORAMusic

/// Imports generated audio files and plays them through the engine the app ships with.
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

    private func makeController(persistence: any PlaybackQueuePersisting) -> PlayerController {
        PlayerController(
            engine: AVAudioPlayerEngine(),
            audioSession: FakeAudioSession(),
            sessionEvents: FakeAudioSessionEvents(),
            nowPlaying: FakeNowPlaying(),
            remoteCommands: FakeRemoteCommands(),
            queuePersistence: persistence
        )
    }

    func testImportedFilesPlaySeekAndAdvance() async throws {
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
        let controller = makeController(persistence: persistence)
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
        let first = makeController(persistence: persistence)
        await first.play(track)
        first.seek(to: 12)
        first.pause()

        let second = makeController(persistence: persistence)
        XCTAssertEqual(second.status, .paused)
        XCTAssertEqual(second.currentTrack?.title, "Song")
        await second.resume()

        XCTAssertEqual(second.status, .playing)
        XCTAssertEqual(second.currentTime, 12, accuracy: 0.5)
        second.stop()
    }
}
