import XCTest
@testable import AURORAMusic

final class TitleCleanerTests: XCTestCase {
    func testRemovesWhatDownloadSitesAdd() {
        let cases = [
            "Mani sevgan yorimni oy (muzod.net)": "Mani sevgan yorimni oy",
            "Song [www.site-name.ru]": "Song",
            "Song mp3 [muzod.net]": "Song",
            "Cristal & MOËT mp3 [mp3 320 kbps]": "Cristal & MOËT",
            "Песня (скачать mp3)": "Песня",
            "Song - muzod.net": "Song",
            "muzod.net_Song": "Song",
            "My_Long_Song.mp3": "My Long Song",
        ]
        for (name, expected) in cases { XCTAssertEqual(TitleCleaner.clean(name), expected, name) }
    }

    func testKeepsRealNames() {
        for name in [
            "Song (Remix)", "Song (feat. will.i.am)", "Song (prod.by Someone)", "Song [Live 2019]", "Mr. Me",
            "MP3 Generation", "muzod.net", "Vol. 2", "24.12", "Don't Stop - Remastered", "S.O.S.", "Song (feat.Pro Era)",
        ] {
            XCTAssertEqual(TitleCleaner.clean(name), name)
        }
    }

    func testFindsTheNameInTheArtistField() {
        XCTAssertEqual(
            TitleCleaner.suggestion(title: "песня (muzod.net)", artist: "mani sevgan yorimni oy"),
            .init(title: "mani sevgan yorimni oy", artist: Track.unknownArtist)
        )
        XCTAssertEqual(
            TitleCleaner.suggestion(title: "Песня (muzod.net)", artist: "Band - Name (muzod.net)"),
            .init(title: "Name", artist: "Band")
        )
        XCTAssertNil(TitleCleaner.suggestion(title: "Песня", artist: "Band"))
        XCTAssertEqual(
            TitleCleaner.suggestion(title: "песня (muzod.net)", artist: Track.unknownArtist),
            .init(title: "песня", artist: Track.unknownArtist)
        )
    }

    func testSplitsFileNamesOnlyWhenTheArtistIsUnknown() {
        XCTAssertEqual(
            TitleCleaner.suggestion(title: "MORGENSHTERN - Cadillac (muzod.net)", artist: Track.unknownArtist),
            .init(title: "Cadillac", artist: "MORGENSHTERN")
        )
        XCTAssertNil(TitleCleaner.suggestion(title: "One - Two", artist: "Three"))
        XCTAssertNil(TitleCleaner.suggestion(title: "Song", artist: Track.unknownArtist))
        XCTAssertEqual(
            TitleCleaner.suggestion(title: "Song", artist: "Band (muzod.net)"),
            .init(title: "Song", artist: "Band")
        )
    }
}
