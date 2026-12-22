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

    /// Every app with something loaded, the one being shown first.
    private(set) var sessions: [PlayerSession] = []
    /// Small covers for the other sessions, by app.
    private(set) var covers: [String: NSImage] = [:]
    private(set) var track: Track?
    private(set) var clock = PlaybackClock.stopped
    private(set) var artwork: NSImage?
    /// A light shade of the cover's strongest colour.
    private(set) var artworkTint: NSColor?
    private(set) var glowColor: NSColor?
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
    @ObservationIgnored private var watchers: Set<String> = []
    func setWatched(_ on: Bool, by name: String) {
        let before = watchers.isEmpty
        if on { watchers.insert(name) } else { watchers.remove(name) }
        if watchers.isEmpty != before { updatePolling() }
    }
    private var isWatched: Bool { !watchers.isEmpty }

    var current: PlayerSession? { sessions.first }

    @ObservationIgnored let bridge = PlayerBridge()
    @ObservationIgnored private let system = SystemPlayer()
    @ObservationIgnored private var chosen: String?
    @ObservationIgnored private var coverKeys: [String: String] = [:]
    @ObservationIgnored private var scripted: [PlayerSession] = []
    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    @ObservationIgnored private var poll: Timer?
    @ObservationIgnored private var details: Task<Void, Never>?
    @ObservationIgnored private var motionTask: Task<Void, Never>?
    @ObservationIgnored private var albumPage: URL?
    @ObservationIgnored private var catalogLookup: Task<CatalogClient.Song?, Never>?
    @ObservationIgnored private var isRefreshing = false
    @ObservationIgnored private var refreshAgain = false
    @ObservationIgnored private(set) var isDemo = false

    init(preferences: Preferences) { self.preferences = preferences }

    func start() {
        guard observers.isEmpty else { return }
        for player in Player.scriptable { observe(DistributedNotificationCenter.default(), player.notification) }
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didTerminateApplicationNotification)
        system.onChange = { [weak self] in self?.arrange() }
        updateSystemPlayer()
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

    func updateSystemPlayer() {
        let v = preferences.values
        v.mediaEnabled && v.otherApps && v.source == .auto ? system.start() : system.stop()
    }

    func stop() { system.stop() }

    // MARK: Controls

    /// Shows this app's song everywhere, until it closes.
    func choose(_ session: PlayerSession) {
        chosen = session.id
        isDemo ? show(sessions) : arrange()
    }

    func playPause(_ session: PlayerSession? = nil) {
        guard let target = session ?? current else { return }
        edit(target) { $0.clock = PlaybackClock(position: $0.clock.position(at: .now), timestamp: .now, isPlaying: !$0.clock.isPlaying) }
        send(.playPause, to: target)
    }
    func next(_ session: PlayerSession? = nil) { if let target = session ?? current { send(.next, to: target) } }
    func previous() { if let current { send(.previous, to: current) } }
    func seek(to time: TimeInterval) {
        guard let current, current.track.player != .other else { return }
        edit(current) { $0.clock = PlaybackClock(position: time, timestamp: .now, isPlaying: $0.clock.isPlaying) }
        send(.seek(time), to: current)
    }
    func toggleShuffle() {
        guard let current, let on = current.isShuffling else { return }
        edit(current) { $0.isShuffling = !on }
        send(.shuffle(!on), to: current)
    }
    func toggleFavorite() {
        guard let current, let on = current.isFavorite else { return }
        edit(current) { $0.isFavorite = !on }
        send(.favorite(!on), to: current)
    }

    /// Shows the result of a click at once; the player's own answer follows and corrects it.
    private func edit(_ session: PlayerSession, _ change: (inout PlayerSession) -> Void) {
        guard let i = sessions.firstIndex(where: { $0.id == session.id }) else { return }
        change(&sessions[i])
        if i == 0 { clock = sessions[0].clock }
    }

    private func send(_ command: PlayerBridge.Command, to session: PlayerSession) {
        guard !isDemo else { return }
        guard session.track.player != .other else { MediaKeys.send(command); return }
        guard session.track.player.isRunning else { return }
        Task {
            await bridge.send(command, to: session.track.player)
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
        guard preferences.values.mediaEnabled else { scripted = []; return arrange() }
        let candidates: [Player] = switch preferences.values.source {
        case .auto: Player.scriptable
        case .spotify: [.spotify]
        case .music: [.music]
        }
        var found: [PlayerSession] = []
        for player in candidates where player.isRunning {
            if access[player] != .granted { access[player] = await bridge.access(to: player, ask: access[player] == nil) }
            guard access[player] == .granted else { continue }
            do {
                let s = try await bridge.snapshot(of: player)
                if let track = s.track {
                    found.append(PlayerSession(track: track, clock: PlaybackClock(position: s.position, timestamp: s.takenAt, isPlaying: s.isPlaying),
                                               isShuffling: s.isShuffling, isFavorite: s.isFavorite))
                }
            } catch PlayerBridge.Failure.notPermitted {
                access[player] = .denied
            } catch {
                log.debug("\(player.name, privacy: .public) did not answer: \(String(describing: error), privacy: .public)")
            }
        }
        scripted = found
        arrange()
    }

    private func arrange() {
        // A check that began before the demo must not end it.
        guard !isDemo else { return }
        var all = scripted
        // Spotify and Music answer for themselves, with more detail.
        if let other = system.session, preferences.values.mediaEnabled, !Player.scriptable.contains(where: { $0.bundleID == other.id }) { all.append(other) }
        show(all)
    }

    /// The app the user picked leads, then whichever is playing, then the one already showing.
    static func ordered(_ all: [PlayerSession], chosen: String?, showing: String?) -> [PlayerSession] {
        func rank(_ s: PlayerSession) -> Int { s.id == chosen ? 0 : s.clock.isPlaying ? (s.id == showing ? 1 : 2) : s.id == showing ? 3 : 4 }
        return all.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    private func show(_ all: [PlayerSession]) {
        if let chosen, !all.contains(where: { $0.id == chosen }) { self.chosen = nil }
        let next = Self.ordered(all, chosen: chosen, showing: track?.appID)
        let isNewSong = next.first?.track.id != track?.id || next.first?.id != track?.appID
        let fresh = next.first?.clock ?? .stopped
        if isNewSong || clock.differsNoticeably(from: fresh) { clock = fresh }
        if next.first?.track != track { track = next.first?.track }
        if next != sessions { sessions = next }
        if isNewSong { loadDetails() }
        loadCovers()
    }

    private func loadCovers() {
        for session in sessions.dropFirst() where coverKeys[session.id] != session.track.id {
            coverKeys[session.id] = session.track.id
            covers[session.id] = nil
            Task {
                var file: URL?
                if let remote = session.track.artworkURL { file = remote.isFileURL ? remote : try? await DiskCache.fetch(remote, ext: "jpg") }
                if file == nil, preferences.values.onlineArtwork, let song = try? await CatalogClient().song(for: session.track), let remote = song.artworkURL {
                    file = try? await DiskCache.fetch(remote.resized(300), ext: "jpg")
                }
                guard let file, coverKeys[session.id] == session.track.id, let image = await SharedImages.shared.image(file, covering: CGSize(width: 160, height: 160)) else { return }
                covers[session.id] = NSImage(cgImage: image, size: .zero)
            }
        }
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
            artwork = nil; artworkTint = nil; glowColor = nil; artworkFile = nil; lyrics = .none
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
            first = remote.isFileURL ? remote : try? await DiskCache.fetch(remote, ext: "jpg")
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
        guard let file else { artwork = nil; artworkTint = nil; glowColor = nil; artworkFile = nil; return }
        let (image, tint, glow) = await Task.detached {
            let image = ImageLoader.load(file, covering: CGSize(width: 900, height: 900))
            return (image, image.flatMap(ArtworkTint.color), image.flatMap(ArtworkTint.glow))
        }.value
        guard !Task.isCancelled, let image else { return }
        artwork = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        artworkTint = tint
        glowColor = glow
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
        let playing = PlaybackClock(position: position, timestamp: .now, isPlaying: true)
        show([
            PlayerSession(track: Track(id: "demo", title: title, artist: artist, album: "", duration: duration, player: .music), clock: playing, isShuffling: false, isFavorite: true),
            PlayerSession(track: Track(id: "demo2", title: "Die With A Smile", artist: "Lady Gaga, Bruno Mars", album: "", duration: 251, player: .spotify),
                          clock: PlaybackClock(position: 60, timestamp: .now, isPlaying: false), isShuffling: true),
        ])
    }

    func stopDemo() {
        guard isDemo else { return }
        isDemo = false
        arrange()
        refresh()
    }
}
