import AppKit
import Observation

/// What is playing, and everything the lock screen wants to show about it.
@MainActor @Observable
final class NowPlaying {
    enum LyricsState: Equatable { case none, loading, loaded(Lyrics), notFound, failed }

    enum Motion: Equatable {
        /// Apple's 30 second clip or an animated cover: loops on its own.
        case clip(URL)
        /// The user's own full-length video: follows the song's position.
        case full(URL)
    }

    private(set) var track: Track?
    private(set) var clock = PlaybackClock.stopped
    private(set) var artwork: NSImage?
    /// A light shade of the cover's strongest colour.
    private(set) var artworkTint: NSColor?
    /// The sharpest cover found so far, on disk.
    private(set) var artworkFile: URL?
    private(set) var motion: Motion?
    private(set) var lyrics = LyricsState.none
    private(set) var access: [Player: AutomationAccess] = [:]
    var lyricsOffset: TimeInterval = 0

    var isPlaying: Bool { track != nil && clock.isPlaying }
    var currentLyrics: Lyrics? { if case .loaded(let l) = lyrics { l } else { nil } }

    /// Videos are tens of megabytes, so they are fetched only while something can show them.
    @ObservationIgnored var wantsMotion = false {
        didSet { if wantsMotion, !oldValue { loadMotion() } }
    }
    /// Checks for drift and seeks, only while a position is on screen.
    @ObservationIgnored var isWatched = false {
        didSet { if isWatched != oldValue { updatePolling() } }
    }

    @ObservationIgnored private let bridge = PlayerBridge()
    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    @ObservationIgnored private var poll: Timer?
    @ObservationIgnored private var details: Task<Void, Never>?
    @ObservationIgnored private var motionTask: Task<Void, Never>?
    @ObservationIgnored private var albumPage: URL?
    @ObservationIgnored private var catalogLookup: Task<CatalogClient.Song?, Never>?
    @ObservationIgnored private var isRefreshing = false
    @ObservationIgnored private var refreshAgain = false
    @ObservationIgnored private var isDemo = false

    init(preferences: Preferences) { self.preferences = preferences }

