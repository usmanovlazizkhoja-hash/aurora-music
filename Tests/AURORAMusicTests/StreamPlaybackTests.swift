import XCTest
@testable import AURORAMusic

/// Plays through the system's real player. A file address stands in for the internet.
@MainActor
final class StreamPlaybackTests: XCTestCase {
    func testTheSystemPlayerReportsStartProgressAndEnd() async throws {
        let engine = AVPlayerStreamEngine()
        var received: [StreamEvent] = []
        let finished = expectation(description: "finished")
        engine.onEvent = { event in
            received.append(event)
            if event == .finished { finished.fulfill() }
        }
        engine.load(try XCTUnwrap(Bundle(for: Self.self).url(forResource: "tone-cbr", withExtension: "mp3")))
        engine.play()
        await fulfillment(of: [finished], timeout: 20)
        XCTAssertTrue(received.contains(.playing))
        XCTAssertGreaterThan(engine.duration, 0.5)
        engine.stop()
    }

    func testTheEqualizerReceivesTheStream() async throws {
        let engine = AVPlayerStreamEngine()
        let finished = expectation(description: "finished")
        engine.onEvent = { if $0 == .finished { finished.fulfill() } }
        engine.audioSettings.isEqualizerEnabled = true
        engine.load(try XCTUnwrap(Bundle(for: Self.self).url(forResource: "tone-cbr", withExtension: "mp3")))
        engine.play()
        await fulfillment(of: [finished], timeout: 20)
        XCTAssertGreaterThan(engine.effects.processedFrames, 10_000)
        engine.stop()
    }

    func testAMissingAddressIsReported() async {
        let engine = AVPlayerStreamEngine()
        let failed = expectation(description: "failed")
        failed.assertForOverFulfill = false
        engine.onEvent = { if $0 == .failed { failed.fulfill() } }
        engine.load(URL(filePath: "/nowhere/nothing.mp3"))
        engine.play()
        await fulfillment(of: [failed], timeout: 20)
        engine.stop()
    }
}
