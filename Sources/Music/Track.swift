import AppKit

enum Player: String, CaseIterable, Sendable {
    /// Can be asked directly.
    case music
    /// Whatever else is making sound, such as a video in a browser.
    case other

    var bundleID: String { self == .music ? "com.apple.Music" : "" }
    var name: String { self == .music ? "Apple Music" : "Other apps" }

    /// Posted by Music whenever the track or its state changes.
    static let musicChanged = Notification.Name("com.apple.Music.playerInfo")

    var isRunning: Bool { self == .other || !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }
}

struct Track: Equatable, Sendable {
    var id: String
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval
    var player: Player
    /// The cover, on Apple's servers or already on disk.
    var artworkURL: URL?
    /// Exactly which song and album this is in Apple Music, so nothing about it has to be guessed.
    var store: StoreInfo?
    /// The app it plays in, when that isn't Music.
    var otherApp: String?

    var appID: String { otherApp ?? player.bundleID }
}

/// What macOS knows about a song from Apple Music that Music's own scripting leaves out.
struct StoreInfo: Equatable, Sendable {
    var song: Int?
    var album: Int?
    var artist: Int?
    var isExplicit = false
    /// The station it was picked by, when nobody chose the song itself.
    var station: String?

    private static var country: String { (Locale.current.region?.identifier ?? "US").lowercased() }
    var albumPage: URL? { album.flatMap { URL(string: "https://music.apple.com/\(Self.country)/album/\($0)") } }
    var artistPage: URL? { artist.flatMap { URL(string: "https://music.apple.com/\(Self.country)/artist/\($0)") } }
    /// A link anyone can open, straight to the song.
    var link: URL? {
        guard let album else { return nil }
        return URL(string: "https://music.apple.com/\(Self.country)/album/\(album)" + (song.map { "?i=\($0)" } ?? ""))
    }
}

enum RepeatMode: String, Sendable {
    case off, all, one
    var next: RepeatMode { switch self { case .off: .all; case .all: .one; case .one: .off } }
}

/// One app with something loaded, playing or paused.
struct PlayerSession: Equatable, Identifiable, Sendable {
    var track: Track
    var clock: PlaybackClock
    /// Nil where the player has no such thing.
    var isShuffling: Bool?
    var isFavorite: Bool?
    var repeats: RepeatMode?
    var id: String { track.appID }
}

/// Decides whether a catalogue result is the same recording as the one playing.
enum TrackMatch {
    /// Lowercased letters and digits, without brackets, features or anything after " - ".
    static func normalized(_ text: String) -> String {
        var text = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
        let bare = text.replacing(/\(.*?\)|\[.*?\]/, with: "")
        // "(Everything I Do) I Do It For You" keeps its rest; "(Untitled)" must not become empty.
        if bare.contains(where: { $0.isLetter || $0.isNumber }) { text = bare }
        if let dash = text.range(of: " - ") { text = String(text[..<dash.lowerBound]) }
        text = text.replacing(/\s(feat|ft|featuring)\.?\s.*$/, with: "")
        return text.filter { $0.isLetter || $0.isNumber }
    }

    static func artists(_ text: String) -> Set<String> {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
        let parts = folded.replacing(/\s(feat|ft|featuring|with|x|and)\.?\s|[,&;\/]/, with: "|").split(separator: "|")
        return Set(parts.map { $0.filter { $0.isLetter || $0.isNumber } }.filter { !$0.isEmpty })
    }

    private static let variants = ["live", "remix", "karaoke", "acoustic", "instrumental", "sped up", "slowed", "behind the scenes", "lyric"]

    private static func variant(of title: String) -> Set<String> {
        let lower = title.lowercased()
        // Only what is said on the side counts: "Live Forever" is not a live version.
        let side = lower.matches(of: /\((.*?)\)|\[(.*?)\]|\s-\s(.*)$/).map { String($0.output.0) }.joined(separator: " ")
        return Set(variants.filter { side.contains($0) })
    }

    static func matches(title: String, artist: String, _ track: Track) -> Bool {
        let wanted = normalized(track.title)
        guard !wanted.isEmpty, normalized(title) == wanted else { return false }
        guard variant(of: title).subtracting(["lyric"]) == variant(of: track.title).subtracting(["lyric"]) else { return false }
        let a = artists(artist), b = artists(track.artist)
        return !a.isDisjoint(with: b) || a.contains { x in b.contains { x.contains($0) || $0.contains(x) } }
    }
}
