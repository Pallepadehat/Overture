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
        TrackMatch.matches(title: title, artist: artist, Track(id: "", title: playing.0, artist: playing.1, album: "", duration: 0, player: .music))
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

    /// One value this version doesn't know must not take the rest with it.
    func testAnUnknownValueOnlyLosesItself() throws {
        let values = try XCTUnwrap(Preferences.decode(Data(#"{"glass":"frosted","wallpaper":"silk.oil","clockSize":1.2}"#.utf8)))
        XCTAssertEqual(values.glass, SettingsValues().glass)
        XCTAssertEqual(values.wallpaper, "silk.oil")
        XCTAssertEqual(values.clockSize, 1.2)
    }

    func testTheOldSourceBecomesOtherApps() throws {
        func otherApps(_ source: String) throws -> Bool { try XCTUnwrap(Preferences.decode(Data(#"{"source":"\#(source)","otherApps":true}"#.utf8))).otherApps }
        XCTAssertTrue(try otherApps("auto"))
        XCTAssertTrue(try otherApps("spotify"))
        XCTAssertFalse(try otherApps("music"))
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

final class LetterboxTests: XCTestCase {
    func testFindsBarsAndCoversTheScreenPastThem() throws {
        let context = CGContext(data: nil, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(gray: 0.6, alpha: 1))
        context.fill(CGRect(x: 0, y: 9, width: 160, height: 72))
        let content = try XCTUnwrap(Letterbox.content(of: context.makeImage()!))
        XCTAssertEqual(content.minY, 0.1, accuracy: 0.001)
        XCTAssertEqual(content.height, 0.8, accuracy: 0.001)

        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let frame = Letterbox.Picture(video: CGSize(width: 1920, height: 1080), content: content).frame(covering: screen)
        let visible = CGRect(x: frame.minX, y: frame.minY + frame.height * 0.1, width: frame.width, height: frame.height * 0.8)
        XCTAssertTrue(visible.insetBy(dx: -0.01, dy: -0.01).contains(screen))
    }
}

final class SubjectTests: XCTestCase {
    func testMeasuresHowMuchOfTheClockIsHidden() {
        let context = CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.fill(CGRect(x: 0, y: 50, width: 100, height: 50)) // The top-left quarter.
        let image = context.makeImage()!, screen = CGSize(width: 1600, height: 800)
        XCTAssertEqual(SubjectView.coverage(of: image, over: CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2), in: screen), 1, accuracy: 0.05)
        XCTAssertEqual(SubjectView.coverage(of: image, over: CGRect(x: 0.4, y: 0.1, width: 0.2, height: 0.2), in: screen), 0.5, accuracy: 0.08)
        XCTAssertEqual(SubjectView.coverage(of: image, over: CGRect(x: 0.1, y: 0.7, width: 0.2, height: 0.2), in: screen), 0, accuracy: 0.05)
    }
}

final class BarTests: XCTestCase {
    func testUsesTheDeepestEvenBarsAndIgnoresDarkScenes() {
        func frame(_ top: CGFloat, _ bottom: CGFloat) -> CGRect { CGRect(x: 0, y: top, width: 1, height: 1 - top - bottom) }
        XCTAssertEqual(Letterbox.bars(in: [frame(0, 0), frame(0.03, 0.03), frame(0.12, 0.121), frame(0.4, 0.02)]).y, 0.12, accuracy: 0.001)
        XCTAssertEqual(Letterbox.bars(in: [frame(0, 0), frame(0.3, 0.05)]).y, 0)
    }
}

final class SessionTests: XCTestCase {
    private func session(_ id: String, playing: Bool) -> PlayerSession {
        PlayerSession(track: Track(id: id, title: id, artist: "", album: "", duration: 0, player: .other, otherApp: id), clock: PlaybackClock(position: 0, timestamp: .now, isPlaying: playing))
    }

    @MainActor func testThePlayingAppLeadsUnlessAnotherWasPicked() {
        let all = [session("a", playing: false), session("b", playing: true), session("c", playing: true)]
        XCTAssertEqual(NowPlaying.ordered(all, chosen: nil, showing: "a").map(\.id), ["b", "c", "a"])
        XCTAssertEqual(NowPlaying.ordered(all, chosen: nil, showing: "c").map(\.id), ["c", "b", "a"])
        XCTAssertEqual(NowPlaying.ordered(all, chosen: "a", showing: "b").map(\.id), ["a", "b", "c"])
    }

    func testReadsWhatOtherAppsPlay() {
        let s = SystemPlayer.session(from: Data(#"{"app":"app.zen","playing":true,"title":"Clip","artist":null,"duration":120,"elapsed":5,"at":1000}"#.utf8))
        XCTAssertEqual(s?.track.appID, "app.zen")
        XCTAssertEqual(s?.clock.position(at: Date(timeIntervalSince1970: 1010)), 15)
        XCTAssertNil(SystemPlayer.session(from: Data("{}".utf8)))
    }

    /// Streamed songs have no cover in Music's scripting, so macOS's word for it matters.
    func testMacOSFillsInWhatMusicLeavesOut() throws {
        let line = #"{"app":"com.apple.Music","playing":true,"title":"Hvad","artist":"Miklo","artURL":"https://x.test/a/800x800bb.jpg","song":2,"album_":1,"explicit":true,"station":"Radio"}"#
        let system = try XCTUnwrap(SystemPlayer.session(from: Data(line.utf8)))
        let own = PlayerSession(track: Track(id: "p", title: "Hvad", artist: "Miklo", album: "", duration: 9, player: .music), clock: .stopped, isShuffling: true)
        let joined = NowPlaying.merge(own, system)
        XCTAssertEqual(joined.track.artworkURL?.absoluteString, "https://x.test/a/800x800bb.jpg")
        XCTAssertEqual(joined.track.store?.link?.query(), "i=2")
        XCTAssertEqual(joined.track.store?.station, "Radio")
        XCTAssertEqual(joined.track.id, "p")
        XCTAssertEqual(joined.isShuffling, true)
        var next = own
        next.track.title = "Another"
        XCTAssertNil(NowPlaying.merge(next, system).track.artworkURL, "the song before must not lend its cover")
    }

    /// A new Mac must not be changed, or asked for permission, before setup.
    func testNothingIsOnBeforeSetup() {
        var v = SettingsValues.beforeSetup
        XCTAssertTrue(v.features.isEmpty)
        XCTAssertFalse(v.mediaEnabled || v.desktopEnabled || v.lockEnabled || v.reactive || v.matchSystemWallpaper)
        v.features = [.desktop]
        XCTAssertFalse(v.mediaEnabled, "a wallpaper has no need to talk to Music")
        v.features = [.island, .lock]
        XCTAssertTrue(v.mediaEnabled && v.island && v.lockEnabled)
        XCTAssertEqual(v.features, [.island, .lock])
    }

    func testSearchTextCannotEscapeIntoTheScript() {
        XCTAssertEqual(PlayerBridge.quoted(#"a" & quit & "\"#), #""a\" & quit & \"\\""#)
    }
}

final class PlaceTests: XCTestCase {
    func testFindsTheDockOnAnyEdge() {
        let f = CGRect(x: 0, y: 0, width: 1512, height: 982)
        XCTAssertEqual(DockGeometry.edge(frame: f, visible: CGRect(x: 0, y: 67, width: 1512, height: 882)).0, .bottom)
        XCTAssertEqual(DockGeometry.edge(frame: f, visible: CGRect(x: 60, y: 0, width: 1452, height: 949)).0, .left)
        XCTAssertEqual(DockGeometry.edge(frame: f, visible: CGRect(x: 0, y: 0, width: 1452, height: 949)).0, .right)
        XCTAssertEqual(DockGeometry.edge(frame: f, visible: CGRect(x: 0, y: 4, width: 1512, height: 945)).0, .bottom)
    }
}

final class LevelTests: XCTestCase {
    func testLoudSoundReadsHighAndSilenceReadsNothing() {
        let levels = SoundLevels()
        var sums = [Float](repeating: 0.05 * 512, count: SoundLevels.count)
        levels.publish(&sums, frames: 512)
        XCTAssertGreaterThan(levels.read(isPlaying: true)[0], 0.8)
        sums = [Float](repeating: 0, count: SoundLevels.count)
        levels.publish(&sums, frames: 512)
        XCTAssertEqual(levels.read(isPlaying: true)[0], 0)
        XCTAssertEqual(levels.read(isPlaying: false)[3], 0)
    }

    func testResizesArtworkAddresses() {
        XCTAssertEqual(URL(string: "https://x.test/a/100x100bb.jpg")!.resized(600).absoluteString, "https://x.test/a/600x600bb.jpg")
    }
}

final class FloatingPlaceTests: XCTestCase {
    private let area = CGRect(x: 0, y: 0, width: 1000, height: 800)

    func testStaysInsideTheDisplay() {
        // Growing at the right edge moves it left rather than off the display.
        XCTAssertEqual(FloatingPlace.clamped(CGPoint(x: 700, y: 780), width: 400, in: area), CGPoint(x: 592, y: 780))
        XCTAssertEqual(FloatingPlace.clamped(CGPoint(x: 100, y: 500), width: 400, in: area), CGPoint(x: 100, y: 500))
        XCTAssertEqual(FloatingPlace.clamped(CGPoint(x: -50, y: 900), width: 300, in: area), CGPoint(x: 8, y: 792))
    }
}

final class WallpaperIndexTests: XCTestCase {
    /// Choosing Overture must leave the screen saver alone, and undoing it must give back the exact file.
    func testSelectsAndRestores() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let index = WallpaperIndex(file: folder.appending(path: "Index.plist"), backup: folder.appending(path: "backup.plist"))
        let idle: [String: Any] = ["Content": ["Choices": [["Provider": "aerials"]]]]
        let original = try PropertyListSerialization.data(fromPropertyList: [
            "AllSpacesAndDisplays": ["Type": "idle", "Idle": idle], "SystemDefault": ["Type": "individual", "Desktop": idle, "Idle": idle],
            "Displays": ["A": ["Type": "individual"]], "Spaces": [String: Any](),
        ] as [String: Any], format: .binary, options: 0)
        try original.write(to: index.file)

        XCTAssertFalse(index.isSelected("ours"))
        try index.select("ours", choice: "live")
        XCTAssertTrue(index.isSelected("ours"))
        let changed = try PropertyListSerialization.propertyList(from: Data(contentsOf: index.file), format: nil) as! [String: Any]
        let all = changed["AllSpacesAndDisplays"] as! [String: Any]
        XCTAssertTrue((all["Idle"] as? NSDictionary) == (idle as NSDictionary))
        XCTAssertTrue(try index.restore(replacing: "ours"))
        XCTAssertTrue(try Data(contentsOf: index.file) == original)
        XCTAssertFalse(index.hasBackup)
    }

    /// A wallpaper picked in System Settings meanwhile is the user's newest choice.
    func testKeepsANewerChoice() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let index = WallpaperIndex(file: folder.appending(path: "Index.plist"), backup: folder.appending(path: "backup.plist"))
        try PropertyListSerialization.data(fromPropertyList: ["Displays": [String: Any]()], format: .binary, options: 0).write(to: index.file)
        try index.select("ours", choice: "live")
        try index.select("someone else", choice: "x")
        let newer = try Data(contentsOf: index.file)
        XCTAssertFalse(try index.restore(replacing: "ours"))
        XCTAssertTrue(try Data(contentsOf: index.file) == newer)
    }
}

final class DesktopFocusTests: XCTestCase {
    func testOnlyOrdinaryWindowsCoverADisplay() {
        func window(_ layer: Int, _ frame: CGRect) -> [String: Any] {
            [kCGWindowLayer as String: layer, kCGWindowBounds as String: frame.dictionaryRepresentation]
        }
        let display = CGRect(x: 0, y: 0, width: 1512, height: 982)
        XCTAssertFalse(DesktopFocus.isCovered(display, by: []))
        XCTAssertFalse(DesktopFocus.isCovered(display, by: [window(25, display)]), "menu bar items and players")
        XCTAssertFalse(DesktopFocus.isCovered(display, by: [window(0, CGRect(x: 1512, y: 0, width: 800, height: 600))]), "on the next display")
        XCTAssertTrue(DesktopFocus.isCovered(display, by: [window(0, CGRect(x: 100, y: 100, width: 800, height: 600))]))
    }
}

final class SceneTests: XCTestCase {
    func testEverySceneCanBeToldApartAndDrawn() throws {
        XCTAssertEqual(Set(SceneSpec.all.map(\.id)).count, SceneSpec.all.count)
        XCTAssertEqual(Set(SceneSpec.all.map(\.name)).count, SceneSpec.all.count)
        XCTAssertEqual(SceneCollection.allCases.reduce(0) { $0 + $1.scenes.count }, SceneSpec.all.count)
        for kind in SceneSpec.Kind.allCases {
            let spec = try XCTUnwrap(SceneSpec.all.first { $0.kind == kind })
            let image = try XCTUnwrap(SceneRenderer.shared.image(spec, width: 64, height: 40))
            let pixels = try XCTUnwrap(image.dataProvider?.data as Data?)
            XCTAssertGreaterThan(Set(pixels).count, 8, "\(kind) is blank")
        }
    }

    /// What people chose in 0.1 is saved by id.
    func testTheFirstTenKeepTheirIDs() {
        let ids = Set(SceneSpec.all.map(\.id))
        for id in ["fins.steel", "silk.oil", "dunes.dusk", "fluted.lagoon", "fins.ember", "silk.moss", "dunes.moon", "fluted.signal", "fins.graphite", "silk.garnet"] {
            XCTAssertTrue(ids.contains(id), id)
        }
    }
}
