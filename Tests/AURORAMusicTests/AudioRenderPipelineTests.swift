import XCTest
@testable import AURORAMusic

final class AudioRenderPipelineTests: XCTestCase {
    func testPCMBufferAcceptsValidPlanarStereoData() throws {
        let format = try PCMFormat(sampleRate: 48_000, channelCount: 2)
        let buffer = try PCMBuffer(format: format, channelData: [[0.1, 0.2], [-0.1, -0.2]])

        XCTAssertEqual(buffer.frameCount, 2)
        XCTAssertEqual(buffer.channelData.count, 2)
    }

    func testPCMBufferRejectsMismatchedChannelFrameCounts() throws {
        let format = try PCMFormat(sampleRate: 44_100, channelCount: 2)

        XCTAssertThrowsError(
            try PCMBuffer(format: format, channelData: [[0.1, 0.2], [0.1]])
        ) { error in
            XCTAssertEqual(error as? PCMBufferError, .channelFrameCountMismatch)
        }
    }

    func testPCMBufferRejectsNonFiniteSamples() throws {
        let format = try PCMFormat(sampleRate: 44_100, channelCount: 1)

        XCTAssertThrowsError(
            try PCMBuffer(format: format, channelData: [[Float.nan]])
        ) { error in
            XCTAssertEqual(error as? PCMBufferError, .nonFiniteSample)
        }
    }

    func testDSPSettingsClampUnsafeValues() {
        let settings = AudioDSPSettings(
            preampDecibels: 99,
            balance: -4,
            equalizerBands: [
                AudioEqualizerBand(frequency: 0, gainDecibels: 40),
                AudioEqualizerBand(frequency: 1_000, gainDecibels: -3)
            ]
        )

        XCTAssertEqual(settings.preampDecibels, 12)
        XCTAssertEqual(settings.balance, -1)
        XCTAssertEqual(settings.equalizerBands[0].frequency, 20)
        XCTAssertEqual(settings.equalizerBands[0].gainDecibels, 24)
    }

    func testDSPSettingsLimitEqualizerBandCount() {
        let bands = (0..<12).map {
            AudioEqualizerBand(frequency: Double(100 + $0 * 100), gainDecibels: 0)
        }
        XCTAssertEqual(AudioDSPSettings(equalizerBands: bands).equalizerBands.count, 10)
    }

    func testDecodingDSPSettingsAlsoAppliesSafetyLimits() throws {
        let json = #"{"preampDecibels":99,"balance":-5,"equalizerBands":[{"frequency":10,"gainDecibels":30,"bandwidth":1}]}"#
        let settings = try JSONDecoder().decode(AudioDSPSettings.self, from: Data(json.utf8))

        XCTAssertEqual(settings.preampDecibels, 12)
        XCTAssertEqual(settings.balance, -1)
        XCTAssertEqual(settings.equalizerBands.first?.frequency, 20)
        XCTAssertEqual(settings.equalizerBands.first?.gainDecibels, 24)
    }

    func testBiquadProcessorAppliesPreampGain() throws {
        let format = try PCMFormat(sampleRate: 48_000, channelCount: 1)
        let input = try PCMBuffer(format: format, channelData: [[Float](repeating: 0.1, count: 64)])
        let session = BiquadAudioBufferProcessor().makeSession(
            settings: AudioDSPSettings(preampDecibels: 6), format: format
        )

        let output = try session.process(input)
        XCTAssertEqual(output.channelData[0][20], Float(0.1 * pow(10, 6.0 / 20.0)), accuracy: 0.0001)
    }

    func testBiquadProcessorPreservesFilterStateAcrossPCMBlocks() throws {
        let format = try PCMFormat(sampleRate: 48_000, channelCount: 1)
        let samples = (0..<256).map { Float(sin(Double($0) * 0.17) * 0.25) }
        let full = try PCMBuffer(format: format, channelData: [samples])
        let first = try PCMBuffer(format: format, channelData: [Array(samples.prefix(128))])
        let second = try PCMBuffer(format: format, channelData: [Array(samples.suffix(128))])
        let settings = AudioDSPSettings(equalizerBands: [
            AudioEqualizerBand(frequency: 1_200, gainDecibels: 5, bandwidth: 1)
        ])

        let continuousSession = BiquadAudioBufferProcessor().makeSession(settings: settings, format: format)
        let splitSession = BiquadAudioBufferProcessor().makeSession(settings: settings, format: format)
        let continuous = try continuousSession.process(full).channelData[0]
        let splitA = try splitSession.process(first).channelData[0]
        let splitB = try splitSession.process(second).channelData[0]

        XCTAssertEqual(Array(continuous.prefix(128)), splitA)
        XCTAssertEqual(Array(continuous.suffix(128)), splitB)
    }

    func testBiquadProcessorLeavesFlatSettingsUnchanged() throws {
        let format = try PCMFormat(sampleRate: 44_100, channelCount: 2)
        let source: [[Float]] = [[0.1, -0.2, 0.3], [-0.3, 0.2, -0.1]]
        let input = try PCMBuffer(format: format, channelData: source)
        let session = BiquadAudioBufferProcessor().makeSession(settings: AudioDSPSettings(), format: format)

        XCTAssertEqual(try session.process(input), input)
    }

    @MainActor
    func testPipelineDecodesProcessesAndSchedulesPCM() async throws {
        let format = try PCMFormat(sampleRate: 48_000, channelCount: 1)
        let block = try PCMBuffer(format: format, channelData: [Array(repeating: 0.1, count: 128)])
        let output = PipelineTestOutput()
        let pipeline = AudioRenderPipeline(
            decoder: PipelineTestDecoder(blocks: [block]),
            processor: PassthroughAudioBufferProcessor(),
            output: output
        )
        let track = PlayableTrack(
            id: UUID(), title: "Test", artist: "Test", album: "Test",
            fileURL: URL(fileURLWithPath: "/tmp/aurora-test.wav"), duration: 1
        )

        pipeline.start(track: track, settings: AudioDSPSettings())
        for _ in 0..<100 where !output.didStart {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertTrue(output.didStart)
        XCTAssertEqual(output.preparedFormat, format)
        XCTAssertEqual(output.scheduledFrameCounts, [128])
        XCTAssertTrue(output.didStart)
        for _ in 0..<100 where pipeline.state != .draining && pipeline.state != .finished {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(pipeline.state, .draining)
        XCTAssertFalse(output.didFinish)
        for _ in 0..<100 where pipeline.state != .finished {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(pipeline.state, .finished)
        XCTAssertTrue(output.didFinish)
        pipeline.stop()
    }
}

private struct PipelineTestDecoder: AudioDecoding {
    let blocks: [PCMBuffer]

    func decode(_ track: PlayableTrack) async throws -> AsyncThrowingStream<PCMBuffer, Error> {
        AsyncThrowingStream { continuation in
            blocks.forEach { continuation.yield($0) }
            continuation.finish()
        }
    }
}

@MainActor
private final class PipelineTestOutput: AudioOutputRendering {
    private(set) var preparedFormat: PCMFormat?
    private(set) var scheduledFrameCounts: [Int] = []
    private(set) var didStart = false
    private(set) var didFinish = false

    func prepare(format: PCMFormat) throws { preparedFormat = format }
    func apply(settings: AudioDSPSettings) {}
    func schedule(_ buffer: PCMBuffer) async throws { scheduledFrameCounts.append(buffer.frameCount) }
    func finish() async throws {
        try await Task.sleep(for: .milliseconds(40))
        didFinish = true
    }
    func play() { didStart = true }
    func pause() { didStart = false }
    func stop() { didStart = false }
}
