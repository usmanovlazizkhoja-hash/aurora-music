import AVFoundation

/// Borrows the audio session for the microphone. Playback sets its own category again before the
/// next song.
@MainActor
struct Microphone {
    enum Refusal: Error { case denied, busy }

    let audioSession: any AudioSessionControlling

    /// Call `close()` after success.
    func open() async throws {
        guard await AVAudioApplication.requestRecordPermission() else { throw Refusal.denied }
        try Task.checkCancellation()
        let system = AVAudioSession.sharedInstance()
        do {
            try system.setCategory(.record)
            try system.setActive(true)
        } catch {
            AppLog.audioSession.error("The microphone could not be used: \(error.localizedDescription, privacy: .public)")
            audioSession.invalidateConfiguration()
            throw Refusal.busy
        }
    }

    func close() {
        audioSession.invalidateConfiguration()
        audioSession.deactivate()
    }
}

/// Records a short piece of sound. Tests use a fake.
@MainActor
protocol SoundRecording: AnyObject {
    /// - Returns: The contents of a WAV file.
    func record(for duration: Duration) async throws -> Data
}

@MainActor
final class MicrophoneRecorder: SoundRecording {
    private let microphone: Microphone

    init(microphone: Microphone) { self.microphone = microphone }

    func record(for duration: Duration) async throws -> Data {
        try await microphone.open()
        defer { microphone.close() }
        let file = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: file) }
        let recorder = try AVAudioRecorder(url: file, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            // Enough to recognize a song, and half as much to send as CD quality.
            AVSampleRateKey: 22_050,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
        ])
        guard recorder.record() else { throw Microphone.Refusal.busy }
        defer { recorder.stop() }
        try await Task.sleep(for: duration)
        recorder.stop()
        return try Data(contentsOf: file)
    }
}
