import AVFoundation
import SwiftData
import XCTest
@testable import AURORAMusic

/// Decodes and imports files written by independent encoders (FFmpeg, LAME). Each holds
/// one second of a 440 Hz tone on the left and an 880 Hz tone on the right, amplitude 0.25.
/// 440 and 880 cycles fit exactly, so the file joined to itself is one unbroken tone.
@MainActor
final class AudioFormatTests: XCTestCase {
    private static let lossless = [
        "tone-16bit.wav", "tone-24bit.aiff", "tone-alac.m4a", "tone-16bit.flac", "tone-24bit-96k.flac",
    ]
    private static let lossy = ["tone-cbr.mp3", "tone-vbr.mp3", "tone-aac.m4a"]

    private func fixture(_ name: String) throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: nil), "Missing \(name)")
    }

    private func track(_ name: String) throws -> PlayableTrack {
        PlayableTrack(id: UUID(), title: name, artist: "A", album: "X", fileURL: try fixture(name), duration: 1)
    }

    func testEveryFormatDecodesToTheRightSound() async throws {
        for name in Self.lossless + Self.lossy {
            let renderer = try TrackRenderer(track: track(name))
            let rate = renderer.sampleRate
            let samples = try await renderAll(renderer, upcoming: nil).samples
            XCTAssertEqual(Double(samples.left.count) / rate, 1, accuracy: 0.06, name)
            let middle = Int(rate * 0.25)..<Int(rate * 0.75)
            for (channel, wanted, other) in [(samples.left, 440.0, 880.0), (samples.right, 880.0, 440.0)] {
                let level = StereoSamples.amplitude(of: wanted, in: channel[middle], sampleRate: rate)
                XCTAssertEqual(level, 0.25, accuracy: 0.01, name)
                let leaked = StereoSamples.amplitude(of: other, in: channel[middle], sampleRate: rate)
                XCTAssertLessThan(leaked, 0.005, name)
            }
        }
    }

    func testSeekingIsAccurateInEveryFormat() async throws {
        for name in Self.lossless + Self.lossy {
            let song = try track(name)
            let whole = try await renderAll(TrackRenderer(track: song), upcoming: nil).samples
            let renderer = try TrackRenderer(track: song)
            try await renderer.restart(with: song, at: 0.5, epoch: 1)
            let tail = try await renderAll(renderer, upcoming: nil, epoch: 1).samples
            let start = Int(renderer.sampleRate / 2)
            let window = 2_000..<4_000
            let difference = zip(tail.left[window], whole.left[(start + 2_000)...]).map { abs($0 - $1) }.max() ?? 1
            XCTAssertLessThan(difference, 0.01, name)
        }
    }

    func testLosslessFilesAreJoinedWithoutAGap() async throws {
        for name in Self.lossless {
            let renderer = try TrackRenderer(track: track(name))
            let rate = renderer.sampleRate
            let result = try await renderAll(renderer, upcoming: track(name))
            XCTAssertEqual(result.samples.left.count, Int(rate) * 2, name)
            XCTAssertEqual(result.transitionFrames, [Int(rate)], name)
            assertUnbrokenTone(result.samples.left, around: Int(rate), sampleRate: rate, tolerance: 0.001, name)
        }
    }

    func testLossyFilesAreJoinedWithoutAGap() async throws {
        for name in Self.lossy {
            let renderer = try TrackRenderer(track: track(name))
            let rate = renderer.sampleRate
            let result = try await renderAll(renderer, upcoming: track(name))
            print("JOIN \(name): \(result.samples.left.count) frames, transition at \(result.transitionFrames)")
            let joint = try XCTUnwrap(result.transitionFrames.first)
            let quietest = stride(from: joint - 2_205, to: joint + 2_205, by: 110)
                .map { StereoSamples.rms(result.samples.left[$0..<($0 + 220)]) }
                .min() ?? 0
            print("JOIN \(name): quietest 5 ms around the joint \(quietest), full level 0.177")
            XCTAssertEqual(result.samples.left.count, Int(rate) * 2, name)
            XCTAssertGreaterThan(quietest, 0.12, name)
        }
    }

    private func assertUnbrokenTone(
        _ samples: [Float], around joint: Int, sampleRate: Double, tolerance: Float, _ name: String
    ) {
        for frame in (joint - 500)..<(joint + 500) {
            let expected = Float(0.25 * sin(2 * Double.pi * 440 * Double(frame) / sampleRate))
            guard abs(samples[frame] - expected) < tolerance else {
                XCTFail("\(name): sample \(frame) is \(samples[frame]) instead of \(expected)")
                return
            }
        }
    }

    func testTagsAndCoversAreImported() async throws {
        let directory = URL.temporaryDirectory.appending(path: "Formats-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LibraryStore(musicDirectory: directory)
        let container = try ModelContainer(
            for: Track.self, Playlist.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let names = Self.lossless + Self.lossy
        let summary = try await store.importFiles(from: names.map(fixture), into: container.mainContext)
        XCTAssertEqual(summary, LibraryStore.ImportSummary(importedCount: names.count))

        let tracks = try container.mainContext.fetch(FetchDescriptor<Track>())
        for name in names where !name.hasSuffix(".wav") && !name.hasSuffix(".aiff") {
            let track = try XCTUnwrap(tracks.first { $0.fileName.hasSuffix(name) }, name)
            XCTAssertEqual(track.title, "Полярная", name)
            XCTAssertEqual(track.artist, "Аврора", name)
            XCTAssertEqual(track.album, "Север", name)
            XCTAssertEqual(track.trackNumber, 3, name)
            XCTAssertEqual(track.duration, 1, accuracy: 0.1, name)
        }
        for name in ["tone-cbr.mp3", "tone-aac.m4a", "tone-16bit.flac"] {
            let track = try XCTUnwrap(tracks.first { $0.fileName.hasSuffix(name) }, name)
            let artwork = try XCTUnwrap(store.artworkURL(for: track), name)
            XCTAssertTrue(FileManager.default.fileExists(atPath: artwork.path), name)
        }

        // Loudness of the imported files is measured in the background.
        let analyzer = LoudnessAnalyzer(context: container.mainContext, libraryStore: store)
        await analyzer.analyzeMissing()
        for track in tracks {
            let gain = try XCTUnwrap(track.normalizationGain, track.fileName)
            // The AAC encoder overshoots at the first note; FFmpeg decodes the same peak.
            let peak = track.fileName.hasSuffix("tone-aac.m4a") ? 0.378 : 0.25
            XCTAssertEqual(track.peak ?? 0, peak, accuracy: 0.03, track.fileName)
            XCTAssertLessThan(gain, 13, track.fileName)
        }
    }

    func testFilesThatAreNotAudioAreRejected() async throws {
        let directory = URL.temporaryDirectory.appending(path: "Broken-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for name in ["broken.flac", "broken.mp3"] {
            let url = directory.appending(path: name)
            try Data("this is not music".utf8).write(to: url)
            XCTAssertThrowsError(try PCMFileReader(url: url, sampleRate: 44_100), name)
            XCTAssertNil(FLACTags(contentsOf: url), name)
        }
    }

    func testTruncatedFLACTagsAreIgnored() throws {
        let data = try Data(contentsOf: fixture("tone-16bit.flac"))
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).flac")
        defer { try? FileManager.default.removeItem(at: url) }
        for length in [4, 6, 42, 50, 60, 90, 200] {
            try data.prefix(length).write(to: url)
            XCTAssertNil(try XCTUnwrap(FLACTags(contentsOf: url)).picture)
        }
    }

    // MARK: - Other sample rates, bit depths and channel counts

    /// Half a second each. Names starting with "mono" have one channel; "surround" six.
    private static let variants = [
        "v-mono-22k-8bit.wav", "v-48k-float.wav", "v-192k-24bit.wav", "v-mono-8k.aiff",
        "v-48k.flac", "v-192k-24bit.flac", "v-surround.flac",
        "v-96k-24bit-alac.m4a", "v-mono-alac.m4a",
        "v-mono-22k.mp3", "v-48k-320.mp3",
        "v-mono-aac.m4a", "v-32k-aac.m4a", "v-surround-aac.m4a",
    ]

    func testUnusualVariantsDecode() async throws {
        for name in Self.variants {
            do {
                let renderer = try TrackRenderer(track: track(name))
                let rate = renderer.sampleRate
                let samples = try await renderAll(renderer, upcoming: nil).samples
                let seconds = Double(samples.left.count) / rate
                let middle = Int(rate * 0.1)..<Int(rate * 0.4)
                let left = StereoSamples.amplitude(of: 440, in: samples.left[middle], sampleRate: rate)
                let right = StereoSamples.amplitude(
                    of: name.contains("mono") || name.contains("surround") ? 440 : 880,
                    in: samples.right[middle], sampleRate: rate
                )
                print("VARIANT \(name): \(seconds) s at \(rate) Hz, left \(left), right \(right)")
                // The system keeps the encoder's padding of low-rate (MPEG-2) MP3 files.
                XCTAssertEqual(seconds, 0.5, accuracy: name == "v-mono-22k.mp3" ? 0.08 : 0.06, name)
                // Mixing six channels down to two lowers the level.
                let range = name.contains("surround") ? 0.05...0.25 : 0.235...0.265
                XCTAssertTrue(range.contains(left), "\(name): \(left)")
                XCTAssertTrue(range.contains(right), "\(name): \(right)")
            } catch {
                XCTFail("\(name): \(error)")
            }
        }
    }

    // MARK: - Longer files

    /// One minute each; second n holds a tone of 300 + 20n Hz. Noise in the second half
    /// raises the bit rate there, so a length guessed from the first frames would be wrong.
    func testLongFilesKeepTheirLengthAndPosition() async throws {
        for name in ["long-vbr.mp3", "long-vbr-no-header.mp3", "long-aac.m4a"] {
            let song = try track(name)
            let renderer = try TrackRenderer(track: song)
            let rate = renderer.sampleRate
            XCTAssertEqual(renderer.firstTrackDuration, 60, accuracy: 0.1, name)
            let whole = try await renderAll(renderer, upcoming: nil).samples
            print("LONG \(name): stated \(renderer.firstTrackDuration) s, played \(Double(whole.left.count) / rate) s")
            XCTAssertEqual(Double(whole.left.count) / rate, 60, accuracy: 0.1, name)

            for (epoch, second) in [5, 29, 45, 58].enumerated() {
                try await renderer.restart(with: song, at: Double(second), epoch: epoch + 1)
                let block = try await renderer.nextBlock(upcoming: nil, settings: AudioSettings(), epoch: epoch + 1)
                var heard = StereoSamples()
                heard.append(try XCTUnwrap(block).buffer)
                // Skips the fade-in and the first frames, which may still hold the second before.
                let window = heard.left[4_000..<8_000]
                let level = StereoSamples.amplitude(of: Double(300 + 20 * second), in: window, sampleRate: rate)
                let before = StereoSamples.amplitude(of: Double(280 + 20 * second), in: window, sampleRate: rate)
                print("LONG \(name) at \(second) s: \(level), the second before \(before)")
                XCTAssertGreaterThan(level, 0.2, "\(name) at \(second) s")
                XCTAssertLessThan(before, level, "\(name) at \(second) s")
            }
        }
    }

    // MARK: - Damaged files

    /// Every damaged file must either be refused on opening or end; none may hang, crash
    /// or keep the next track from playing.
    func testDamagedFilesDoNotStopTheQueue() async throws {
        let directory = URL.temporaryDirectory.appending(path: "Damaged-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let good = try track("tone-16bit.wav")

        for name in Self.lossless + Self.lossy {
            let original = try Data(contentsOf: fixture(name))
            var noisy = original
            for index in stride(from: original.count / 3, to: original.count * 2 / 3, by: 7) { noisy[index] = 0xA5 }
            var badHeader = original
            for index in 8..<min(64, original.count) { badHeader[index] = 0xFF }
            let cases = [
                "half": original.prefix(original.count / 2), "noise": noisy, "header": badHeader, "empty": Data(),
            ]
            for (damage, data) in cases {
                let url = directory.appending(path: "\(damage)-\(name)")
                try data.write(to: url)
                let damaged = PlayableTrack(
                    id: UUID(), title: "Damaged", artist: "A", album: "X", fileURL: url, duration: 1
                )
                var outcome = "refused"
                if let renderer = try? TrackRenderer(track: damaged) {
                    let result = try await renderAll(renderer, upcoming: good)
                    outcome = "\(Double(result.transitionFrames.first ?? 0) / renderer.sampleRate) s played, then the next track"
                    XCTAssertEqual(result.transitionFrames.count, 1, "\(damage) \(name)")
                }
                print("DAMAGED \(damage) \(name): \(outcome)")

                // The same file as the next track must not harm the current one.
                let current = try await renderAll(TrackRenderer(track: good), upcoming: damaged, toleratingErrors: true)
                XCTAssertGreaterThanOrEqual(current.samples.left.count, 44_100, "\(damage) \(name)")
            }
        }
    }
}
