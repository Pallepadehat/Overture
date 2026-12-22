import XCTest
@testable import Overture

final class LyricsTests: XCTestCase {
    private let file = """
        version: '1.0'
        metadata:
          title: Test
        lines:
        - text: I've been tryna call
          start_ms: 27880
          end_ms: 28978
          words:
          - text: 'I''ve '
            start_ms: 27919
          - text: 'been '
            start_ms: 28308
          - text: 'try'
            start_ms: 28599
          - text: 'na '
            start_ms: 28700
          - text: call
            start_ms: 28910
        - text: "A \\"quoted\\" line that is long enough for the writer to fold it
            onto a second row"
          start_ms: 30600
          end_ms: 32419
        plain: ignored
        """

    func testReadsRealWordTimings() throws {
        let lyrics = try XCTUnwrap(LyricsFile.parse(file))
        XCTAssertEqual(lyrics.timing, .word)
        XCTAssertEqual(lyrics.lines.count, 2)
        XCTAssertEqual(lyrics.lines[0].words.map(\.text), ["I've", "been", "tryna", "call"])
        XCTAssertEqual(lyrics.lines[0].words[0].start, 27.919, accuracy: 0.0001)
        XCTAssertEqual(lyrics.lines[0].words[0].end, 28.308, accuracy: 0.0001)
        XCTAssertEqual(lyrics.lines[1].text, "A \"quoted\" line that is long enough for the writer to fold it onto a second row")
    }

    func testEstimatesWordsWhenOnlyLinesAreTimed() throws {
        let lyrics = try XCTUnwrap(LRCParser.parse("[00:10.00]Hello there world\n[00:14.00]Again"))
        XCTAssertEqual(lyrics.timing, .line)
        let words = lyrics.lines[0].words
        XCTAssertEqual(words.first?.start, 10)
        XCTAssertLessThan(try XCTUnwrap(words.last).end, 14)
        XCTAssertEqual(words.map(\.start), words.map(\.start).sorted())
    }

    private func track(_ duration: Double = 200) -> Track {
        Track(id: "1", title: "Song", artist: "Someone", album: "", duration: duration, player: .music)
    }

    func testPrefersWordSyncButNotADifferentCut() {
        func record(_ d: Double, _ words: Bool) -> LyricsClient.Record {
            .init(trackName: "Song", artistName: "Someone", duration: d, hasWordSync: words, syncedLyrics: "[00:01.00]a", lyricsfile: words ? file : nil)
        }
        XCTAssertEqual(LyricsClient.pick(from: [record(200, false), record(202, true), record(260, true)], for: track(), exact: nil)?.duration, 202)
        XCTAssertEqual(LyricsClient.pick(from: [record(260, true)], for: track(), exact: record(200, false))?.duration, 200)
    }
}

final class MatchTests: XCTestCase {
    private func same(_ title: String, _ artist: String, _ playing: (String, String)) -> Bool {
        TrackMatch.matches(title: title, artist: artist, Track(id: "", title: playing.0, artist: playing.1, album: "", duration: 0, player: .spotify))
    }

    func testAcceptsTheSameSong() {
        XCTAssertTrue(same("Leave The Door Open", "Bruno Mars, Anderson .Paak & Silk Sonic", ("Leave the Door Open", "Silk Sonic")))
        XCTAssertTrue(same("Heroes", "David Bowie", ("Heroes - 2017 Remaster", "David Bowie")))
        XCTAssertTrue(same("Déjà Vu (feat. Jay-Z)", "Beyoncé", ("Deja Vu", "Beyonce")))
        XCTAssertTrue(same("Live Forever", "Oasis", ("Live Forever", "Oasis")))
    }

    func testRejectsOthers() {
        XCTAssertFalse(same("The Door", "Teddy Swims", ("Leave the Door Open", "Silk Sonic")))
        XCTAssertFalse(same("Halo (Live)", "Beyoncé", ("Halo", "Beyoncé")))
        XCTAssertFalse(same("Hello", "Lionel Richie", ("Hello", "Adele")))
        XCTAssertFalse(same("", "Adele", ("Hello", "Adele")))
    }

