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
    }

    enum Failure: Error { case notPermitted, script(Int) }

    enum Command: Sendable {
        case playPause, next, previous
        case seek(TimeInterval)

        var source: String {
            switch self {
            case .playPause: "playpause"
            case .next: "next track"
            case .previous: "previous track"
            case .seek(let time): "set player position to \(Int(max(0, time)))"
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
            let extra = player == .spotify ? "id of t, artwork url of t" : "persistent ID of t"
            let r = try run("""
                tell application id "\(player.bundleID)"
                    if player state is stopped then return {"stopped"}
                    set t to current track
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
                    artworkURL: r.atIndex(8)?.stringValue.flatMap(URL.init(string:))
                ),
                position: r.atIndex(2)?.doubleValue ?? 0,
                isPlaying: state == "playing",
                takenAt: taken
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
            _ = try run("tell application id \"\(player.bundleID)\" to \(command.source)", reuse: reuse)
        }
    }
}
