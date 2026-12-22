import AppKit
import CoreServices

enum AutomationAccess: Sendable { case unknown, granted, denied }

/// Talks to Spotify and Music over AppleScript, off the main thread so a busy player
/// can never stall the wallpaper. Callers check the player is running first, because
/// `tell application` would otherwise launch it.
final class PlayerBridge: @unchecked Sendable {
    struct Snapshot: Sendable {
        var track: Track?
        var position: TimeInterval = 0
        var isPlaying = false
        var takenAt = Date.now
        var isShuffling: Bool?
        var isFavorite: Bool?
    }

    enum Failure: Error { case notPermitted, script(Int) }

    enum Command: Sendable {
        case playPause, next, previous
        case seek(TimeInterval)
        case shuffle(Bool)
        case favorite(Bool)

        var source: String {
            switch self {
            case .playPause: "playpause"
            case .next: "next track"
            case .previous: "previous track"
            case .seek(let time): "set player position to \(Int(max(0, time)))"
            case .shuffle, .favorite: ""
            }
        }

        func source(for player: Player) -> String {
            switch self {
            case .shuffle(let on): "set \(player == .spotify ? "shuffling" : "shuffle enabled") to \(on)"
            case .favorite(let on): "set favorited of current track to \(on)"
            default: source
            }
        }
    }

    private let queue = DispatchQueue(label: "overture.players", qos: .userInitiated)
    /// Only touched on `queue`.
    private var compiled: [String: NSAppleScript] = [:]

