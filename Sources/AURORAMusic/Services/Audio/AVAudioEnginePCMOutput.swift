import AVFoundation
import Foundation

/// AVAudioEngine PCM sink. This is intentionally separate from AVAudioPlayerEngine:
/// it consumes decoded PCM and owns only the render graph, never file/library state.
@MainActor
final class AVAudioEnginePCMOutput: AudioOutputRendering {
    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private var activeFormat: PCMFormat?
    private let maximumScheduledBuffers = 4
    private var scheduledBufferCount = 0
    private var bufferSlotWaiters: [CheckedContinuation<Void, Never>] = []
    private var drainWaiters: [CheckedContinuation<Void, Never>] = []
    private var bufferGeneration = 0

    init() {
        engine.attach(playerNode)
    }

    func prepare(format: PCMFormat) throws {
        if activeFormat != format {
            invalidateScheduledBuffers()
            playerNode.stop()
            guard let avFormat = AVAudioFormat(
                standardFormatWithSampleRate: format.sampleRate,
                channels: AVAudioChannelCount(format.channelCount)
            ) else {
                throw PlaybackError.cannotOpenFile(
                    fileName: "PCM stream",
                    reason: "The requested PCM format is not supported by AVAudioEngine."
                )
            }
            // EQ and preamp are applied once in the stateful PCM processor. The output
            // graph owns device routing and stereo balance only, avoiding double DSP.
            engine.connect(playerNode, to: engine.mainMixerNode, format: avFormat)
            activeFormat = format
        }

        if !engine.isRunning {
            try engine.start()
        }
    }

    func apply(settings: AudioDSPSettings) {
        playerNode.pan = Float(settings.balance)
    }

    func schedule(_ buffer: PCMBuffer) async throws {
        guard activeFormat == buffer.format else {
            throw PlaybackError.cannotOpenFile(
                fileName: "PCM stream",
                reason: "The PCM block format does not match the prepared output format."
            )
        }

        let generation = bufferGeneration
        try await acquireBufferSlot(generation: generation)
        do {
            try Task.checkCancellation()
            guard generation == bufferGeneration else { throw CancellationError() }
            guard let format = AVAudioFormat(
                standardFormatWithSampleRate: buffer.format.sampleRate,
                channels: AVAudioChannelCount(buffer.format.channelCount)
            ),
            let pcm = AVAudioPCMBuffer(
                pcmFormat: format,
                frameCapacity: AVAudioFrameCount(buffer.frameCount)
            ),
            let channels = pcm.floatChannelData else {
                throw PlaybackError.cannotOpenFile(
                    fileName: "PCM stream",
                    reason: "Could not allocate the output PCM buffer."
                )
            }

            pcm.frameLength = AVAudioFrameCount(buffer.frameCount)
            for channel in 0..<buffer.format.channelCount {
                for frame in 0..<buffer.frameCount {
                    channels[channel][frame] = buffer.channelData[channel][frame]
                }
            }

            // dataPlayedBack keeps the bounded queue tied to audible progress rather
            // than merely to data being copied into the render graph.
            playerNode.scheduleBuffer(pcm, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.releaseBufferSlot(generation: generation)
                }
            }
        } catch {
            releaseBufferSlot(generation: generation)
            throw error
        }
    }

    private func acquireBufferSlot(generation: Int) async throws {
        if scheduledBufferCount >= maximumScheduledBuffers {
            await withCheckedContinuation { continuation in
                bufferSlotWaiters.append(continuation)
            }
        } else {
            scheduledBufferCount += 1
        }

        do {
            try Task.checkCancellation()
            guard generation == bufferGeneration else { throw CancellationError() }
        } catch {
            releaseBufferSlot(generation: generation)
            throw error
        }
    }

    private func releaseBufferSlot(generation: Int) {
        guard generation == bufferGeneration else { return }
        if bufferSlotWaiters.isEmpty {
            scheduledBufferCount = max(0, scheduledBufferCount - 1)
        } else {
            // Transfer the released slot directly to the oldest suspended producer.
            bufferSlotWaiters.removeFirst().resume()
        }
        if scheduledBufferCount == 0 {
            let waiters = drainWaiters
            drainWaiters.removeAll(keepingCapacity: true)
            waiters.forEach { $0.resume() }
        }
    }

    func finish() async throws {
        let generation = bufferGeneration
        guard scheduledBufferCount > 0 else { return }
        await withCheckedContinuation { continuation in
            if generation != bufferGeneration || scheduledBufferCount == 0 {
                continuation.resume()
            } else {
                drainWaiters.append(continuation)
            }
        }
        try Task.checkCancellation()
        guard generation == bufferGeneration else { throw CancellationError() }
    }

    private func invalidateScheduledBuffers() {
        bufferGeneration += 1
        scheduledBufferCount = 0
        let waiters = bufferSlotWaiters
        bufferSlotWaiters.removeAll(keepingCapacity: true)
        waiters.forEach { $0.resume() }
        let drains = drainWaiters
        drainWaiters.removeAll(keepingCapacity: true)
        drains.forEach { $0.resume() }
    }

    func play() {
        guard engine.isRunning else { return }
        if !playerNode.isPlaying { playerNode.play() }
    }

    func pause() {
        playerNode.pause()
    }

    func stop() {
        invalidateScheduledBuffers()
        playerNode.stop()
        if engine.isRunning { engine.pause() }
    }
}
