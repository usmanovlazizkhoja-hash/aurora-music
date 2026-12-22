import XCTest
@testable import AURORAMusic

@MainActor
final class SongRecognitionTests: XCTestCase {
    private let listener = FakeSongListener()

    private func makeRecognition() throws -> SongRecognition {
        SongRecognition(
            listener: listener,
            defaults: try XCTUnwrap(UserDefaults(suiteName: "recognition-\(UUID().uuidString)"))
        )
    }

    func testTheRequestNamesTheShortcutAndTheWayBack() throws {
        let url = try XCTUnwrap(SongRecognition.requestURL)
        XCTAssertEqual(url.scheme, "shortcuts")
        XCTAssertEqual(url.host(), "x-callback-url")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(items?.first { $0.name == "name" }?.value, "Aurora")
        XCTAssertEqual(items?.first { $0.name == "x-success" }?.value, "auroramusic://recognized")
    }

    /// iOS opens AURORA at this address only if the built app declares it.
    func testTheAppDeclaresItsAddress() throws {
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]]
        let schemes = types?.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        XCTAssertEqual(schemes, [SongRecognition.scheme])
    }

    /// Plain http is allowed for radio streams and nothing else.
    func testInsecureAddressesAreAllowedForMediaOnly() throws {
        let rules = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "NSAppTransportSecurity") as? [String: Any])
        XCTAssertEqual(rules as? [String: Bool], ["NSAllowsArbitraryLoadsForMedia": true])
    }

    func testAnswersOfShortcuts() throws {
        let recognition = try makeRecognition()
        XCTAssertTrue(recognition.handle(try XCTUnwrap(URL(string: "auroramusic://recognized?result=Cadillac%0AMORGENSHTERN"))))
        XCTAssertEqual(recognition.outcome, .found("Cadillac – MORGENSHTERN"))
        XCTAssertTrue(recognition.handle(try XCTUnwrap(URL(string: "auroramusic://recognized?result="))))
        XCTAssertEqual(recognition.outcome, .nothing)
        XCTAssertTrue(recognition.handle(try XCTUnwrap(URL(string: "auroramusic://failed?errorMessage=No"))))
        XCTAssertEqual(recognition.outcome, .failed("No"))
        XCTAssertTrue(recognition.handle(try XCTUnwrap(URL(string: "auroramusic://cancelled"))))
        XCTAssertNil(recognition.outcome)
        XCTAssertFalse(recognition.handle(try XCTUnwrap(URL(string: "https://example.org/recognized?result=x"))))
        XCTAssertEqual(recognition.history, ["Cadillac – MORGENSHTERN"])
    }

    func testAuroraListensItselfFirst() async throws {
        let recognition = try makeRecognition()
        listener.result = .found("Song – Artist")
        await recognition.listen()
        XCTAssertEqual(recognition.outcome, .found("Song – Artist"))
        XCTAssertNil(recognition.refusal)
        XCTAssertFalse(recognition.isListening)
        listener.result = .noConnection
        await recognition.listen()
        XCTAssertEqual(recognition.outcome, .noConnection)
    }

    func testARefusalLeadsToTheSetupAndAFailedShortcutBackToIt() async throws {
        let recognition = try makeRecognition()
        listener.result = .unavailable("Missing entitlements")
        await recognition.listen()
        XCTAssertEqual(recognition.refusal, "Missing entitlements")
        XCTAssertNil(recognition.outcome)
        recognition.hasShortcut = true
        XCTAssertTrue(recognition.handle(try XCTUnwrap(URL(string: "auroramusic://failed?errorMessage=No%20shortcut"))))
        XCTAssertFalse(recognition.hasShortcut)
        XCTAssertEqual(recognition.outcome, .failed("No shortcut"))
        // Apple allows it later: the setup disappears.
        listener.result = .nothing
        await recognition.listen()
        XCTAssertNil(recognition.refusal)
    }

    func testReasonsOfShazam() {
        let offline = NSError(domain: "com.apple.ShazamKit", code: 202, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet),
        ])
        XCTAssertEqual(ShazamListener.result(of: offline), .noConnection)
        guard case .unavailable = ShazamListener.result(of: NSError(domain: "com.apple.ShazamKit", code: 202)) else {
            return XCTFail("A refusal must be recognised")
        }
    }

    func testTheReasonForUsingTheMicrophoneIsGiven() {
        let text = Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") as? String
        XCTAssertEqual(text?.isEmpty, false)
    }

    func testNamesInDifferentForms() {
        XCTAssertEqual(SongRecognition.songName(in: "Song by Artist"), "Song by Artist")
        XCTAssertEqual(SongRecognition.songName(in: "https://www.shazam.com/track/123/blinding-lights"), "blinding lights")
        XCTAssertEqual(SongRecognition.songName(in: "Song\nArtist\nhttps://www.shazam.com/track/123"), "Song – Artist")
        XCTAssertNil(SongRecognition.songName(in: "https://www.shazam.com/track/123"))
        XCTAssertNil(SongRecognition.songName(in: " \n "))
    }

    func testStationsAreRemembered() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "stations-\(UUID().uuidString)"))
        let station = OnlineTrack.sample("jazz", source: .radio)
        FavoriteStations(defaults: defaults).toggle(station)
        let later = FavoriteStations(defaults: defaults)
        XCTAssertEqual(later.stations, [station])
        later.toggle(station)
        XCTAssertTrue(FavoriteStations(defaults: defaults).stations.isEmpty)
    }
}
