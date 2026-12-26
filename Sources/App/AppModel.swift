import AppKit
import Observation

/// Owns every part of the app and passes changes between them.
@MainActor @Observable
final class AppModel {
    let preferences: Preferences
    let library = WallpaperLibrary()
    let nowPlaying: NowPlaying
    let equalizer: Equalizer
    let status: Status
    let search: MusicSearch
    let outputs = AudioOutputs()
    let updater = Updater()
    @ObservationIgnored private(set) lazy var players = PlayersController(model: self)
    /// Set by the app delegate, which owns the window.
    @ObservationIgnored var showSettings: (SettingsSection?) -> Void = { _ in }
    func openSettings(_ section: SettingsSection? = nil) { showSettings(section) }
    @ObservationIgnored var openLibrary: () -> Void = {}
    @ObservationIgnored var openSetup: () -> Void = {}

    @ObservationIgnored private(set) lazy var desktop = DesktopController(model: self)
    @ObservationIgnored private(set) lazy var lock = LockController(model: self)
    @ObservationIgnored private var shuffleTimer: Timer?

    init(preferences: Preferences? = nil) {
        let preferences = preferences ?? Preferences()
        self.preferences = preferences
        nowPlaying = NowPlaying(preferences: preferences)
        equalizer = Equalizer(preferences: preferences)
        status = Status(preferences: preferences)
        search = MusicSearch(nowPlaying: nowPlaying, preferences: preferences)
    }

    func start() {
        preferences.onChange = { [weak self] old, new in self?.settingsChanged(old, new) }
        desktop.start()
        lock.start()
        nowPlaying.start()
        players.start()
        nowPlaying.wantsMotion = wantsDesktopMotion
        scheduleShuffle()
        updater.start()
        watch { [weak self] in
            guard let self else { return }
            // Read here so each of these triggers another pass when it changes.
            _ = (nowPlaying.track, nowPlaying.artworkFile, nowPlaying.motion, nowPlaying.clock)
        } then: { [weak self] in
            guard let self else { return }
            lock.update()
            if preferences.values.artOnDesktop { desktop.update(); desktop.follow(nowPlaying.clock) }
            equalizer.update(player: nowPlaying.track?.appID, isPlaying: nowPlaying.isPlaying)
        }
    }

    func loadQueue() async {
        #if DEBUG
        if nowPlaying.isDemo { search.fillDemoQueue(); return }
        #endif
        await search.loadQueue()
    }

    func stop() {
        preferences.save()
        nowPlaying.stop()
        equalizer.stop()
        lock.stop()
        if preferences.values.matchSystemWallpaper { SystemWallpaper.restore() }
    }

    private func watch(_ read: @escaping () -> Void, then act: @escaping () -> Void) {
        withObservationTracking(read) { [weak self] in
            Task { @MainActor in
                act()
                self?.watch(read, then: act)
            }
        }
    }

    // MARK: What each display shows

    func wallpaperID(for display: String) -> String {
        let v = preferences.values
        return v.sameOnAllDisplays ? v.wallpaper : v.wallpaperByDisplay[display] ?? v.wallpaper
    }

    /// Pass nil to set every display.
    func setWallpaper(_ id: String, for display: String?) {
        var v = preferences.values
        if let display, !v.sameOnAllDisplays { v.wallpaperByDisplay[display] = id } else { v.wallpaper = id; v.wallpaperByDisplay = [:] }
        preferences.values = v
    }

    /// Gives one display its own, and leaves the others as they look now.
    func useWallpaper(_ id: String, onlyOn display: String) {
        var v = preferences.values
        if v.sameOnAllDisplays { v.wallpaperByDisplay = [:]; v.sameOnAllDisplays = false }
        v.wallpaperByDisplay[display] = id
        preferences.values = v
    }

    func isFavorite(_ wallpaper: Wallpaper) -> Bool { preferences.values.favorites.contains(wallpaper.id) }
    func toggleFavorite(_ wallpaper: Wallpaper) {
        if isFavorite(wallpaper) { preferences.values.favorites.removeAll { $0 == wallpaper.id } } else { preferences.values.favorites.insert(wallpaper.id, at: 0) }
    }

    var wantsDesktopMotion: Bool { preferences.values.artOnDesktop }

