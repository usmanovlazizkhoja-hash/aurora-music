import XCTest
@testable import AURORAMusic

@MainActor
final class SongRecognitionTests: XCTestCase {
    private func makeRecognition() throws -> SongRecognition {
        SongRecognition(defaults: try XCTUnwrap(UserDefaults(suiteName: "recognition-\(UUID().uuidString)")))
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