    func start() {
        guard observers.isEmpty else { return }
        for player in Player.allCases { observe(DistributedNotificationCenter.default(), player.notification) }
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didTerminateApplicationNotification)
        refresh()
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name) {
        observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }))
    }

    private func updatePolling() {
        poll?.invalidate()
        poll = nil
        guard isWatched else { return }
        refresh()
        poll = .scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if self?.isPlaying == true { self?.refresh() } }
        }
        poll?.tolerance = 1
    }

    // MARK: Controls

    func playPause() {
        clock = PlaybackClock(position: clock.position(at: .now), timestamp: .now, isPlaying: !clock.isPlaying)
        send(.playPause)
    }
    func next() { send(.next) }
    func previous() { send(.previous) }
    func seek(to time: TimeInterval) {
        clock = PlaybackClock(position: time, timestamp: .now, isPlaying: clock.isPlaying)
        send(.seek(time))
    }

    private func send(_ command: PlayerBridge.Command) {
        guard !isDemo, let player = track?.player, player.isRunning else { return }
        Task {
            await bridge.send(command, to: player)
            try? await Task.sleep(for: .milliseconds(150))
            refresh()
        }
    }

    // MARK: State

    func requestAccess(to player: Player) async {
        guard player.isRunning else { return }
        access[player] = await bridge.access(to: player, ask: true)
        refresh()
    }

    func refresh() {
        guard !isDemo else { return }
        guard !isRefreshing else { refreshAgain = true; return }
        isRefreshing = true
        Task {
            await readPlayers()
            isRefreshing = false
            if refreshAgain { refreshAgain = false; refresh() }
        }
    }

    private func readPlayers() async {
        guard preferences.values.mediaEnabled else { return apply(.init()) }
        let candidates: [Player] = switch preferences.values.source {
        case .auto: Player.allCases
        case .spotify: [.spotify]
        case .music: [.music]
        }
        var found: [PlayerBridge.Snapshot] = []
        for player in candidates where player.isRunning {
            if access[player] != .granted { access[player] = await bridge.access(to: player, ask: access[player] == nil) }
            guard access[player] == .granted else { continue }
            do {
                let snapshot = try await bridge.snapshot(of: player)
                if snapshot.track != nil { found.append(snapshot) }
            } catch PlayerBridge.Failure.notPermitted {
                access[player] = .denied
            } catch {
                log.debug("\(player.name, privacy: .public) did not answer: \(String(describing: error), privacy: .public)")
            }
        }
        // Whoever is playing wins; when both are paused, stay with the one already showing.
        apply(found.first { $0.isPlaying } ?? found.first { $0.track?.player == track?.player } ?? found.first ?? .init())
    }

    private func apply(_ snapshot: PlayerBridge.Snapshot) {
        // A check that began before the demo must not end it.
        guard !isDemo else { return }
        let fresh = PlaybackClock(position: snapshot.position, timestamp: snapshot.takenAt, isPlaying: snapshot.isPlaying)
        let isNewSong = snapshot.track?.id != track?.id
        if isNewSong || clock.differsNoticeably(from: fresh) { clock = fresh }
        if snapshot.track != track { track = snapshot.track }
        if isNewSong { loadDetails() }
    }

    /// Re-reads lyrics and artwork, for when a setting that affects them changed.
    func reloadDetails() { loadDetails() }

    private func loadDetails() {
        details?.cancel()
        motionTask?.cancel()
        catalogLookup?.cancel()
        motion = nil
        lyricsOffset = 0
        guard let track else {
            artwork = nil; artworkTint = nil; artworkFile = nil; lyrics = .none
            return
        }
        let values = preferences.values
        lyrics = values.lyrics ? .loading : .none

        let lookup = Task<CatalogClient.Song?, Never> {
            // Skipping through an album should not fire a request for every song passed.
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return nil }
            return (try? await CatalogClient().song(for: track)) ?? nil
        }
        catalogLookup = values.onlineArtwork || values.musicVideos ? lookup : nil
        if catalogLookup == nil { lookup.cancel() }

        details = Task {
            async let words: Void = loadLyrics(track)
            await loadArtwork(track)
            await words
        }
        if wantsMotion { loadMotion() }
    }

    private func loadLyrics(_ track: Track) async {
        guard preferences.values.lyrics else { return }
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled else { return }
        let state: LyricsState
        do { state = try await LyricsClient().lyrics(for: track).map(LyricsState.loaded) ?? .notFound } catch { state = .failed }
        if !Task.isCancelled { lyrics = state }
    }

    private func loadArtwork(_ track: Track) async {
        var first: URL?
        if let remote = track.artworkURL {
            first = try? await DiskCache.fetch(remote, ext: "jpg")
        } else if track.player == .music, !isDemo, let data = await bridge.musicArtwork(), data.count > 100 {
            let file = DiskCache.file(for: URL(string: "music://\(track.id)")!, ext: "img")
            if (try? data.write(to: file)) != nil { first = file }
        }
        guard !Task.isCancelled else { return }
        await show(first)

        guard preferences.values.onlineArtwork, let remote = await catalogLookup?.value?.artworkURL,
              let sharp = try? await DiskCache.fetch(remote, ext: "jpg"), !Task.isCancelled else { return }
        await show(sharp)
    }

    private func show(_ file: URL?) async {
        guard let file else { artwork = nil; artworkTint = nil; artworkFile = nil; return }
        let (image, tint) = await Task.detached {
            let image = ImageLoader.load(file, covering: CGSize(width: 900, height: 900))
            return (image, image.flatMap(ArtworkTint.color))
        }.value
        guard !Task.isCancelled, let image else { return }
        artwork = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        artworkTint = tint
        artworkFile = file
    }

    private func loadMotion() {
        motionTask?.cancel()
        guard let track, motion == nil else { return }
        if let own = LocalVideos.match(track) { motion = .full(own); return }
        guard preferences.values.musicVideos else { return }
        let page = catalogLookup
        motionTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            var remote = (try? await CatalogClient().musicVideo(for: track)) ?? nil
            if remote == nil, let album = await page?.value?.albumPageURL {
                remote = (try? await AnimatedCoverClient().coverVideo(onAlbumPage: album)) ?? nil
            }
            guard let remote, !Task.isCancelled else { return }
            // Streams play in place; plain files are kept, so looping costs no more network.
            let url = remote.pathExtension == "m3u8" ? remote : try? await DiskCache.fetch(remote, ext: "mp4")
            if !Task.isCancelled, let url { motion = .clip(url) }
        }
    }

    // MARK: Demo

    /// A song to show in previews while nothing is playing. Uses the same lookups as the real thing.
    func startDemo(title: String = "Blinding Lights", artist: String = "The Weeknd", duration: TimeInterval = 200, at position: TimeInterval = 28) {
        isDemo = true
        track = Track(id: "demo", title: title, artist: artist, album: "", duration: duration, player: .music)
        clock = PlaybackClock(position: position, timestamp: .now, isPlaying: true)
        loadDetails()
    }

    func stopDemo() {
        guard isDemo else { return }
        isDemo = false
        track = nil
        clock = .stopped
        loadDetails()
        refresh()
    }
}
