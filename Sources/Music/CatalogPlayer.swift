import AppKit

/// Plays any song in the Apple Music catalogue, in the Music app, without ever showing it.
///
/// AppleScript only reaches songs already in the library. macOS has another way, which it uses
/// itself when music is asked for by voice: it hands Music a list of songs from the store. The
/// calls are private, so they are looked up at runtime.
enum CatalogPlayer {
    enum Outcome { case done, unavailable }

    /// An error, or zero. Nothing else is passed, whatever is left in the registers after it.
    private typealias Reply = @convention(block) (UInt32) -> Void
    private struct Calls: @unchecked Sendable {
        let create: @convention(c) (CFAllocator?, UInt32) -> UnsafeMutableRawPointer?
        let setSongs: @convention(c) (UnsafeMutableRawPointer, CFArray) -> Void
        let setImmediate: @convention(c) (UnsafeMutableRawPointer, Bool) -> Void
        let play: @convention(c) (UnsafeMutableRawPointer, DispatchQueue, @escaping Reply) -> Void
        let insert: @convention(c) (UnsafeMutableRawPointer, UInt32, CFDictionary?, DispatchQueue, @escaping Reply) -> Void
    }

    private static let calls: Calls? = {
        guard let library = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY) else { return nil }
        func find<T>(_ name: String, as type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }
        guard let create = find("MRSystemAppPlaybackQueueCreate", as: (@convention(c) (CFAllocator?, UInt32) -> UnsafeMutableRawPointer?).self),
              let setSongs = find("MRSystemAppPlaybackQueueSetTracklistStoreIDs", as: (@convention(c) (UnsafeMutableRawPointer, CFArray) -> Void).self),
              let setImmediate = find("MRSystemAppPlaybackQueueSetIsRequestingImmediatePlayback", as: (@convention(c) (UnsafeMutableRawPointer, Bool) -> Void).self),
              let play = find("MRMediaRemoteSetSystemAppPlaybackQueue", as: (@convention(c) (UnsafeMutableRawPointer, DispatchQueue, @escaping Reply) -> Void).self),
              let insert = find("MRMediaRemoteInsertSystemAppPlaybackQueue", as: (@convention(c) (UnsafeMutableRawPointer, UInt32, CFDictionary?, DispatchQueue, @escaping Reply) -> Void).self)
        else { return nil }
        return Calls(create: create, setSongs: setSongs, setImmediate: setImmediate, play: play, insert: insert)
    }()

    /// Plays the first song now and the rest after it.
    static func play(_ songs: [Int]) async -> Outcome {
        guard await openQuietly() else { return .unavailable }
        return await send(songs) { calls, list, reply in
            calls.setImmediate(list, true)
            calls.play(list, .global(), reply)
        }
    }

    /// Puts songs right after the one playing.
    static func playNext(_ songs: [Int]) async -> Outcome {
        await send(songs) { calls, list, reply in calls.insert(list, 0, nil, .global(), reply) }
    }

    private static func send(_ songs: [Int], _ work: (Calls, UnsafeMutableRawPointer, @escaping Reply) -> Void) async -> Outcome {
        // 3 is a list of songs from the store.
        guard !songs.isEmpty, let calls, let list = calls.create(nil, 3) else { return .unavailable }
        calls.setSongs(list, songs.map(String.init) as CFArray)
        return await withCheckedContinuation { continuation in
            let once = Once(continuation)
            work(calls, list) { error in once.finish(error == 0 ? .done : .unavailable) }
            DispatchQueue.global().asyncAfter(deadline: .now() + 8) { once.finish(.unavailable) }
        }
    }

    /// Whichever comes first, the answer or giving up on it.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Outcome, Never>?
        init(_ continuation: CheckedContinuation<Outcome, Never>) { self.continuation = continuation }
        func finish(_ outcome: Outcome) {
            lock.lock(); defer { lock.unlock() }
            continuation?.resume(returning: outcome)
            continuation = nil
        }
    }

    /// Starts Music hidden if it isn't running. If it is, its windows are left exactly as they are.
    private static func openQuietly() async -> Bool {
        guard !Player.music.isRunning else { return true }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Player.music.bundleID) else { return false }
        let quiet = NSWorkspace.OpenConfiguration()
        quiet.activates = false
        quiet.hides = true
        guard let running = try? await NSWorkspace.shared.openApplication(at: app, configuration: quiet) else { return false }
        for _ in 0..<60 where !running.isFinishedLaunching { try? await Task.sleep(for: .milliseconds(250)) }
        // It takes orders a moment after it says it is ready.
        try? await Task.sleep(for: .seconds(1.5))
        return true
    }
}
