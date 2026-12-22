import Foundation

/// A PCM stream's stable format. The first render backend intentionally supports
/// mono/stereo Float32 PCM; decoders may expose other source formats and convert them.
struct PCMFormat: Equatable, Sendable {
    let sampleRate: Double
    let channelCount: Int

    init(sampleRate: Double, channelCount: Int) throws {
        guard sampleRate.isFinite, sampleRate >= 8_000, sampleRate <= 384_000 else {
            throw PCMBufferError.invalidSampleRate
        }
        guard (1...2).contains(channelCount) else {
            throw PCMBufferError.unsupportedChannelCount(channelCount)
        }
        self.sampleRate = sampleRate
        self.channelCount = channelCount
    }
}

/// One planar Float32 PCM block. Every channel must contain the same number of frames.
struct PCMBuffer: Equatable, Sendable {
    let format: PCMFormat
    let channelData: [[Float]]

    var frameCount: Int { channelData.first?.count ?? 0 }

    init(format: PCMFormat, channelData: [[Float]]) throws {
        guard channelData.count == format.channelCount else {
            throw PCMBufferError.channelDataMismatch
        }
        guard let first = channelData.first,
              channelData.allSatisfy({ $0.count == first.count }) else {
            throw PCMBufferError.channelFrameCountMismatch
        }
        guard channelData.allSatisfy({ $0.allSatisfy(\.isFinite) }) else {
            throw PCMBufferError.nonFiniteSample
        }
        self.format = format
        self.channelData = channelData
    }
}

enum PCMBufferError: Error, Equatable {
    case invalidSampleRate
    case unsupportedChannelCount(Int)
    case channelDataMismatch
    case channelFrameCountMismatch
    case nonFiniteSample
}

/// A single parametric equalizer band. Gain is expressed in decibels.
struct AudioEqualizerBand: Equatable, Codable, Sendable {
    let frequency: Double
    let gainDecibels: Double
    let bandwidth: Double

    init(frequency: Double, gainDecibels: Double, bandwidth: Double = 1) {
        self.frequency = min(max(frequency.isFinite ? frequency : 1_000, 20), 20_000)
        self.gainDecibels = min(max(gainDecibels.isFinite ? gainDecibels : 0, -24), 24)
        self.bandwidth = min(max(bandwidth.isFinite ? bandwidth : 1, 0.1), 5)
    }

    private enum CodingKeys: String, CodingKey { case frequency, gainDecibels, bandwidth }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            frequency: try values.decode(Double.self, forKey: .frequency),
            gainDecibels: try values.decode(Double.self, forKey: .gainDecibels),
            bandwidth: try values.decodeIfPresent(Double.self, forKey: .bandwidth) ?? 1
        )
    }
}

/// Value-only DSP configuration. It is persisted independently from playback state
/// and can be passed safely between the UI, processing and render layers.
struct AudioDSPSettings: Equatable, Codable, Sendable {
    let preampDecibels: Double
    let balance: Double
    let equalizerBands: [AudioEqualizerBand]

    init(
        preampDecibels: Double = 0,
        balance: Double = 0,
        equalizerBands: [AudioEqualizerBand] = []
    ) {
        self.preampDecibels = min(max(preampDecibels.isFinite ? preampDecibels : 0, -12), 12)
        self.balance = min(max(balance.isFinite ? balance : 0, -1), 1)
        self.equalizerBands = Array(equalizerBands.prefix(10))
    }

    private enum CodingKeys: String, CodingKey { case preampDecibels, balance, equalizerBands }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            preampDecibels: try values.decode(Double.self, forKey: .preampDecibels),
            balance: try values.decode(Double.self, forKey: .balance),
            equalizerBands: try values.decodeIfPresent([AudioEqualizerBand].self, forKey: .equalizerBands) ?? []
        )
    }
}

/// Creates one stateful processing session per playback stream. A session is consumed
/// serially by the render task so filter history remains continuous across PCM blocks.
protocol AudioBufferProcessing: Sendable {
    func makeSession(settings: AudioDSPSettings, format: PCMFormat) -> any AudioBufferProcessingSession
}

