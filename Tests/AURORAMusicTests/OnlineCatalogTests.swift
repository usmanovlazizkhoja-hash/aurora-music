import UIKit
import XCTest
@testable import AURORAMusic

final class OnlineCatalogTests: XCTestCase {
    private let client = FakeHTTPClient()

    func testAudiusOffersDownloadsOnlyWhenTheAuthorAllowsThem() async throws {
        client.answer("tracks/search", """
        {"data":[
          {"id":"a1","title":"Open","user":{"name":"Anna"},"duration":125,"permalink":"/anna/open",
           "artwork":{"150x150":"https://c.example/s.jpg","480x480":"https://c.example/m.jpg","mirrors":["https://x.example"]},
           "is_streamable":true,"is_downloadable":true,"license":"Attribution CC BY"},
          {"id":"b2","title":"Listen only","user":{"name":"Boris"},"duration":60,"is_downloadable":false},
          {"id":"c3","title":"Followers download","user":{"name":"C"},"is_downloadable":true,"is_download_gated":true},
          {"id":"d4","title":"Paid","user":{"name":"D"},"is_stream_gated":true},
          {"title":"No identifier"}
        ]}
        """)
        let songs = try await AudiusCatalog(client: client).search("night & day")

        XCTAssertEqual(songs.map(\.title), ["Open", "Listen only", "Followers download"])
        XCTAssertEqual(songs[0].artworkURL?.absoluteString, "https://c.example/m.jpg")
        XCTAssertEqual(songs[0].pageURL?.absoluteString, "https://audius.co/anna/open")
        XCTAssertEqual(songs[0].downloadURL, songs[0].streamURL)
        XCTAssertEqual(songs[0].streamURL.path(), "/v1/tracks/a1/stream")
        XCTAssertNil(songs[1].downloadURL)
        XCTAssertNil(songs[2].downloadURL)
        let request = try XCTUnwrap(client.requests.first?.absoluteString)
        XCTAssertTrue(request.contains("query=night%20%26%20day"), request)
    }

    func testOnlySavableSongsAreShownOnRequest() async throws {
        client.answer("has_downloads=true", """
        {"data":[
          {"id":"a","title":"Open","user":{"name":"A"},"is_downloadable":true,"access":{"stream":true,"download":true}},
          {"id":"b","title":"Paid","user":{"name":"B"},"is_downloadable":true,"access":{"stream":true,"download":false}}
        ]}
        """)
        let songs = try await AudiusCatalog(client: client).search("x", savable: true)
        XCTAssertEqual(songs.map(\.title), ["Open"])
    }

    func testPopularSongsToDownloadAreNotRepeated() async throws {
        client.answer("sort_method=popular", """
        {"data":[
          {"id":"a","title":"Open","user":{"name":"A"},"is_downloadable":true},
          {"id":"b","title":"Listen only","user":{"name":"B"},"is_downloadable":false}
        ]}
        """)
        let songs = try await AudiusCatalog(client: client).popularSavable(MusicGenre.rock.filter)
        XCTAssertEqual(songs.map(\.title), ["Open"])
        XCTAssertEqual(client.requests.count, 2)
        XCTAssertTrue(client.requests.allSatisfy { $0.absoluteString.contains("genre=Rock") })
    }

