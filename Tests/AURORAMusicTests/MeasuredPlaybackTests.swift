import AVFoundation
import XCTest
@testable import AURORAMusic

/// Plays through the controller and the real engine at normal speed, records everything the
/// engine outputs and measures it.
@MainActor
final class MeasuredPlaybackTests: XCTestCase {
    private var directory = URL.temporaryDirectory
    private let sessionEvents = FakeAudioSessionEvents()

    override func setUp() async throws {
        directory = URL.temporaryDirectory.appending(path: "Measured-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeController(
        _ engine: any PlaybackEngine,
        persistence: any PlaybackQueuePersisting = FakePlaybackQueuePersistence()
    ) -> PlayerController {
        PlayerController(
            engine: engine, audioSession: FakeAudioSession(), sessionEvents: sessionEvents,
            nowPlaying: FakeNowPlaying(), remoteCommands: FakeRemoteCommands(), queuePersistence: persistence
        )
    }

    private func makeTrack(
        _ name: String, seconds: Double, sampleRate: Double = 44_100, album: String? = nil,
        sample: (Double) -> Float
    ) throws -> PlayableTrack {
        let url = directory.appending(path: "\(name).wav")
        try writeWAV(to: url, seconds: seconds, sampleRate: sampleRate, sample: sample)
        return PlayableTrack(
            id: UUID(), title: name, artist: "A", album: album ?? name, fileURL: url, duration: seconds
        )
    }

    /// Whole cycles, so a tone begins and ends at zero.
    private func tone(_ frequency: Double, seconds: Double, album: String? = nil) throws -> PlayableTrack {
        try makeTrack("\(Int(frequency))", seconds: seconds, album: album) {
            Float(0.3 * sin(2 * .pi * frequency * $0))
        }
    }

    /// The highest tone used here (210 Hz) bends by 0.008 where it ends.
    private static let clickThreshold: Float = 0.01

    private func playToTheEnd(_ controller: PlayerController, timeout: Duration) async -> Bool {
        await waitUntil(timeout: timeout) { controller.status == .paused }
    }

    func testGaplessAlbum() async throws {
        let recorder = try OutputRecorder()
        let engine = recorder.engine
        let controller = makeController(engine)
        // The same tone three times in one album: joined correctly, it is one long tone.
        let album = try (0..<3).map { index in
            try makeTrack("Part \(index)", seconds: 2, album: "Album") { Float(0.3 * sin(2 * .pi * 100 * $0)) }
        }
        await controller.playQueue(album)
        let ended = await playToTheEnd(controller, timeout: .seconds(20))
        XCTAssertTrue(ended)
        let result = recorder.stop()
        print("MEASURED gapless: \(result.audibleSeconds) s of 6, bend \(result.sharpestBend), quietest 20 ms \(result.quietest(seconds: 0.02))")
        XCTAssertEqual(result.audibleSeconds, 6, accuracy: 0.02)
        XCTAssertLessThan(result.sharpestBend, Self.clickThreshold)
        XCTAssertGreaterThan(result.quietest(seconds: 0.02), 0.19)
        controller.stop()
    }

    func testCrossfadeWithShuffle() async throws {
        let recorder = try OutputRecorder()
        let engine = recorder.engine
        let controller = makeController(engine)
        var settings = AudioSettings()
        settings.crossfadeSeconds = 1
        controller.apply(settings)
        let frequencies = [100.0, 130, 170, 210]
        let tracks = try frequencies.map { try tone($0, seconds: 3) }
        var played: [UUID] = []
        controller.onTrackStarted = { played.append($0) }
        controller.toggleShuffle()

        await controller.playQueue(tracks)
        let ended = await playToTheEnd(controller, timeout: .seconds(30))
        XCTAssertTrue(ended)
        let result = recorder.stop()
        print("MEASURED crossfade: \(result.audibleSeconds) s of 9, bend \(result.sharpestBend), quietest 50 ms \(result.quietest(seconds: 0.05))")
        XCTAssertEqual(Set(played).count, 4, "Every track plays once")
        // Four times three seconds with three overlaps of one second.
        XCTAssertEqual(result.audibleSeconds, 9, accuracy: 0.02)
        for click in result.clicks(above: Self.clickThreshold) {
            let index = Int(click * result.sampleRate)
            let start = result.audible.startIndex
            print("MEASURED click at \(index), song begins at \(start), of \(result.samples.count): \(Array(result.samples[max(0, index - 6)..<min(result.samples.count, index + 8)]))")
        }
        XCTAssertEqual(result.clicks(above: Self.clickThreshold), [], "Order: \(played.compactMap { id in tracks.firstIndex { $0.id == id } })")
        XCTAssertGreaterThan(result.quietest(seconds: 0.05), 0.1)
        let expected = played.compactMap { id in tracks.firstIndex { $0.id == id }.map { frequencies[$0] } }
        let heard = [1, 3.5, 5.5, 8].map { result.dominant(of: frequencies, at: $0) }
        XCTAssertEqual(heard, expected, "The output follows the order shown to the user")
        controller.stop()
    }

    /// The rendered stream itself, for every pair of tracks, without the audio device.
    func testRenderedCrossfadesAreSmoothInEveryOrder() async throws {
        var settings = AudioSettings()
        settings.crossfadeSeconds = 1
        let tracks = try [100.0, 130, 170, 210].map { try tone($0, seconds: 3) }
        for first in tracks {
            for second in tracks where second != first {
                let rendered = try await renderAll(TrackRenderer(track: first), upcoming: second, settings: settings)
                let result = Recording(samples: rendered.samples.left, sampleRate: 44_100)
                XCTAssertEqual(result.samples.count, 5 * 44_100)
                XCTAssertLessThan(result.sharpestBend, Self.clickThreshold, "\(first.title) to \(second.title)")
            }
        }
    }

    func testSwitchingSeekingAndPausingDoNotClick() async throws {
        let recorder = try OutputRecorder()
        let engine = recorder.engine
        let controller = makeController(engine)
        var settings = AudioSettings()
        settings.crossfadeSeconds = 2
        controller.apply(settings)
        let tracks = try [100.0, 130, 170].map { try tone($0, seconds: 20) }
        await controller.playQueue(tracks)
        var marks: [String] = []
        func mark(_ action: String) { marks.append("\(action) \(recorder.samples.count)") }
        try await Task.sleep(for: .milliseconds(733))
        mark("next")
        await controller.next()
        try await Task.sleep(for: .milliseconds(733))
        mark("seek")
        controller.seek(to: 7.3)
        try await Task.sleep(for: .milliseconds(533))
        mark("pause")
        controller.pause()
        try await Task.sleep(for: .milliseconds(400))
        mark("resume")
        await controller.resume()
        try await Task.sleep(for: .milliseconds(533))
        mark("previous and next at once")
        await controller.previous()
        await controller.next()
        try await Task.sleep(for: .milliseconds(533))
        mark("pause")
        controller.pause()
        try await Task.sleep(for: .milliseconds(200))
        let result = recorder.stop()
        let clicks = result.clicks(above: Self.clickThreshold)
        print("MEASURED switching: \(result.audibleSeconds) s, bend \(result.sharpestBend), clicks at \(clicks) s; samples at each action: \(marks)")
        XCTAssertGreaterThan(result.audibleSeconds, 2.5)
        XCTAssertEqual(clicks, [])
        controller.stop()
    }

    /// In this track the level of every sample tells its position: 0.01 per second.
    private func positionTrack(seconds: Double = 60) throws -> PlayableTrack {
        try makeTrack("Position", seconds: seconds) { Float($0 * 0.01) }
    }

    func testTheFirstAndLastMomentsOfASongAreHeard() async throws {
        let recorder = try OutputRecorder()
        let engine = recorder.engine
        let controller = makeController(engine)
        let track = try makeTrack("Whole", seconds: 2) { Float(0.1 + $0 * 0.2) }
        await controller.play(track)
        let ended = await playToTheEnd(controller, timeout: .seconds(10))
        XCTAssertTrue(ended)
        let result = recorder.stop()
        let peak = result.samples.max() ?? 0
        print("MEASURED whole song: \(result.audibleSeconds) s of 2, highest level \(peak) of 0.5")
        XCTAssertEqual(result.audibleSeconds, 2, accuracy: 0.01)
        controller.stop()
    }

    func testShownPositionMatchesTheSound() async throws {
        let recorder = try OutputRecorder()
        let engine = recorder.engine
        let controller = makeController(engine)
        let track = try positionTrack()
        await controller.play(track)
        for target in [30.0, 12.5, 47.25, 5] {
            controller.seek(to: target)
            try await Task.sleep(for: .milliseconds(700))
            controller.refreshProgress()
            let heard = Double(recorder.samples.last ?? 0) * 100
            print("MEASURED position after seek to \(target): shown \(controller.currentTime), heard \(heard)")
            XCTAssertEqual(controller.currentTime, heard, accuracy: 0.2)
            XCTAssertEqual(controller.currentTime, target + 0.6, accuracy: 0.4)
        }
        _ = recorder.stop()
        controller.stop()
    }

    func testInterruptionResumesWhereItStopped() async throws {
        let recorder = try OutputRecorder()
        let engine = recorder.engine
        let controller = makeController(engine)
        let track = try positionTrack()
        await controller.play(track)
        controller.seek(to: 20)
        try await Task.sleep(for: .milliseconds(500))

        sessionEvents.send(.interruptionBegan)
        XCTAssertEqual(controller.status, .paused)
        let position = controller.currentTime
        // A phone call makes the system stop the engine.
        engine.engine.stop()
        try await Task.sleep(for: .milliseconds(300))
        sessionEvents.send(.interruptionEnded(shouldResume: true))
        XCTAssertEqual(controller.status, .playing)

        try await Task.sleep(for: .milliseconds(700))
        controller.refreshProgress()
        let heard = Double(recorder.stop().samples.last ?? 0) * 100
        print("MEASURED interruption at \(position): then shown \(controller.currentTime), heard \(heard)")
        XCTAssertGreaterThan(heard, position + 0.1)
        XCTAssertEqual(heard, controller.currentTime, accuracy: 0.2)
        XCTAssertLessThan(heard, position + 1.2)
        controller.stop()
    }

    func testOutputChangeContinuesFromTheSamePosition() async throws {
        let engine = AudioGraphEngine()
        let controller = makeController(engine)
        await controller.play(try positionTrack())
        controller.seek(to: 20)
        try await Task.sleep(for: .milliseconds(500))
        // What the system does when headphones are connected.
        engine.engine.stop()
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine.engine)
        let continued = await waitUntil(timeout: .seconds(5)) { engine.engine.isRunning && engine.currentTime > 20.8 }
        XCTAssertTrue(continued)
        XCTAssertEqual(controller.status, .playing)
        XCTAssertLessThan(engine.currentTime, 22.5)
        controller.stop()
    }

