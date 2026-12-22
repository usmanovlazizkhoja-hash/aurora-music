import AVFoundation
import Foundation

extension AudioSessionEvent {
    /// Translates an `AVAudioSession` notification into an event, or `nil` when the
    /// notification requires no playback decision or its payload is malformed.
    static func parse(_ notification: Notification) -> AudioSessionEvent? {
        switch notification.name {
        case AVAudioSession.interruptionNotification:
            guard
                let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                let type = AVAudioSession.InterruptionType(rawValue: rawType)
            else { return nil }
            switch type {
            case .began:
                return .interruptionBegan
            case .ended:
                let rawOptions = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
                return .interruptionEnded(shouldResume: options.contains(.shouldResume))
            @unknown default:
                return nil
            }

        case AVAudioSession.routeChangeNotification:
            guard
                let rawReason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason)
            else { return nil }
            return reason == .oldDeviceUnavailable ? .oldOutputDeviceUnavailable : nil

        case AVAudioSession.mediaServicesWereResetNotification:
            return .mediaServicesReset

        default:
            return nil
        }
    }
}

/// Observes `AVAudioSession` notifications and forwards parsed events on the main actor.
@MainActor
final class AudioSessionNotificationObserver: AudioSessionEventSource {
    private static let observedNames: [Notification.Name] = [
        AVAudioSession.interruptionNotification,
        AVAudioSession.routeChangeNotification,
        AVAudioSession.mediaServicesWereResetNotification,
    ]

    private let center: NotificationCenter
    private var tokens: [any NSObjectProtocol] = []

    init(center: NotificationCenter = .default) {
        self.center = center
    }

    func start(handler: @escaping @MainActor @Sendable (AudioSessionEvent) -> Void) {
        stop()
        tokens = Self.observedNames.map { name in
            // `queue: .main` guarantees the block runs on the main thread, which makes
            // `MainActor.assumeIsolated` valid. The non-Sendable `Notification` is parsed
            // here and never leaves the block.
            center.addObserver(forName: name, object: nil, queue: .main) { notification in
                guard let event = AudioSessionEvent.parse(notification) else { return }
                MainActor.assumeIsolated {
                    handler(event)
                }
            }
        }
    }

    func stop() {
        for token in tokens {
            center.removeObserver(token)
        }
        tokens.removeAll()
    }
}
