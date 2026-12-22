import SwiftData
import XCTest
@testable import AURORAMusic

final class LibraryStoreTests: XCTestCase {

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "AURORAMusicTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }

    private func makeSourceFile(named name: String, in directory: URL) throws -> URL {
        let url = directory.appending(path: name, directoryHint: .notDirectory)
        try Data("not real audio".utf8).write(to: url)
        return url
    }

    func testCopyFilesCopiesWithUniqueNamesAndDerivesTitles() throws {
        let sources = try makeTemporaryDirectory()
        let library = try makeTemporaryDirectory().appending(path: "Music", directoryHint: .isDirectory)
        let first = try makeSourceFile(named: "First Song.m4a", in: sources)
        let second = try makeSourceFile(named: "Second.mp3", in: sources)

        let imported = try LibraryStore.copyFiles([first, second], into: library)

        XCTAssertEqual(imported.map(\.title), ["First Song", "Second"])
        XCTAssertTrue(imported[0].fileName.hasSuffix("-First Song.m4a"))
        XCTAssertTrue(imported[1].fileName.hasSuffix("-Second.mp3"))
        XCTAssertNotEqual(imported[0].fileName, imported[1].fileName)
        for file in imported {
            let path = library.appending(path: file.fileName).path(percentEncoded: false)
            XCTAssertTrue(FileManager.default.fileExists(atPath: path))
        }
    }

    func testImportingTheSameFileTwiceProducesDistinctCopies() throws {
        let sources = try makeTemporaryDirectory()
        let library = try makeTemporaryDirectory()
        let source = try makeSourceFile(named: "Song.m4a", in: sources)

        let firstImport = try LibraryStore.copyFiles([source], into: library)
        let secondImport = try LibraryStore.copyFiles([source], into: library)

        XCTAssertNotEqual(firstImport[0].fileName, secondImport[0].fileName)
    }

    func testCopyFailureRemovesFilesAlreadyCopiedInThatBatch() throws {
        let sources = try makeTemporaryDirectory()
        let library = try makeTemporaryDirectory()
        let existing = try makeSourceFile(named: "Exists.m4a", in: sources)
        let missing = sources.appending(path: "Missing.m4a", directoryHint: .notDirectory)

        XCTAssertThrowsError(try LibraryStore.copyFiles([existing, missing], into: library))

        let remaining = try FileManager.default.contentsOfDirectory(atPath: library.path(percentEncoded: false))
        XCTAssertTrue(remaining.isEmpty, "Partially imported files must be cleaned up, found: \(remaining)")
    }

    func testURLForTrackIsInsideMusicDirectory() throws {
        let library = try makeTemporaryDirectory()
        let store = LibraryStore(musicDirectory: library)
        let track = Track(title: "Song", fileName: "ABC-Song.m4a")

        let url = store.url(for: track)

        XCTAssertEqual(url.lastPathComponent, "ABC-Song.m4a")
        XCTAssertEqual(
            url.deletingLastPathComponent().standardizedFileURL.path(percentEncoded: false),
            library.standardizedFileURL.path(percentEncoded: false)
        )
    }
    func testSHA256FingerprintIsStableForIdenticalContents() throws {
        let directory = try makeTemporaryDirectory()
        let first = try makeSourceFile(named: "First.m4a", in: directory)
        let second = try makeSourceFile(named: "Renamed.m4a", in: directory)

        let firstHash = try LibraryStore.sha256(of: first)
        let secondHash = try LibraryStore.sha256(of: second)

        XCTAssertEqual(firstHash, secondHash)
        XCTAssertEqual(firstHash.count, 64)
    }

    func testSHA256FingerprintChangesWhenContentsChange() throws {
        let directory = try makeTemporaryDirectory()
        let first = try makeSourceFile(named: "First.m4a", in: directory)
        let second = directory.appending(path: "Second.m4a", directoryHint: .notDirectory)
        try Data("different audio bytes".utf8).write(to: second)

        XCTAssertNotEqual(try LibraryStore.sha256(of: first), try LibraryStore.sha256(of: second))
    }

    func testTrackNumberParsing() {
        XCTAssertEqual(LibraryStore.parseTrackNumber("3/12"), 3)
        XCTAssertEqual(LibraryStore.parseTrackNumber("07"), 7)
        XCTAssertNil(LibraryStore.parseTrackNumber("side A"))
        XCTAssertEqual(LibraryStore.parseTrackNumber(Data([0, 0, 0, 5, 0, 11, 0, 0])), 5)
        XCTAssertNil(LibraryStore.parseTrackNumber(Data([0, 0])))
    }

    @MainActor
    func testUnreadableFilesAreReportedAndLeaveNothingBehind() async throws {
        let sources = try makeTemporaryDirectory()
        let library = try makeTemporaryDirectory()
        let broken = try makeSourceFile(named: "Broken.m4a", in: sources)
        let container = try ModelContainer(
            for: Track.self, Playlist.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )

        let summary = try await LibraryStore(musicDirectory: library)
            .importFiles(from: [broken], into: container.mainContext)

        XCTAssertEqual(summary.importedCount, 0)
        XCTAssertEqual(summary.failedFileNames, ["Broken.m4a"])
        let remaining = try FileManager.default.contentsOfDirectory(atPath: library.path(percentEncoded: false))
        XCTAssertTrue(remaining.isEmpty)
    }
}
