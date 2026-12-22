import AppKit

enum Player: String, CaseIterable, Sendable {
    case spotify, music
    /// Whatever else is making sound, such as a video in a browser.
    case other

    /// The ones that can be asked directly.
    static let scriptable: [Player] = [.spotify, .music]

    var bundleID: String {
        switch self { case .spotify: "com.spotify.client"; case .music: "com.apple.Music"; case .other: "" }
    }
    var name: String {
        switch self { case .spotify: "Spotify"; case .music: "Apple Music"; case .other: "Other apps" }
    }

    /// Posted by the player whenever the track or its state changes.
    var notification: Notification.Name {
        Notification.Name(self == .spotify ? "com.spotify.client.PlaybackStateChanged" : "com.apple.Music.playerInfo")
    }

    var isRunning: Bool { self == .other || !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }
    var appURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }
}

struct Track: Equatable, Sendable {
    var id: String
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval
    var player: Player
    /// Spotify hands out a link; Music hands out the image itself.
    var artworkURL: URL?
    /// The app it plays in, when that isn't Spotify or Music.
    var otherApp: String?

    var appID: String { otherApp ?? player.bundleID }
}

/// One app with something loaded, playing or paused.
struct PlayerSession: Equatable, Identifiable, Sendable {
    var track: Track
    var clock: PlaybackClock
    /// Nil where the player has no such thing.
    var isShuffling: Bool?
    var isFavorite: Bool?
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