    private var songBackdrop: Backdrop? {
        guard nowPlaying.track != nil else { return nil }
        switch nowPlaying.motion {
        case .clip(let url): return .songVideo(url, follows: false)
        case .full(let url): return .songVideo(url, follows: true)
        case nil: return nowPlaying.artworkFile.map(Backdrop.artwork)
        }
    }

    func desktopBackdrop(for display: String) -> Backdrop {
        if preferences.values.artOnDesktop, nowPlaying.isPlaying, let song = songBackdrop { return song }
        return library.wallpaper(wallpaperID(for: display)).backdrop
    }

    /// The song's art fills the lock screen, rather than the wallpaper.
    var isArtShowing: Bool { preferences.values.lockExpanded && preferences.values.lockPlayer && nowPlaying.track != nil }

    func lockBackdrop(for display: String) -> Backdrop {
        if isArtShowing, let song = songBackdrop { return song }
        return library.wallpaper(wallpaperID(for: display)).backdrop
    }

    // MARK: Changes

    private func settingsChanged(_ old: SettingsValues, _ new: SettingsValues) {
        // A heart changes nothing on any screen.
        var same = old
        (same.favorites, same.shuffleFavorites) = (new.favorites, new.shuffleFavorites)
        if same == new { return }
        desktop.update()
        lock.updateWallpaper()
        lock.update()
        players.update()
        if old.mediaEnabled != new.mediaEnabled || old.otherApps != new.otherApps { nowPlaying.updateSystemPlayer() }
        nowPlaying.wantsMotion = wantsDesktopMotion || (lock.isShowing && new.lockExpanded)
        if old.mediaEnabled != new.mediaEnabled { nowPlaying.refresh() }
        if old.onlineArtwork != new.onlineArtwork || old.musicVideos != new.musicVideos || (new.lyrics && nowPlaying.lyrics == .none) {
            nowPlaying.reloadDetails()
        }
        if old.equalizer != new.equalizer || old.equalizerGains != new.equalizerGains || old.reactive != new.reactive { equalizer.update() }
        if old.place != new.place || old.weather != new.weather || old.accessories != new.accessories { status.refresh() }
        if old.shuffle != new.shuffle { scheduleShuffle() }
        let choice = { (v: SettingsValues) in [v.wallpaper, "\(v.sameOnAllDisplays)"] + v.wallpaperByDisplay.sorted { $0.key < $1.key }.map(\.value) }
        // The lock screen's own wallpaper already matches.
        if new.matchSystemWallpaper, !new.lockEnabled, !old.matchSystemWallpaper || old.lockEnabled || choice(old) != choice(new) { matchSystem() }
        if old.matchSystemWallpaper, !new.matchSystemWallpaper { SystemWallpaper.restore() }
    }

    private func matchSystem() {
        SystemWallpaper.apply { [self] screen in library.wallpaper(wallpaperID(for: screen.uuid)) }
    }

    func shuffle() {
        var v = preferences.values
        let favorites = v.favorites.filter { library.find($0) != nil }
        let pool = v.shuffleFavorites && favorites.count > 1 ? favorites : library.all.map(\.id)
        func pick(not current: String) -> String { pool.filter { $0 != current }.randomElement() ?? current }
        v.wallpaper = pick(not: v.wallpaper)
        if !v.sameOnAllDisplays { for screen in NSScreen.screens { v.wallpaperByDisplay[screen.uuid] = pick(not: wallpaperID(for: screen.uuid)) } }
        preferences.values = v
    }

    private func scheduleShuffle() {
        shuffleTimer?.invalidate()
        shuffleTimer = nil
        let interval = TimeInterval(preferences.values.shuffle.rawValue)
        guard interval > 0 else { return }
        shuffleTimer = .scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.shuffle() } }
        shuffleTimer?.tolerance = interval * 0.1
    }

    func importFiles(_ urls: [URL], for display: String?) {
        Task { if let id = await library.add(urls) { setWallpaper(id, for: display) } }
    }

    func delete(_ file: ImportedFile) {
        var v = preferences.values
        if v.wallpaper == file.id { v.wallpaper = SceneSpec.standard.id }
        v.wallpaperByDisplay = v.wallpaperByDisplay.filter { $0.value != file.id }
        v.favorites.removeAll { $0 == file.id }
        preferences.values = v
        library.remove(file)
    }
}