    private func perform<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result(catching: work)) }
        }
    }

    private func run(_ source: String, reuse: Bool = true) throws -> NSAppleEventDescriptor {
        guard let script = compiled[source] ?? NSAppleScript(source: source) else { throw Failure.script(0) }
        if reuse { compiled[source] = script }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error {
            let code = error[NSAppleScript.errorNumber] as? Int ?? 0
            throw code == errAEEventNotPermitted ? Failure.notPermitted : Failure.script(code)
        }
        return result
    }

    func access(to player: Player, ask: Bool) async -> AutomationAccess {
        (try? await perform {
            let target = NSAppleEventDescriptor(bundleIdentifier: player.bundleID)
            switch Int(AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, ask)) {
            case Int(noErr): return .granted
            case errAEEventNotPermitted: return .denied
            default: return .unknown
            }
        }) ?? .unknown
    }

    func snapshot(of player: Player) async throws -> Snapshot {
        try await perform { [self] in
            let extra = player == .spotify ? "id of t, artwork url of t, shuffling" : "persistent ID of t, shuffle enabled, fav"
            let r = try run("""
                tell application id "\(player.bundleID)"
                    if player state is stopped then return {"stopped"}
                    set t to current track
                    \(player == .music ? "set fav to false\ntry\nset fav to favorited of t\nend try" : "")
                    return {player state as text, player position, name of t, artist of t, album of t, duration of t, \(extra)}
                end tell
                """)
            let taken = Date.now
            guard r.numberOfItems >= 7, let state = r.atIndex(1)?.stringValue else { return Snapshot() }
            let duration = r.atIndex(6)?.doubleValue ?? 0
            let title = r.atIndex(3)?.stringValue ?? ""
            guard !title.isEmpty else { return Snapshot() }
            return Snapshot(
                track: Track(
                    id: r.atIndex(7)?.stringValue ?? title,
                    title: title,
                    artist: r.atIndex(4)?.stringValue ?? "",
                    album: r.atIndex(5)?.stringValue ?? "",
                    // Spotify counts in milliseconds, Music in seconds.
                    duration: player == .spotify ? duration / 1000 : duration,
                    player: player,
                    artworkURL: player == .spotify ? r.atIndex(8)?.stringValue.flatMap(URL.init(string:)) : nil
                ),
                position: r.atIndex(2)?.doubleValue ?? 0,
                isPlaying: state == "playing",
                takenAt: taken,
                isShuffling: r.atIndex(player == .spotify ? 9 : 8)?.booleanValue,
                isFavorite: player == .music ? r.atIndex(9)?.booleanValue : nil
            )
        }
    }

    func musicArtwork() async -> Data? {
        try? await perform { [self] in
            let r = try run("""
                tell application id "com.apple.Music"
                    if (count of artworks of current track) is 0 then return ""
                    return raw data of artwork 1 of current track
                end tell
                """)
            return r.data
        }
    }

    func send(_ command: Command, to player: Player) async {
        _ = try? await perform { [self] in
            var reuse = true
            if case .seek = command { reuse = false }
            _ = try run("tell application id \"\(player.bundleID)\" to \(command.source(for: player))", reuse: reuse)
        }
    }

    // MARK: Apple Music's library

    /// Quotes text for AppleScript, so a title can never become part of the script.
    static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private static let listing = """
        set out to {}
        repeat with t in found
            set end of out to {persistent ID of t, name of t, artist of t, album of t, duration of t}
        end repeat
        return out
        """

    private func items(_ list: NSAppleEventDescriptor) -> [LibraryItem] {
        guard list.numberOfItems > 0 else { return [] }
        return (1...list.numberOfItems).compactMap { i in
            guard let r = list.atIndex(i), r.numberOfItems >= 5, let id = r.atIndex(1)?.stringValue, let title = r.atIndex(2)?.stringValue else { return nil }
            return LibraryItem(id: id, title: title, artist: r.atIndex(3)?.stringValue ?? "", album: r.atIndex(4)?.stringValue ?? "", duration: r.atIndex(5)?.doubleValue ?? 0)
        }
    }

    func searchLibrary(_ text: String, limit: Int = 12) async throws -> [LibraryItem] {
        try await perform { [self] in
            items(try run("""
                tell application id "com.apple.Music"
                    set found to search library playlist 1 for \(Self.quoted(text))
                    if (count of found) > \(limit) then set found to items 1 thru \(limit) of found
                    \(Self.listing)
                end tell
                """, reuse: false))
        }
    }

    func playlists() async throws -> [LibraryPlaylist] {
        try await perform { [self] in
            let r = try run("""
                tell application id "com.apple.Music" to return {name of user playlists, persistent ID of user playlists}
                """)
            guard let names = r.atIndex(1), let ids = r.atIndex(2), names.numberOfItems > 0 else { return [] }
            return (1...names.numberOfItems).compactMap { i in
                guard let name = names.atIndex(i)?.stringValue, let id = ids.atIndex(i)?.stringValue else { return nil }
                return LibraryPlaylist(id: id, name: name)
            }
        }
    }

    /// What follows in the current playlist. Music doesn't share its Playing Next list.
    func upNext(limit: Int = 20) async throws -> [LibraryItem] {
        try await perform { [self] in
            items(try run("""
                tell application id "com.apple.Music"
                    set here to index of current track
                    set total to count of tracks of current playlist
                    if here is greater than or equal to total then return {}
                    set last_ to here + \(limit)
                    if last_ > total then set last_ to total
                    set found to tracks (here + 1) thru last_ of current playlist
                    \(Self.listing)
                end tell
                """))
        }
    }

    func play(_ item: LibraryItem, inQueue: Bool) async {
        let place = inQueue ? "current playlist" : "library playlist 1"
        _ = try? await perform { [self] in
            _ = try run("tell application id \"com.apple.Music\" to play (first track of \(place) whose persistent ID is \(Self.quoted(item.id)))", reuse: false)
        }
    }

    func play(_ playlist: LibraryPlaylist) async {
        _ = try? await perform { [self] in
            _ = try run("tell application id \"com.apple.Music\" to play (first user playlist whose persistent ID is \(Self.quoted(playlist.id)))", reuse: false)
        }
    }

    func artwork(of item: LibraryItem) async -> Data? {
        try? await perform { [self] in
            try run("""
                tell application id "com.apple.Music"
                    set t to first track of library playlist 1 whose persistent ID is \(Self.quoted(item.id))
                    if (count of artworks of t) is 0 then return ""
                    return raw data of artwork 1 of t
                end tell
                """, reuse: false).data
        }
    }
}

struct LibraryItem: Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval
}

struct LibraryPlaylist: Identifiable, Equatable, Sendable {
    var id: String
    var name: String
}
