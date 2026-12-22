import AVFoundation
import Foundation

/// `AudioSessionControlling` backed by `AVAudioSession`.
///
/// The session is configured and activated lazily, right before playback, so that
/// launching AURORA does not interrupt audio from other apps.
@MainActor
final class SystemAudioSessionController: AudioSessionControlling {
    private let session: AVAudioSession
    private var isConfigured = false

    init(session: AVAudioSession = .sharedInstance()) {
        self.session = session
    }

    func activate() throws {
        if !isConfigured {
            try session.setCategory(.playback, mode: .default, options: [])
            isConfigured = true
        }
        try session.setActive(true)
    }

    func deactivate() {
        do {
            try session.setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            AppLog.audioSession.error("Audio session deactivation failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func invalidateConfiguration() {
        isConfigured = false
    }
}