    func testFindsLocalVideoByName() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data().write(to: folder.appending(path: "Adele - Hello (Official Video).mp4"))
        XCTAssertNotNil(LocalVideos.match(Track(id: "", title: "Hello", artist: "Adele", album: "", duration: 0, player: .music), in: folder))
        XCTAssertNil(LocalVideos.match(Track(id: "", title: "Hello", artist: "Lionel Richie", album: "", duration: 0, player: .music), in: folder))
    }
}

final class EqualizerTests: XCTestCase {
    /// Gain in decibels at a frequency, from the filter's transfer function.
    private func response(_ c: EqualizerFilter.Coefficients, at frequency: Double, rate: Double = 48000) -> Double {
        let w = 2 * Double.pi * frequency / rate
        func magnitude(_ a: Double, _ b: Double, _ d: Double) -> Double {
            hypot(a + b * cos(w) + d * cos(2 * w), b * sin(w) + d * sin(2 * w))
        }
        return 20 * log10(magnitude(Double(c.b0), Double(c.b1), Double(c.b2)) / magnitude(1, Double(c.a1), Double(c.a2)))
    }

    func testEachBandReachesItsGainAndLeavesTheRestAlone() {
        for gain in [-12.0, 6, 12] {
            let chain = EqualizerFilter.chain(gains: Array(repeating: gain, count: 5), sampleRate: 48000)
            XCTAssertEqual(response(chain[0], at: 15), gain, accuracy: 0.6)
            XCTAssertEqual(response(chain[0], at: 5000), 0, accuracy: 0.1)
            XCTAssertEqual(response(chain[2], at: 1000), gain, accuracy: 0.05)
            XCTAssertEqual(response(chain[2], at: 30), 0, accuracy: 0.1)
            XCTAssertEqual(response(chain[4], at: 22000), gain, accuracy: 0.6)
            XCTAssertEqual(response(chain[4], at: 200), 0, accuracy: 0.1)
        }
    }

    func testFlatChangesNothing() {
        for c in EqualizerFilter.chain(gains: [0, 0, 0, 0, 0], sampleRate: 44100) {
            for f in [40.0, 400, 4000, 14000] { XCTAssertEqual(response(c, at: f, rate: 44100), 0, accuracy: 0.001) }
        }
        XCTAssertEqual(EqualizerFilter.headroom([0, 0, 0, 0, 0]), 1)
    }
}

final class SettingsTests: XCTestCase {
    func testNewSettingsKeepOldValues() throws {
        let old = Data(#"{"wallpaper":"silk.oil","clockSize":1.2,"somethingRemoved":true}"#.utf8)
        let values = try XCTUnwrap(Preferences.decode(old))
        XCTAssertEqual(values.wallpaper, "silk.oil")
        XCTAssertEqual(values.clockSize, 1.2)
        XCTAssertEqual(values.lyrics, SettingsValues().lyrics)
    }
}

final class ClockTests: XCTestCase {
    func testDigitsHaveAnOutlineInEveryFace() {
        for face in ClockFace.allCases {
            let shape = GlyphShape("9:43", face: face, size: 100, stretch: 1), tall = GlyphShape("9:43", face: face, size: 100, stretch: 1.5)
            XCTAssertGreaterThan(shape.size.width, 50)
            XCTAssertEqual(tall.size.height, shape.size.height * 1.5, accuracy: 0.5)
        }
    }

    func testScaleSuitsEveryDisplay() {
        let laptop = LockLayout.scale(CGSize(width: 1512, height: 982)), big = LockLayout.scale(CGSize(width: 3008, height: 1692))
        let portrait = LockLayout.scale(CGSize(width: 1080, height: 1920))
        XCTAssertEqual(laptop, 1, accuracy: 0.1)
        XCTAssertGreaterThan(big, 1.6)
        XCTAssertLessThan(portrait, 0.8)
    }
}