protocol AudioBufferProcessingSession: Sendable {
    func process(_ buffer: PCMBuffer) throws -> PCMBuffer
}

/// Identity processor for tests and diagnostic playback paths.
struct PassthroughAudioBufferProcessor: AudioBufferProcessing {
    func makeSession(settings: AudioDSPSettings, format: PCMFormat) -> any AudioBufferProcessingSession {
        PassthroughAudioProcessingSession()
    }
}

private struct PassthroughAudioProcessingSession: AudioBufferProcessingSession {
    func process(_ buffer: PCMBuffer) throws -> PCMBuffer { buffer }
}

/// Ten-band-capable parametric DSP processor. Each stream receives an independent
/// Direct Form II Transposed biquad state, avoiding discontinuities at PCM block edges.
struct BiquadAudioBufferProcessor: AudioBufferProcessing {
    func makeSession(settings: AudioDSPSettings, format: PCMFormat) -> any AudioBufferProcessingSession {
        BiquadAudioProcessingSession(settings: settings, format: format)
    }
}

private struct BiquadCoefficients: Sendable {
    let b0: Double
    let b1: Double
    let b2: Double
    let a1: Double
    let a2: Double

    init?(band: AudioEqualizerBand, sampleRate: Double) {
        let frequency = min(band.frequency, sampleRate * 0.49)
        guard frequency > 0, abs(band.gainDecibels) > 0.0001 else { return nil }
        let a = pow(10, band.gainDecibels / 40)
        let omega = 2 * Double.pi * frequency / sampleRate
        let cosine = cos(omega)
        let sine = sin(omega)
        let alpha = sine * sinh((log(2) / 2) * band.bandwidth * omega / sine)
        let a0 = 1 + alpha / a
        b0 = (1 + alpha * a) / a0
        b1 = (-2 * cosine) / a0
        b2 = (1 - alpha * a) / a0
        a1 = (-2 * cosine) / a0
        a2 = (1 - alpha / a) / a0
    }
}

/// A session is intentionally single-consumer; AudioRenderPipeline awaits each block
/// before submitting the next one. `@unchecked Sendable` documents that ownership rule.
private final class BiquadAudioProcessingSession: AudioBufferProcessingSession, @unchecked Sendable {
    private struct State { var z1 = 0.0; var z2 = 0.0 }
    private let coefficients: [BiquadCoefficients]
    private let preampGain: Double
    private var states: [[State]]
    private let format: PCMFormat

    init(settings: AudioDSPSettings, format: PCMFormat) {
        self.format = format
        self.preampGain = pow(10, settings.preampDecibels / 20)
        self.coefficients = settings.equalizerBands.compactMap {
            BiquadCoefficients(band: $0, sampleRate: format.sampleRate)
        }
        self.states = Array(
            repeating: [State](repeating: State(), count: format.channelCount),
            count: self.coefficients.count
        )
    }

    func process(_ buffer: PCMBuffer) throws -> PCMBuffer {
        guard buffer.format == format else {
            throw PlaybackError.cannotOpenFile(fileName: "PCM stream", reason: "DSP received an unexpected PCM format.")
        }
        var channels = buffer.channelData
        for channel in channels.indices {
            for frame in channels[channel].indices {
                var sample = Double(channels[channel][frame]) * preampGain
                for bandIndex in coefficients.indices {
                    let c = coefficients[bandIndex]
                    var state = states[bandIndex][channel]
                    let output = c.b0 * sample + state.z1
                    state.z1 = c.b1 * sample - c.a1 * output + state.z2
                    state.z2 = c.b2 * sample - c.a2 * output
                    states[bandIndex][channel] = state
                    sample = output
                }
                channels[channel][frame] = Float(sample)
            }
        }
        return try PCMBuffer(format: format, channelData: channels)
    }
}

protocol AudioDecoding: Sendable {
    /// Returns bounded PCM chunks. Implementations must honour task cancellation and
    /// must not retain the entire decoded track in memory.
    func decode(_ track: PlayableTrack) async throws -> AsyncThrowingStream<PCMBuffer, Error>
}