    func testQueueAndPositionSurviveTheSwitchBetweenPlayers() async throws {
        let persistence = FakePlaybackQueuePersistence()
        let tracks = [try tone(100, seconds: 20), try positionTrack(), try tone(130, seconds: 20)]
        let first = makeController(AudioGraphEngine(), persistence: persistence)
        await first.playQueue(tracks, startingAt: 1)
        first.seek(to: 33)
        first.pause()

        let simple = makeController(AVAudioPlayerEngine(), persistence: persistence)
        XCTAssertEqual(simple.queue, tracks)
        XCTAssertEqual(simple.queueIndex, 1)
        await simple.resume()
        XCTAssertEqual(simple.status, .playing)
        XCTAssertEqual(simple.currentTime, 33, accuracy: 0.3)
        simple.seek(to: 41)
        simple.pause()

        let again = makeController(AudioGraphEngine(), persistence: persistence)
        XCTAssertEqual(again.queue, tracks)
        await again.resume()
        XCTAssertEqual(again.currentTime, 41, accuracy: 0.3)
        again.stop()
    }

    func testTracksOfDifferentSampleRatesFollowEachOther() async throws {
        let recorder = try OutputRecorder()
        let engine = recorder.engine
        let controller = makeController(engine)
        let tracks = try [44_100.0, 48_000, 96_000].map { rate in
            try makeTrack("\(Int(rate))", seconds: 1.5, sampleRate: rate, album: "Album") {
                Float(0.3 * sin(2 * .pi * 100 * $0))
            }
        }
        await controller.playQueue(tracks)
        let ended = await playToTheEnd(controller, timeout: .seconds(20))
        XCTAssertTrue(ended)
        let result = recorder.recording
        print("MEASURED sample rates: \(result.audibleSeconds) s of 4.5, bend \(result.sharpestBend)")
        XCTAssertEqual(result.audibleSeconds, 4.5, accuracy: 0.02)
        XCTAssertLessThan(result.sharpestBend, Self.clickThreshold)
        // A new load at another rate rebuilds the graph while music plays.
        await controller.playQueue(tracks, startingAt: 0)
        await controller.playQueueItem(at: 2)
        let moved = await waitUntil(timeout: .seconds(5)) { engine.currentTime > 0.5 }
        XCTAssertTrue(moved)
        controller.stop()
    }

