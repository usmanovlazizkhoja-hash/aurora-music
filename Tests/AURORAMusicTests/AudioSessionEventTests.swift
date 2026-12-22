import AVFoundation
import XCTest
@testable import AURORAMusic

/// Tests the translation of `AVAudioSession` notifications into `AudioSessionEvent`s.
/// Notifications are constructed by hand; this verifies parsing, not how the real
/// system populates `userInfo` (which needs on-device verification).
final class AudioSessionEventParsingTests: XCTestCase {

    private func notification(_ name: Notification.Name, _ userInfo: [AnyHashable: Any]?) -> Notification {
        Notification(name: name, object: nil, userInfo: userInfo)
    }

    func testInterruptionBegan() {
        let note = notification(AVAudioSession.interruptionNotification, [
            AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue,
        ])
        XCTAssertEqual(AudioSessionEvent.parse(note), .interruptionBegan)
    }

    func testInterruptionEndedWithShouldResume() {
        let note = notification(AVAudioSession.interruptionNotification, [
            AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue,
            AVAudioSessionInterruptionOptionKey: AVAudioSession.InterruptionOptions.shouldResume.rawValue,
        ])
        XCTAssertEqual(AudioSessionEvent.parse(note), .interruptionEnded(shouldResume: true))
    }

    func testInterruptionEndedWithoutOptions() {
        let note = notification(AVAudioSession.interruptionNotification, [
            AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue,
        ])
        XCTAssertEqual(AudioSessionEvent.parse(note), .interruptionEnded(shouldResume: false))
    }

    func testInterruptionValuesBridgedAsNSNumberAreParsed() {
        let note = notification(AVAudioSession.interruptionNotification, [
            AVAudioSessionInterruptionTypeKey: NSNumber(value: AVAudioSession.InterruptionType.began.rawValue),
        ])
        XCTAssertEqual(AudioSessionEvent.parse(note), .interruptionBegan)
    }

    func testMalformedInterruptionIsIgnored() {
        XCTAssertNil(AudioSessionEvent.parse(notification(AVAudioSession.interruptionNotification, nil)))
        XCTAssertNil(AudioSessionEvent.parse(notification(AVAudioSession.interruptionNotification, [
            AVAudioSessionInterruptionTypeKey: "began",
        ])))
    }

    func testOldDeviceUnavailableRouteChange() {
        let note = notification(AVAudioSession.routeChangeNotification, [
            AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue,
        ])
        XCTAssertEqual(AudioSessionEvent.parse(note), .oldOutputDeviceUnavailable)
    }

    func testOtherRouteChangesAreIgnored() {
        let reasons: [AVAudioSession.RouteChangeReason] = [.newDeviceAvailable, .categoryChange, .routeConfigurationChange]
        for reason in reasons {
            let note = notification(AVAudioSession.routeChangeNotification, [
                AVAudioSessionRouteChangeReasonKey: reason.rawValue,
            ])
            XCTAssertNil(AudioSessionEvent.parse(note), "Reason \(reason.rawValue) should not produce an event")
        }
    }

    func testMediaServicesReset() {
        let note = notification(AVAudioSession.mediaServicesWereResetNotification, nil)
        XCTAssertEqual(AudioSessionEvent.parse(note), .mediaServicesReset)
    }

    func testUnrelatedNotificationIsIgnored() {
        XCTAssertNil(AudioSessionEvent.parse(notification(Notification.Name("Unrelated"), nil)))
    }
}

@MainActor
final class AudioSessionNotificationObserverTests: XCTestCase {

    func testObserverForwardsParsedEventsAndIgnoresIrrelevantOnes() async {
        let center = NotificationCenter()
        let observer = AudioSessionNotificationObserver(center: center)
        let received = EventRecorder()
        let delivered = self.expectation(description: "Two events delivered")
        delivered.expectedFulfillmentCount = 2

        observer.start { event in
            received.events.append(event)
            delivered.fulfill()
        }

        center.post(name: AVAudioSession.routeChangeNotification, object: nil, userInfo: [
            AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.newDeviceAvailable.rawValue,
        ])
        center.post(name: AVAudioSession.interruptionNotification, object: nil, userInfo: [
            AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue,
        ])
        center.post(name: AVAudioSession.routeChangeNotification, object: nil, userInfo: [
            AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue,
        ])

        await fulfillment(of: [delivered], timeout: 2)
        XCTAssertEqual(received.events, [.interruptionBegan, .oldOutputDeviceUnavailable])
        observer.stop()
    }

    func testStopRemovesObservers() async {
        let center = NotificationCenter()
        let observer = AudioSessionNotificationObserver(center: center)
        let received = EventRecorder()
        observer.start { event in received.events.append(event) }

        observer.stop()
        center.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
        // Give the main queue a chance to run anything that was (incorrectly) enqueued.
        try? await Task.sleep(for: .milliseconds(50))

        XCTAssertTrue(received.events.isEmpty)
    }
}

@MainActor
private final class EventRecorder {
    var events: [AudioSessionEvent] = []
}