    @MainActor
    func testAMoodCollectsSongsOfFittingLength() async {
        client.answer("has_downloads=true", """
        {"data":[{"id":"a","title":"Song","user":{"name":"U"},"is_downloadable":true,"duration":180},
        {"id":"b","title":"Ringtone","user":{"name":"U"},"is_downloadable":true,"duration":20},
        {"id":"c","title":"Hour","user":{"name":"U"},"is_downloadable":true,"duration":3600}]}
        """)
        client.answer("api.audius.co", #"{"data":[{"id":"d","title":"Stream","user":{"name":"U"},"duration":200}]}"#)
        client.answer("archive.org", #"{"response":{"docs":[]}}"#)
        let browser = OnlineBrowser(client: client)
        let songs = await browser.songs(of: .mood(.sleep))
        XCTAssertEqual(songs?.items.map(\.title), ["Song", "Stream"])
        _ = await browser.albums(of: .mood(.sleep))
        let addresses = client.requests.map(\.absoluteString)
        XCTAssertEqual(addresses.filter { $0.contains("audius") && $0.contains("genre=Ambient&genre=Classical&mood=Peaceful") }.count, 3)
        XCTAssertEqual(addresses.filter { $0.contains("archive.org") && $0.contains("meditation") }.count, 1)
        XCTAssertEqual(addresses.count, 4)
    }

    func testAPlaylistHasManyArtistsAndDownloadsFirst() {
        var songs = (0..<5).map { index in
            var song = OnlineTrack.sample("a\(index)")
            song.duration = 200
            return song
        }
        let savable = OnlineTrack(
            id: "b", source: .audius, title: "b", artist: "Other", duration: 200,
            streamURL: songs[0].streamURL, downloadURL: songs[0].streamURL
        )
        songs += [savable, savable]
        XCTAssertEqual(MusicCollection.arranged(songs, savableFirst: true).map(\.title), ["b", "a0", "a1", "a2"])
        XCTAssertEqual(MusicCollection.arranged(songs, savableFirst: false).map(\.title), ["a0", "a1", "a2", "b"])
        XCTAssertEqual(Set(MusicCollection.all).count, MusicCollection.all.count)
    }

    private func chart(_ songs: [(Int, String)]) -> String {
        let entries = songs.map {
            """
            {"im:name":{"label":"\($0.1)"},"im:artist":{"label":"Star"},"im:image":[{"label":"https://i/55.png"},{"label":"https://i/170.png"}],
            "link":[{"attributes":{"rel":"alternate","href":"https://music.apple.com/\($0.0)"}},{"attributes":{"rel":"enclosure","href":"https://a/\($0.0).m4a"}}],
            "id":{"label":"x","attributes":{"im:id":"\($0.0)"}}}
            """
        }
        return #"{"feed":{"entry":["# + entries.joined(separator: ",") + "]}}"
    }

    @MainActor
    func testTheWorldListJoinsCountriesAndSurvivesASilentOne() async {
        client.answer("/us/rss", chart([(1, "Only here"), (2, "Everywhere")]))
        client.answer("/gb/rss", chart([(2, "Everywhere"), (3, "Third")]))
        client.answer("/de/rss", chart([(2, "Everywhere")]))
        client.answer("/uz/rss", #"{"feed":{}}"#)
        let browser = OnlineBrowser(client: client)
        XCTAssertEqual(browser.chart(of: nil), .loading)
        await browser.loadChart(of: nil)
        let songs = browser.chart(of: nil).items
        XCTAssertEqual(songs.map(\.title), ["Everywhere", "Only here", "Third"])
        XCTAssertEqual(songs.first?.excerptURL?.absoluteString, "https://a/2.m4a")
        XCTAssertEqual(songs.first?.artworkURL?.absoluteString, "https://i/170.png")
        let count = client.requests.count
        await browser.loadChart(of: nil)
        XCTAssertEqual(client.requests.count, count, "A list is loaded once")
        await browser.loadChart(of: "UZ")
        XCTAssertEqual(browser.chart(of: "UZ"), .loaded([]))
        await browser.loadChart(of: "FR")
        guard case .failed = browser.chart(of: "FR") else { return XCTFail("An error must be told") }
        XCTAssertEqual(Array(OnlineBrowser.countries(own: "KZ").prefix(2)), ["KZ", "RU"])
        XCTAssertEqual(OnlineBrowser.countries(own: "RU").filter { $0 == "RU" }.count, 1)
        XCTAssertEqual(OnlineBrowser.countries(own: "001").first, "RU")
        XCTAssertEqual(OnlineBrowser.homeCountry("UZ"), "UZ")
        XCTAssertNil(OnlineBrowser.homeCountry("001"))
    }

    @MainActor
    func testSongsOnlyForListeningAreApart() async {
        client.answer("api.audius.co", #"{"data":[{"id":"a","title":"A","user":{"name":"U"}},{"id":"b","title":"B","user":{"name":"U"},"is_downloadable":true}]}"#)
        let browser = OnlineBrowser(client: client)
        for text in ["", "x"] {
            await browser.loadMusic(matching: text)
            XCTAssertEqual(browser.songs.items.map(\.title), ["B"])
            XCTAssertEqual(browser.listening.items.map(\.title), ["A"])
        }
    }

    func testArchiveAlbumsNameTheirLicence() async throws {
        client.answer("advancedsearch", """
        {"response":{"docs":[
          {"identifier":"rel-01","title":"First","creator":["One","Two"],"licenseurl":"http://creativecommons.org/licenses/by-nc-sa/3.0/"},
          {"identifier":"rel-02","title":1984}
        ]}}
        """)
        let albums = try await ArchiveCatalog(client: client).albums(matching: "ambient: (night)")

        XCTAssertEqual(albums.map(\.title), ["First", "1984"])
        XCTAssertEqual(albums.map(\.artist), ["One, Two", Track.unknownArtist])
        let query = URLComponents(url: try XCTUnwrap(client.requests.first), resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "q" }?.value
        XCTAssertEqual(query?.contains("(title:(ambient) OR creator:(ambient) OR subject:(ambient)) AND (title:(night)"), true, query ?? "")
        XCTAssertEqual(query?.contains("creativecommons"), true)
    }

    func testConcertsOfArtistsWhoPermitOnlyListeningCannotBeSaved() async throws {
        client.answer("advancedsearch", """
        {"response":{"docs":[
          {"identifier":"c1","title":"Band Live at Hall on 2008-06-14","creator":"Band","collection":["Band","etree"]},
          {"identifier":"c2","title":"Dead Live at Hall","creator":"Dead","collection":["Dead","etree","stream_only"]}
        ]}}
        """)
        client.answer("metadata", #"{"files":[{"name":"1.mp3","title":"One"}]}"#)
        let catalog = ArchiveCatalog(client: client)
        let concerts = try await catalog.concerts(matching: "")

        XCTAssertEqual(concerts.map(\.title), ["Live at Hall on 2008-06-14", "Live at Hall"])
        XCTAssertEqual(concerts.map(\.allowsSaving), [true, false])
        XCTAssertEqual(concerts[0].license, ArchiveCatalog.concertTerms)
        XCTAssertNil(LicenseLabel.address(ArchiveCatalog.concertTerms))
        let free = try await catalog.tracks(of: concerts[0])
        let listenOnly = try await catalog.tracks(of: concerts[1])
        XCTAssertNotNil(free.first?.downloadURL)
        XCTAssertNil(listenOnly.first?.downloadURL)
        XCTAssertNotNil(listenOnly.first?.streamURL)
    }

    func testOldRecordsAreLimitedToThoseFreeOfCopyrightAndSayWhy() async throws {
        client.answer("advancedsearch", """
        {"response":{"docs":[
          {"identifier":"78_lolita","title":"Lolita","creator":["Enrico Caruso","Buzzi"]},
          {"identifier":"odeon-10008-b","title":"March","licenseurl":"https://creativecommons.org/licenses/by-nc-nd/4.0/"}
        ]}}
        """)
        let records = try await ArchiveCatalog(client: client).records(matching: "caruso")

        XCTAssertEqual(records.map(\.license), [
            ArchiveCatalog.recordTerms, "https://creativecommons.org/licenses/by-nc-nd/4.0/",
        ])
        XCTAssertEqual(records.map(\.allowsSaving), [true, true])
        let query = URLComponents(url: try XCTUnwrap(client.requests.first), resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "q" }?.value ?? ""
        XCTAssertTrue(query.contains("(collection:georgeblood AND date:[1890-01-01 TO 1925-12-31])"), query)
        XCTAssertTrue(query.contains("creator:(caruso)"), query)
    }

    func testARecordDatedLaterAfterAllCannotBeDownloaded() async throws {
        client.answer("metadata/early", #"{"metadata":{"date":"1921-04-02"},"files":[{"name":"1.mp3"}]}"#)
        client.answer("metadata/late", #"{"metadata":{"date":"1907 - 1936"},"files":[{"name":"1.mp3"}]}"#)
        func link(_ id: String) async throws -> URL? {
            let record = OnlineAlbum(id: id, title: id, artist: "A", artworkURL: nil, license: ArchiveCatalog.recordTerms)
            return try await ArchiveCatalog(client: client).tracks(of: record).first?.downloadURL
        }
        let early = try await link("early")
        let late = try await link("late")
        XCTAssertNotNil(early)
        XCTAssertNil(late)
        XCTAssertFalse(ArchiveCatalog.isBefore1926(nil))
    }

    func testTheArtistIsNotRepeatedInTheTitle() {
        XCTAssertEqual(ArchiveCatalog.title("Anna - Rain", without: "Anna"), "Rain")
        XCTAssertEqual(ArchiveCatalog.title("Anna - ", without: "Anna"), "Anna - ")
        XCTAssertEqual(ArchiveCatalog.title("Rain - Anna", without: "Anna"), "Rain - Anna")
        XCTAssertEqual(ArchiveCatalog.title("Rain", without: nil), "Rain")
        XCTAssertEqual(ArchiveCatalog.title("[SCL177] Anna \u{200E}— Rain", without: "Anna"), "Rain")
        XCTAssertEqual(ArchiveCatalog.title("Anna - Rain (Single, 2013) [SCL093]", without: "Anna"), "Rain (Single, 2013)")
        XCTAssertEqual(ArchiveCatalog.title("Hits [2023]", without: nil), "Hits [2023]")
    }

    @MainActor
    func testAGenreNarrowsTheSuggestionsButNotASearch() async {
        client.answer("api.audius.co", #"{"data":[]}"#)
        client.answer("advancedsearch", #"{"response":{"docs":[]}}"#)
        client.answer("itunes.apple.com", #"{"results":[]}"#)
        let browser = OnlineBrowser(client: client)
        await browser.loadMusic(matching: "", genre: .hipHop)
        let addresses = client.requests.map(\.absoluteString)
        XCTAssertTrue(addresses.contains { $0.contains("genre=Hip-Hop/Rap") }, "\(addresses)")
        XCTAssertTrue(addresses.contains { $0.contains("hiphop") })
        XCTAssertFalse(addresses.contains { $0.contains("etree") || $0.contains("georgeblood") })
        XCTAssertEqual(browser.concerts, .loaded([]))
        XCTAssertEqual(browser.records, .loaded([]))

        await browser.loadMusic(matching: "rain", genre: .hipHop)
        let later = client.requests.dropFirst(addresses.count).map(\.absoluteString)
        XCTAssertFalse(later.contains { $0.contains("genre=") || $0.contains("hiphop") })
        XCTAssertTrue(later.contains { $0.contains("etree") })
        XCTAssertTrue(later.contains { $0.contains("georgeblood") })
    }

    func testArchiveKeepsTheBestMP3OfEachSongInOrder() async throws {
        client.answer("metadata/rel-01", """
        {"files":[
          {"name":"b two.flac","format":"Flac","source":"original"},
          {"name":"b two.mp3","format":"VBR MP3","original":"b two.flac","title":"Two","track":"2/2","length":"3:35"},
          {"name":"b two_64kb.mp3","format":"64Kbps MP3","original":"b two.flac","track":"2"},
          {"name":"a.mp3","format":"VBR MP3","title":"One","track":1,"length":"61.5"},
          {"name":"hidden.mp3","format":"VBR MP3","private":"true"},
          {"name":"cover.jpg","format":"JPEG"}
        ]}
        """)
        let album = OnlineAlbum(id: "rel-01", title: "First", artist: "One", artworkURL: nil, license: nil)
        let tracks = try await ArchiveCatalog(client: client).tracks(of: album)

        XCTAssertEqual(tracks.map(\.title), ["One", "Two"])
        XCTAssertEqual(tracks.map(\.duration), [61.5, 215])
        XCTAssertEqual(tracks[1].downloadURL?.absoluteString, "https://archive.org/download/rel-01/b%20two.mp3")
        XCTAssertEqual(tracks[1].artist, "One")
    }

    func testAnAlbumWithoutMusicIsAnError() async {
        client.answer("metadata", #"{"files":[{"name":"cover.jpg"}]}"#)
        let album = OnlineAlbum(id: "x", title: "X", artist: "X", artworkURL: nil, license: nil)
        do {
            _ = try await ArchiveCatalog(client: client).tracks(of: album)
            XCTFail("An error was expected")
        } catch {
            XCTAssertEqual(error as? OnlineError, .nothingPlayable)
        }
    }

    func testRadioSkipsStationsIOSCannotPlayAndTriesTheNextServer() async throws {
        client.fail("de1.api", .unavailable(service: "de1"))
        client.answer("fi1.api", """
        [{"stationuuid":"1","name":" Jazz ","url_resolved":"https://r.example/jazz","country":"Uzbekistan","codec":"MP3","bitrate":128},
         {"stationuuid":"2","name":"Same stream","url_resolved":"https://r.example/jazz","codec":"MP3"},
         {"stationuuid":"3","name":"Not a web address","url_resolved":"rtsp://r.example/a","codec":"MP3"},
         {"stationuuid":"4","name":"Ogg","url_resolved":"https://r.example/o","codec":"OGG"}]
        """)
        let stations = try await RadioCatalog(client: client).stations(named: "jazz", country: "UZ")

        XCTAssertEqual(stations.map(\.title), ["Jazz"])
        XCTAssertEqual(stations.first?.artist, "Uzbekistan · MP3 128")
        XCTAssertEqual(stations.first?.isLive, true)
        XCTAssertEqual(client.requests.last?.absoluteString.contains("countrycode=UZ"), true)
    }

    func testTopSongsOfArtistsTakeTurnsAndADuetIsShownOnce() async throws {
        func song(_ id: Int, _ name: String) -> String {
            #"{"wrapperType":"track","trackId":\#(id),"trackName":"\#(name)","artistName":"A","trackViewUrl":"https://music.apple.com/\#(id)","previewUrl":"https://a.example/\#(id).m4a"}"#
        }
        let client = FakeHTTPClient()
        client.answer("lookup", #"{"results":[{"wrapperType":"artist","artistId":1},"# + song(10, "First") + "," + song(11, "Duet")
            + #",{"wrapperType":"artist","artistId":2},"# + song(11, "Duet") + "," + song(20, "Second") + "]}")
        let songs = try await AppleCatalog(client: client).topSongs(ofArtists: [1, 2], country: "uz")
        XCTAssertEqual(songs.map(\.title), ["First", "Duet", "Second"])
        XCTAssertTrue(try XCTUnwrap(client.requests.first).absoluteString.contains("country=uz"))
    }

    func testNewSongsAreOfTheLastYearAndRemixesComeLast() async throws {
        func song(_ id: Int, _ name: String, _ date: String) -> String {
            #",{"wrapperType":"track","trackId":\#(id),"trackName":"\#(name)","artistName":"A","trackViewUrl":"https://music.apple.com/\#(id)","releaseDate":"\#(date)T07:00:00Z"}"#
        }
        let client = FakeHTTPClient()
        client.answer("sort=recent", #"{"results":[{"wrapperType":"artist"}"# + song(1, "Old", "2019-01-01")
            + song(2, "Summer (Remix)", "2026-11-01") + song(3, "Summer", "2026-05-01") + song(4, "Announced", "2027-02-01")
            + #",{"wrapperType":"artist"}"# + song(5, "Autumn", "2026-10-01") + #",{"wrapperType":"artist"}]}"#)
        let now = try Date("2026-12-26T00:00:00Z", strategy: .iso8601)
        let songs = try await AppleCatalog(client: client)
            .newSongs(ofArtists: [1, 2, 3], country: "uz", since: now.addingTimeInterval(-365 * 86_400), now: now)
        XCTAssertEqual(songs.map(\.title), ["Autumn", "Summer", "Summer (Remix)"])
    }

    @MainActor
    func testAHitListShowsItsFreeAlbumsInTheChosenOrder() async {
        let client = FakeHTTPClient()
        client.answer("lookup", #"{"results":[{"wrapperType":"artist"},{"wrapperType":"track","trackId":1,"trackName":"Hit","artistName":"A","trackViewUrl":"https://music.apple.com/1"}]}"#)
        client.answer("advancedsearch", #"{"response":{"docs":[{"identifier":"EXT33","title":"B","licenseurl":"https://creativecommons.org/licenses/by/4.0/"},{"identifier":"SCL177","title":"A"},{"identifier":"other","title":"C"}]}}"#)
        let browser = OnlineBrowser(client: client)
        await browser.loadHits(of: .russian)
        XCTAssertEqual(browser.hits(of: .russian).items.map(\.title), ["Hit"])
        XCTAssertEqual(browser.freeAlbums(of: .russian).map(\.id), ["SCL177", "EXT33"])
        // A second visit soon after uses what is there.
        let count = client.requests.count
        await browser.loadHits(of: .russian)
        XCTAssertEqual(client.requests.count, count)
    }

    func testEveryPlaylistHasAPicture() {
        for name in HitList.allCases.map(\.rawValue) + MusicCollection.all.map(\.coverName) {
            XCTAssertNotNil(UIImage(named: "Cover-\(name)"), name)
        }
    }

    func testTheOwnCountrysHitsComeFirst() {
        XCTAssertEqual(HitList.ordered(own: "UZ").first, .uzbek)
        XCTAssertEqual(HitList.ordered(own: "KZ").first, .kazakh)
        XCTAssertEqual(HitList.ordered(own: "US").first, .uzbek)
        XCTAssertEqual(Set(HitList.ordered(own: "TR")), Set(HitList.allCases))
        for list in HitList.allCases {
            if case let .artists(artists, _) = list.source { XCTAssertEqual(Set(artists).count, artists.count) }
        }
    }

    @MainActor
    func testRadioOfOtherCountriesNeedsPro() {
        XCTAssertEqual(OnlineBrowser.freeCountries(own: "UZ"), ["UZ", "RU"])
        XCTAssertEqual(OnlineBrowser.freeCountries(own: "KZ"), ["KZ", "RU", "UZ"])
        XCTAssertEqual(OnlineBrowser.radioCountries(chosen: "RU", isPro: false, own: "UZ"), ["RU"])
        // Without Pro, neither another country nor the whole world is opened.
        XCTAssertEqual(OnlineBrowser.radioCountries(chosen: "US", isPro: false, own: "UZ"), ["UZ", "RU"])
        XCTAssertEqual(OnlineBrowser.radioCountries(chosen: nil, isPro: false, own: "UZ"), ["UZ", "RU"])
        XCTAssertEqual(OnlineBrowser.radioCountries(chosen: "US", isPro: true, own: "UZ"), ["US"])
        XCTAssertEqual(OnlineBrowser.radioCountries(chosen: nil, isPro: true, own: "UZ"), [])
    }

    func testStationsOfSeveralCountriesKeepTheirOrder() async throws {
        let client = FakeHTTPClient()
        client.answer("countrycode=UZ", #"[{"stationuuid":"1","name":"Tashkent","url_resolved":"https://r.example/uz","codec":"MP3"}]"#)
        client.answer("countrycode=RU", #"[{"stationuuid":"2","name":"Moscow","url_resolved":"https://r.example/ru","codec":"MP3"}]"#)
        let stations = try await RadioCatalog(client: client).stations(named: "fm", countries: ["UZ", "RU"])
        XCTAssertEqual(stations.map(\.title), ["Tashkent", "Moscow"])
        XCTAssertEqual(client.requests.count, 2)
    }

    func testWithoutInternetRadioDoesNotAskEveryServer() async {
        client.fail("radio-browser", .noConnection)
        do {
            _ = try await RadioCatalog(client: client).stations()
            XCTFail("An error was expected")
        } catch {
            XCTAssertEqual(error as? OnlineError, .noConnection)
        }
        XCTAssertEqual(client.requests.count, 1)
    }

    func testWellKnownSongsLinkToServices() async throws {
        client.answer("itunes.apple.com", """
        {"resultCount":1,"results":[{"trackId":7,"trackName":"Song","artistName":"A & B",
         "artworkUrl100":"https://i.example/a.jpg","trackViewUrl":"https://music.apple.com/us/album/song/7","previewUrl":"https://audio.example/7.m4a"}]}
        """)
        let songs = try await AppleCatalog(client: client).songs(matching: "song")
        let song = try XCTUnwrap(songs.first)
        let excerpt = try XCTUnwrap(song.excerpt)
        XCTAssertTrue(excerpt.isExcerpt)
        XCTAssertNil(excerpt.downloadURL, "Apple does not allow saving excerpts")
        XCTAssertEqual(excerpt.pageURL, song.appleMusicURL)
        XCTAssertEqual(song.appleMusicURL.host(), "music.apple.com")
        XCTAssertEqual(ServiceLinks.youTube(song.searchText)?.absoluteString, "https://www.youtube.com/results?search_query=A%20%26%20B%20Song")
        XCTAssertEqual(WebPage.youTube(song.searchText)?.url, ServiceLinks.youTube(song.searchText))
        XCTAssertEqual(ServiceLinks.spotify("AC/DC")?.host(), "open.spotify.com")
    }

    @MainActor
    func testOneBrokenSourceDoesNotHideTheOthers() async {
        client.answer("api.audius.co", #"{"data":[{"id":"a","title":"T","user":{"name":"U"},"is_downloadable":true}]}"#)
        client.fail("archive.org", .unavailable(service: "archive.org"))
        client.answer("itunes.apple.com", #"{"results":[]}"#)
        let browser = OnlineBrowser(client: client)
        await browser.loadMusic(matching: "Artist – Title")

        XCTAssertEqual(browser.songs.items.map(\.title), ["T"])
        guard case .failed = browser.albums else { return XCTFail("The error must be shown") }
        XCTAssertEqual(browser.famousSongs, .loaded([]))
        XCTAssertTrue(client.requests.contains { $0.absoluteString.contains("query=Artist%20Title") })

        let count = client.requests.count
        await browser.loadMusic(matching: "Artist – Title")
        XCTAssertEqual(client.requests.count, count, "The same search must not be repeated")
        await browser.loadMusic(matching: "Artist – Title", force: true)
        XCTAssertGreaterThan(client.requests.count, count)
    }

    /// Seen on a device: the full name of a recognized cover is in no catalogue.
    @MainActor
    func testARecognizedSongIsAlsoSearchedByItsNameAlone() async {
        client.answer("itunes.apple.com/search?term=Cheap%20Thrill&", """
        {"results":[{"trackId":7,"trackName":"Cheap Thrills","artistName":"Sia","trackViewUrl":"https://music.apple.com/7"}]}
        """)
        client.answer("itunes.apple.com", #"{"results":[]}"#)
        client.answer("query=Cheap%20Thrill&", """
        {"data":[{"id":"a","title":"Another","user":{"name":"U"},"is_downloadable":true},
        {"id":"b","title":"Cheap Thrill","user":{"name":"U"},"is_downloadable":true}]}
        """)
        client.answer("api.audius.co", #"{"data":[]}"#)
        client.answer("archive.org", #"{"response":{"docs":[]}}"#)
        let browser = OnlineBrowser(client: client)
        await browser.loadMusic(matching: "Cheap Thrill (Live) – Cover Singer")
        XCTAssertEqual(browser.famousSongs.items.map(\.title), ["Cheap Thrills"])
        XCTAssertEqual(browser.songs.items.map(\.title), ["Cheap Thrill"])
    }

    @MainActor
    func testShorterSearches() {
        XCTAssertEqual(OnlineBrowser.searches(for: "rain"), ["rain"])
        XCTAssertEqual(OnlineBrowser.searches(for: ""), [])
        XCTAssertEqual(
            OnlineBrowser.searches(for: "Song (Live) – Artist"), ["Song (Live) Artist", "Song Artist", "Song"]
        )
    }

    func testTheNameOfARecognizedSongIsTakenApart() throws {
        let name = HeardSongName("Song – Part Two – Artist")
        XCTAssertEqual(name.title, "Song – Part Two")
        XCTAssertEqual(name.artist, "Artist")
        XCTAssertEqual(HeardSongName("Song by Artist").searchText, "Song by Artist")
        let link = try XCTUnwrap(URL(string: "https://music.apple.com/1"))
        let other = CatalogSong(id: 1, title: "Song", artist: "Other", artworkURL: nil, appleMusicURL: link)
        let same = CatalogSong(id: 2, title: "Song (Remastered)", artist: "Artist & Friend", artworkURL: nil, appleMusicURL: link)
        XCTAssertEqual(HeardSongName("Song – Artist").match(in: [other, same]), same)
        XCTAssertNil(HeardSongName("Song – Artist").match(in: [other]))
    }

    @MainActor
    func testSongsThatFitTheSearchComeFirst() {
        let songs = [
            OnlineTrack.sample("Loving You Still"), .sample("Something else"), .sample("Still Loving You", download: true),
        ]
        XCTAssertEqual(
            OnlineBrowser.matchesFirst(for: "still  loving you", in: songs).map(\.title),
            ["Loving You Still", "Still Loving You", "Something else"]
        )
    }

    func testBadgesOfAppleAreInTheApp() {
        XCTAssertNotNil(UIImage(named: "AppleMusicBadge"))
        XCTAssertNotNil(UIImage(named: "AppleMusicBadgeRu"))
    }

    func testLicenceNames() {
        XCTAssertEqual(LicenseLabel.name("http://creativecommons.org/licenses/by-nc-sa/3.0/"), "CC BY-NC-SA")
        XCTAssertEqual(LicenseLabel.name("https://creativecommons.org/publicdomain/zero/1.0/"), "Public Domain")
        XCTAssertNil(LicenseLabel.address("All rights reserved"))
    }
}