    func testSpeedChangesKeepPitchAndPosition() async throws {
        let recorder = try OutputRecorder()
        let engine = recorder.engine
        let controller = makeController(engine)
        await controller.play(try tone(200, seconds: 30))
        controller.seek(to: 10)
        try await Task.sleep(for: .milliseconds(500))
        controller.setSpeed(2)
        let start = engine.currentTime
        XCTAssertEqual(start, 10.5, accuracy: 0.3)
        let clock = ContinuousClock.now
        try await Task.sleep(for: .seconds(2))
        let elapsed = ContinuousClock.now - clock
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        let advanced = engine.currentTime - start
        let window = recorder.samples.suffix(24_000)
        let level = StereoSamples.amplitude(of: 200, in: window, sampleRate: recorder.sampleRate)
        print("MEASURED speed 2x: \(advanced) s of the song in \(seconds) s, level at the original pitch \(level)")
        XCTAssertEqual(advanced / seconds, 2, accuracy: 0.15)
        XCTAssertEqual(level, 0.3, accuracy: 0.05)
        controller.setSpeed(1)
        XCTAssertEqual(engine.currentTime, start + advanced, accuracy: 0.2)
        XCTAssertTrue(engine.isPlaying)
        controller.stop()
    }

    // MARK: - Endurance

