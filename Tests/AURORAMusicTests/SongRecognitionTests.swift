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

    /// Plain http is allowed for radio streams and nothing else.
    func testInsecureAddressesAreAllowedForMediaOnly() throws {
        let rules = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "NSAppTransportSecurity") as? [String: Any])
        XCTAssertEqual(rules as? [String: Bool], ["NSAllowsArbitraryLoadsForMedia": true])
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

    func testARefusalOfAppleLeadsToTheKeyAndTheKeyToAudD() async throws {
        let audD = FakeSongListener()
        let keys = FakeKeyStore()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "recognition-\(UUID().uuidString)"))
        let recognition = SongRecognition(shazam: listener, audD: audD, keys: keys, defaults: defaults)
        listener.result = .unavailable("Error 202")
        await recognition.listen()
        XCTAssertEqual(recognition.refusal, "Error 202")
        XCTAssertNil(recognition.outcome)
        XCTAssertTrue(recognition.needsKey)

        XCTAssertFalse(try recognition.useKey("my key is abc"))
        XCTAssertFalse(try recognition.useKey(""))
        XCTAssertTrue(recognition.needsKey)
        XCTAssertTrue(try recognition.useKey(" 0123456789abcdef\n"))
        XCTAssertEqual(keys.key, "0123456789abcdef")
        XCTAssertFalse(recognition.needsKey)

        audD.result = .found("Song – Artist")
        await recognition.listen()
        XCTAssertEqual(recognition.outcome, .found("Song – Artist"))
        XCTAssertEqual(listener.listens, 1)
        XCTAssertEqual(audD.listens, 1)
        // The key is found again after a restart.
        XCTAssertTrue(SongRecognition(shazam: listener, audD: audD, keys: keys, defaults: defaults).hasKey)

        audD.result = .limitReached
        await recognition.listen()
        XCTAssertEqual(recognition.outcome, .limitReached)
        XCTAssertTrue(recognition.hasKey)
        audD.result = .keyRejected
        await recognition.listen()
        XCTAssertEqual(recognition.outcome, .keyRejected)
        XCTAssertNil(keys.key)
        XCTAssertTrue(recognition.needsKey)
    }

    func testAudDCanBeTriedWithoutAKeyOfOnesOwn() async throws {
        let audD = FakeSongListener()
        let keys = FakeKeyStore()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "recognition-\(UUID().uuidString)"))
        let recognition = SongRecognition(shazam: listener, audD: audD, keys: keys, defaults: defaults)
        listener.result = .unavailable("Error 202")
        await recognition.listen()
        try recognition.startTrial()
        XCTAssertFalse(recognition.needsKey)
        XCTAssertTrue(recognition.isTrial)
        XCTAssertEqual(keys.key, "test")

        audD.result = .found("Song – Artist")
        await recognition.listen()
        XCTAssertEqual(recognition.outcome, .found("Song – Artist"))
        XCTAssertTrue(SongRecognition(shazam: listener, audD: audD, keys: keys, defaults: defaults).isTrial)
        audD.result = .limitReached
        await recognition.listen()
        XCTAssertEqual(recognition.outcome, .trialUsedUp)

        XCTAssertTrue(try recognition.useKey("0123456789abcdef"))
        XCTAssertFalse(recognition.isTrial)
        await recognition.listen()
        XCTAssertEqual(recognition.outcome, .limitReached)

        try recognition.startTrial()
        audD.result = .keyRejected
        await recognition.listen()
        XCTAssertEqual(recognition.outcome, .trialRefused)
        XCTAssertTrue(recognition.needsKey)
        XCTAssertFalse(recognition.isTrial)
    }

    func testShazamIsUsedAgainWhenAppleAllowsIt() async throws {
        let recognition = try makeRecognition()
        listener.result = .unavailable("Error 202")
        await recognition.listen()
        listener.result = .nothing
        await recognition.listen()
        XCTAssertNil(recognition.refusal)
        XCTAssertFalse(recognition.needsKey)
    }

    func testAudDReceivesTheRecordingAndTheKey() async throws {
        let client = FakeHTTPClient()
        client.answer("api.audd.io", #"{"status":"success","result":{"artist":"Artist","title":"Song","album":"A"}}"#)
        let audD = AudDListener(recorder: FakeRecorder(), client: client, keys: FakeKeyStore(key: "secret-key"))
        let result = await audD.listen()
        XCTAssertEqual(result, .found("Song – Artist"))
        let form = String(decoding: try XCTUnwrap(client.posted.first), as: UTF8.self)
        XCTAssertTrue(form.contains("name=\"api_token\"\r\n\r\nsecret-key\r\n"), form)
        XCTAssertTrue(form.contains("filename=\"sound.wav\"\r\nContent-Type: audio/wav\r\n\r\nsound\r\n--"), form)
        XCTAssertEqual(client.requests.map(\.absoluteString), ["https://api.audd.io/"])
    }

    func testARecognizedSongLeadsToItsVideo() async throws {
        let client = FakeHTTPClient()
        client.answer("api.audd.io", """
        {"status":"success","result":{"artist":"Artist","title":"Song","song_link":"https://lis.tn/NbkVb"}}
        """)
        let audD = AudDListener(recorder: FakeRecorder(), client: client, keys: FakeKeyStore(key: "k"))
        let recognition = SongRecognition(
            shazam: listener, audD: audD, keys: FakeKeyStore(key: "k"),
            defaults: try XCTUnwrap(UserDefaults(suiteName: "recognition-\(UUID().uuidString)"))
        )
        await recognition.listen()
        XCTAssertEqual(recognition.outcome, .found("Song – Artist"))
        let page = try XCTUnwrap(recognition.links["Song – Artist"])
        XCTAssertEqual(ServiceLinks.youTubeVideo(songPage: page)?.absoluteString, "https://lis.tn/NbkVb?youtube")
        let elsewhere = try XCTUnwrap(URL(string: "https://example.com/song"))
        XCTAssertNil(ServiceLinks.youTubeVideo(songPage: elsewhere))
    }

    func testALongerRecordingFollowsOnlyWhenTheShortOneIsNotEnough() async {
        let client = FakeHTTPClient()
        client.answer("api.audd.io", #"{"status":"success","result":null}"#)
        let recorder = FakeRecorder()
        let result = await AudDListener(recorder: recorder, client: client, keys: FakeKeyStore(key: "k")).listen()
        XCTAssertEqual(result, .nothing)
        XCTAssertEqual(recorder.lengths, AudDListener.lengths)

        let answering = FakeHTTPClient()
        answering.answer("api.audd.io", #"{"status":"success","result":{"artist":"A","title":"S"}}"#)
        let quick = FakeRecorder()
        _ = await AudDListener(recorder: quick, client: answering, keys: FakeKeyStore(key: "k")).listen()
        XCTAssertEqual(quick.lengths.count, 1)
    }

    func testAnswersOfAudD() async throws {
        let answers: [(String, ListenResult)] = [
            (#"{"status":"success","result":null}"#, .nothing),
            (#"{"status":"success","result":[]}"#, .nothing),
            (#"{"status":"error","error":{"error_code":900,"error_message":"Wrong"}}"#, .keyRejected),
            (#"{"status":"error","error":{"error_code":902,"error_message":"Limit"}}"#, .limitReached),
            (#"{"status":"error","error":{"error_code":300,"error_message":"Small"}}"#, .nothing),
            (#"{"status":"error","error":{"error_code":19,"error_message":"Other"}}"#, .unavailable("Other (19)")),
        ]
        for (answer, expected) in answers {
            let client = FakeHTTPClient()
            client.answer("api.audd.io", answer)
            let result = try await AudDCatalog(client: client).song(in: Data(), key: "k")
            XCTAssertEqual(result, expected, answer)
        }
    }

    func testProblemsBeforeAudDAnswers() async {
        let client = FakeHTTPClient()
        client.fail("api.audd.io", .noConnection)
        let recorder = FakeRecorder()
        let audD = AudDListener(recorder: recorder, client: client, keys: FakeKeyStore(key: "k"))
        let offline = await audD.listen()
        XCTAssertEqual(offline, .noConnection)
        recorder.result = .failure(Microphone.Refusal.denied)
        let denied = await audD.listen()
        XCTAssertEqual(denied, .microphoneDenied)
        recorder.result = .failure(Microphone.Refusal.busy)
        let busy = await audD.listen()
        XCTAssertEqual(busy, .microphoneBusy)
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
