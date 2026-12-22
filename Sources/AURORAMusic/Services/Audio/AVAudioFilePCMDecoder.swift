import AVFoundation
import Foundation

/// Streams an AVFoundation-decodable file as bounded planar Float32 PCM blocks.
/// This is a system-codec adapter, not a promise that every container/codec is supported.
struct AVAudioFilePCMDecoder: AudioDecoding {
    private let framesPerBlock: AVAudioFrameCount

    init(framesPerBlock: AVAudioFrameCount = 8_192) {
        self.framesPerBlock = max(1, framesPerBlock)
    }

    func decode(_ track: PlayableTrack) async throws -> AsyncThrowingStream<PCMBuffer, Error> {
        let url = track.fileURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw PlaybackError.fileNotFound(fileName: url.lastPathComponent)
        }

        let blockSize = framesPerBlock
        return AsyncThrowingStream(bufferingPolicy: .bufferingOldest(4)) { continuation in
            let worker = Task.detached(priority: .userInitiated) {
                do {
                    let file = try AVAudioFile(
                        forReading: url,
                        commonFormat: .pcmFormatFloat32,
                        interleaved: false
                    )
                    let processingFormat = file.processingFormat
                    let format = try PCMFormat(
                        sampleRate: processingFormat.sampleRate,
                        channelCount: Int(processingFormat.channelCount)
                    )

                    while file.framePosition < file.length {
                        try Task.checkCancellation()
                        let remaining = file.length - file.framePosition
                        let requestedFrames = AVAudioFrameCount(min(Int64(blockSize), remaining))
                        guard let buffer = AVAudioPCMBuffer(
                            pcmFormat: processingFormat,
                            frameCapacity: requestedFrames
                        ) else {
                            throw PlaybackError.cannotOpenFile(
                                fileName: url.lastPathComponent,
                                reason: "Could not allocate a PCM decode buffer."
                            )
                        }

                        try file.read(into: buffer, frameCount: requestedFrames)
                        guard buffer.frameLength > 0 else { break }
                        guard let channelPointers = buffer.floatChannelData else {
                            throw PlaybackError.cannotOpenFile(
                                fileName: url.lastPathComponent,
                                reason: "The decoder did not provide Float32 PCM samples."
                            )
                        }

                        let frameCount = Int(buffer.frameLength)
                        var channels: [[Float]] = []
                        channels.reserveCapacity(format.channelCount)
                        for channel in 0..<format.channelCount {
                            channels.append(Array(UnsafeBufferPointer(
                                start: channelPointers[channel],
                                count: frameCount
                            )))
                        }

                        let block = try PCMBuffer(format: format, channelData: channels)
                        var yieldResult = continuation.yield(block)
                        while case .dropped = yieldResult {
                            // Preserve every PCM frame while keeping memory bounded. The
                            // consumer frees a slot as soon as it takes the next block.
                            try Task.checkCancellation()
                            try await Task.sleep(for: .milliseconds(2))
                            yieldResult = continuation.yield(block)
                        }
                        if case .terminated = yieldResult { return }
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { @Sendable _ in worker.cancel() }
        }
    }
}
