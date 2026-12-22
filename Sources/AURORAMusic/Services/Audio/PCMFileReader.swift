import AVFoundation

/// Decodes one audio file into stereo Float32 PCM at a requested sample rate.
///
/// Files that already have that format are passed through without conversion.
/// `@unchecked Sendable` because every instance is confined to one owner at a time: a
/// `TrackRenderer` actor or a single analysis task.
final class PCMFileReader: @unchecked Sendable {
    let format: AVAudioFormat
    /// Length in frames of `format`. For some compressed files this is an estimate; the
    /// end of the stream is signalled by `read` returning 0.
    let totalFrames: Int64
    private(set) var position: Int64 = 0

    private let file: AVAudioFile
    private let converter: AVAudioConverter?
    private let chunk: AVAudioPCMBuffer
    private let converterInput: AVAudioPCMBuffer?
    private var chunkOffset = 0
    private var readError: (any Error)?

    private static let chunkFrames: AVAudioFrameCount = 8_192

    /// The rate a new stream should run at: the file's own rate where possible, so that
    /// playback needs no resampling before the system mixer.
    static func preferredSampleRate(for url: URL) throws -> Double {
        let rate = try AVAudioFile(forReading: url).processingFormat.sampleRate
        return min(max(rate, 44_100), 96_000)
    }

    init(url: URL, sampleRate: Double) throws {
        file = try AVAudioFile(forReading: url)
        let source = file.processingFormat
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2),
              let chunk = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: Self.chunkFrames) else {
            throw PlaybackError.playbackStartFailed
        }
        self.format = format
        self.chunk = chunk
        totalFrames = Int64((Double(file.length) * sampleRate / source.sampleRate).rounded())

        if source == format {
            converter = nil
            converterInput = nil
        } else {
            guard let converter = AVAudioConverter(from: source, to: format),
                  let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: Self.chunkFrames) else {
                throw PlaybackError.cannotOpenFile(
                    fileName: url.lastPathComponent,
                    reason: String(localized: "Its audio layout is not supported.")
                )
            }
            if source.channelCount == 1 {
                converter.channelMap = [0, 0]
            } else if source.channelCount > 2 {
                converter.downmix = true
            }
            self.converter = converter
            converterInput = input
        }
    }

    var duration: TimeInterval { Double(totalFrames) / format.sampleRate }

    func seek(to frame: Int64) {
        position = min(max(frame, 0), totalFrames)
        let sourceFrame = Double(position) * file.processingFormat.sampleRate / format.sampleRate
        file.framePosition = min(AVAudioFramePosition(sourceFrame.rounded()), file.length)
        converter?.reset()
        chunk.frameLength = 0
        chunkOffset = 0
    }

    /// Copies up to `count` frames to `destination` starting at `offset`. Returns the
    /// number of frames copied; less than `count` only at the end of the file.
    func read(_ count: Int, into destination: AVAudioPCMBuffer, at offset: Int) throws -> Int {
        guard let target = destination.floatChannelData else { return 0 }
        var copied = 0
        while copied < count {
            if chunkOffset >= Int(chunk.frameLength) {
                try fillChunk()
                if chunk.frameLength == 0 { break }
            }
            guard let source = chunk.floatChannelData else { break }
            let frames = min(count - copied, Int(chunk.frameLength) - chunkOffset)
            for channel in 0..<2 {
                (target[channel] + offset + copied).update(from: source[channel] + chunkOffset, count: frames)
            }
            chunkOffset += frames
            copied += frames
        }
        position += Int64(copied)
        return copied
    }

    private func fillChunk() throws {
        chunkOffset = 0
        chunk.frameLength = 0
        guard let converter else {
            try readFile(into: chunk)
            return
        }
        var conversionError: NSError?
        let status = converter.convert(to: chunk, error: &conversionError) { [self] _, inputStatus in
            guard let input = converterInput else {
                inputStatus.pointee = .endOfStream
                return nil
            }
            do {
                try readFile(into: input)
            } catch {
                readError = error
            }
            inputStatus.pointee = input.frameLength > 0 ? .haveData : .endOfStream
            return input.frameLength > 0 ? input : nil
        }
        if let readError {
            self.readError = nil
            throw readError
        }
        if status == .error { throw conversionError ?? PlaybackError.playbackStartFailed }
    }

    private func readFile(into buffer: AVAudioPCMBuffer) throws {
        buffer.frameLength = 0
        // Reading at the end is reported as an error by some system versions.
        guard file.framePosition < file.length else { return }
        try file.read(into: buffer)
    }
}
