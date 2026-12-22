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
}