    private func memoryInUse() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : .nan
    }

    func testManyShortTracksInARowDoNotLeakOrStall() async throws {
        let engine = AudioGraphEngine()
        let controller = makeController(engine)
        let tracks = try (0..<4).map { index in
            try makeTrack("Short \(index)", seconds: 0.5, album: "Album") { Float(0.3 * sin(2 * .pi * 100 * $0)) }
        }
        var started = 0
        controller.onTrackStarted = { _ in started += 1 }
        controller.cycleRepeatMode()
        await controller.playQueue(tracks)
        let warm = await waitUntil(timeout: .seconds(20)) { started >= 10 }
        XCTAssertTrue(warm)
        let before = memoryInUse()
        let clock = ContinuousClock.now
        let finished = await waitUntil(timeout: .seconds(60)) { started >= 70 }
        XCTAssertTrue(finished)
        let elapsed = ContinuousClock.now - clock
        let growth = memoryInUse() - before
        print("MEASURED 60 transitions in \(elapsed), memory \(before) MB, growth \(growth) MB")
        XCTAssertLessThan(growth, 15)
        XCTAssertLessThan(elapsed, .seconds(34))
        XCTAssertEqual(controller.status, .playing)
        controller.stop()
    }

    func testAnHourOfMusicRendersWithSteadyMemory() async throws {
        var settings = AudioSettings()
        settings.crossfadeSeconds = 5
        let tracks = [try tone(100, seconds: 180), try tone(130, seconds: 180)]
        let renderer = try TrackRenderer(track: tracks[0])
        var frames = 0
        var next = 1
        var warmMemory = 0.0
        let hour = Int(renderer.sampleRate * 3_600)
        let clock = ContinuousClock.now
        while frames < hour {
            let rendered = try await renderer.nextBlock(upcoming: tracks[next % 2], settings: settings, epoch: 0)
            let block = try XCTUnwrap(rendered)
            XCTAssertFalse(block.isLast)
            if block.transition != nil { next += 1 }
            frames += Int(block.buffer.frameLength)
            if warmMemory == 0, next > 2 { warmMemory = memoryInUse() }
        }
        let growth = memoryInUse() - warmMemory
        print("MEASURED one hour rendered in \(ContinuousClock.now - clock), \(next) tracks, memory \(warmMemory) MB, growth \(growth) MB")
        XCTAssertGreaterThanOrEqual(next, 20)
        XCTAssertLessThan(growth, 15)
    }
}