/// The output boundary is deliberately PCM-based: render backends do not know about
/// file URLs, SwiftData, playlists or library metadata.
@MainActor
protocol AudioOutputRendering: AnyObject {
    func prepare(format: PCMFormat) throws
    func apply(settings: AudioDSPSettings)
    /// Enqueues a PCM block. Implementations must apply bounded backpressure so a fast
    /// decoder cannot accumulate an entire track in the render queue.
    func schedule(_ buffer: PCMBuffer) async throws
    /// Suspends until all scheduled audio has actually played through the output.
    func finish() async throws
    func play()
    func pause()
    func stop()
}

enum AudioRenderPipelineState: Equatable {
    case idle
    case preparing
    case rendering
    case draining
    case paused
    case finished
    case failed(String)
}

/// Coordinates decode -> DSP -> PCM output. PlaybackEngine remains the transport
/// facade for the app; this pipeline is the lower-level path for the AVAudioEngine stage.
@MainActor
final class AudioRenderPipeline {
    private let decoder: any AudioDecoding
    private let processor: any AudioBufferProcessing
    private let output: any AudioOutputRendering
    private var renderTask: Task<Void, Never>?
    private var generation = 0

    private(set) var state: AudioRenderPipelineState = .idle
    var onStateChange: (@MainActor (AudioRenderPipelineState) -> Void)?

    init(
        decoder: any AudioDecoding,
        processor: any AudioBufferProcessing,
        output: any AudioOutputRendering
    ) {
        self.decoder = decoder
        self.processor = processor
        self.output = output
    }

    func start(track: PlayableTrack, settings: AudioDSPSettings) {
        generation += 1
        let currentGeneration = generation
        renderTask?.cancel()
        output.stop()
        transition(to: .preparing)

        renderTask = Task { [weak self, decoder, processor, output] in
            do {
                let stream = try await decoder.decode(track)
                var didPrepareOutput = false
                var outputStarted = false
                var processingSession: (any AudioBufferProcessingSession)?

                for try await input in stream {
                    try Task.checkCancellation()
                    if processingSession == nil {
                        processingSession = processor.makeSession(settings: settings, format: input.format)
                    }
                    guard let session = processingSession else {
                        throw PlaybackError.cannotOpenFile(fileName: track.title, reason: "Could not create the audio processing session.")
                    }
                    let processed = try await Task.detached(priority: .userInitiated) {
                        try session.process(input)
                    }.value

                    guard let self, self.generation == currentGeneration else { return }
                    if !didPrepareOutput {
                        try output.prepare(format: processed.format)
                        output.apply(settings: settings)
                        didPrepareOutput = true
                        self.transition(to: .rendering)
                    }
                    try await output.schedule(processed)
                    if !outputStarted {
                        output.play()
                        outputStarted = true
                    }
                }

                guard let self, self.generation == currentGeneration else { return }
                if !didPrepareOutput {
                    self.transition(to: .failed("The decoder produced no audio frames."))
                    return
                }

                self.transition(to: .draining)
                try await output.finish()
                guard self.generation == currentGeneration else { return }
                self.transition(to: .finished)
            } catch is CancellationError {
                // A newer item or stop() intentionally superseded this render.
            } catch {
                guard let self, self.generation == currentGeneration else { return }
                output.stop()
                self.transition(to: .failed(error.localizedDescription))
            }
        }
    }

    func play() {
        guard state == .rendering || state == .draining || state == .paused else { return }
        output.play()
        if state == .paused { transition(to: .rendering) }
    }

    func pause() {
        guard state == .rendering || state == .draining else { return }
        output.pause()
        transition(to: .paused)
    }

    func stop() {
        generation += 1
        renderTask?.cancel()
        renderTask = nil
        output.stop()
        transition(to: .idle)
    }

    private func transition(to newState: AudioRenderPipelineState) {
        state = newState
        onStateChange?(newState)
    }
}
