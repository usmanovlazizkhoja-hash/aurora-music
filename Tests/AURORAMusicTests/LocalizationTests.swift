import XCTest
@testable import AURORAMusic

final class LocalizationTests: XCTestCase {
    func testRussianIsBuiltIntoTheApp() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "ru", ofType: "lproj"))
        let russian = try XCTUnwrap(Bundle(path: path))
        XCTAssertEqual(russian.localizedString(forKey: "Library", value: nil, table: nil), "Медиатека")

        let songs = russian.localizedString(forKey: "%lld songs", value: nil, table: nil)
        let locale = Locale(identifier: "ru")
        XCTAssertEqual(String(format: songs, locale: locale, 1), "1 песня")
        XCTAssertEqual(String(format: songs, locale: locale, 3), "3 песни")
        XCTAssertEqual(String(format: songs, locale: locale, 25), "25 песен")
    }

    /// English texts are the lookup keys themselves; every one must come back unchanged.
    func testEnglishShowsEnglishTexts() throws {
        let english = try XCTUnwrap(Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)))
        let russianPath = try XCTUnwrap(Bundle.main.path(forResource: "ru", ofType: "lproj"))
        let table = try XCTUnwrap(NSDictionary(contentsOfFile: russianPath + "/Localizable.strings") as? [String: String])
        XCTAssertGreaterThan(table.count, 100)
        for key in table.keys {
            XCTAssertEqual(english.localizedString(forKey: key, value: nil, table: nil), key)
        }
        let songs = english.localizedString(forKey: "%lld songs", value: nil, table: nil)
        XCTAssertEqual(String(format: songs, locale: Locale(identifier: "en"), 1), "1 song")
        XCTAssertEqual(String(format: songs, locale: Locale(identifier: "en"), 4), "4 songs")
    }
}
