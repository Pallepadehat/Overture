import AppKit
import Observation

/// Search and the queue, shared by every player.
@MainActor @Observable
final class MusicSearch {
    enum Scope { case songs, playlists }
    enum Result: Identifiable, Equatable {
        case library(LibraryItem)
        case catalog(CatalogClient.Hit)
        case playlist(LibraryPlaylist)

        var id: String { switch self { case .library(let i): "l" + i.id; case .catalog(let h): "c" + h.id; case .playlist(let p): "p" + p.id } }
        var title: String { switch self { case .library(let i): i.title; case .catalog(let h): h.title; case .playlist(let p): p.name } }
        var detail: String { switch self { case .library(let i): i.artist; case .catalog(let h): h.artist; case .playlist: "Playlist" } }
    }

    var text = "" { didSet { if text != oldValue { search() } } }
    var scope = Scope.songs { didSet { if scope != oldValue { search() } } }
    private(set) var results: [Result] = []
    private(set) var isSearching = false
    private(set) var message: String?

    /// The result being started, which takes a moment for songs outside the library.
    private(set) var starting: String?
    /// Why the last one didn't start.
    private(set) var problem: String?

    private(set) var queue: [Result] = []
    private(set) var queueMessage: String?
    private(set) var images: [String: NSImage] = [:]

    @ObservationIgnored private let nowPlaying: NowPlaying
    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var requested: Set<String> = []

    init(nowPlaying: NowPlaying, preferences: Preferences) {
        self.nowPlaying = nowPlaying
        self.preferences = preferences
    }

    private var canUseLibrary: Bool { Player.music.isRunning && nowPlaying.access[.music] == .granted }

    private func search() {
        task?.cancel()
        problem = nil
        let query = text.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { results = []; message = nil; isSearching = false; return }
        isSearching = true
        task = Task {
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }
            let found = await scope == .songs ? songs(query) : playlists(query)
            guard !Task.isCancelled else { return }
            results = found.0
            message = found.0.isEmpty ? found.1 : nil
            isSearching = false
        }
    }

    private func songs(_ query: String) async -> ([Result], String) {
        async let remote = preferences.values.searchAppleMusic ? try? CatalogClient().songs(matching: query) : []
        let own = canUseLibrary ? (try? await nowPlaying.bridge.searchLibrary(query)) ?? [] : []
        let hits = await remote
        var known = Set(own.map { TrackMatch.normalized($0.title) + TrackMatch.normalized($0.artist) })
        // The same song is often on several albums. Once is enough.
        let others = (hits ?? []).filter { known.insert(TrackMatch.normalized($0.title) + TrackMatch.normalized($0.artist)).inserted }
        return (own.map(Result.library) + others.map(Result.catalog), hits == nil ? "Couldn’t search. Check your connection." : "Nothing found for “\(query)”.")
    }

    private func playlists(_ query: String) async -> ([Result], String) {
        guard canUseLibrary else { return ([], "Open Apple Music to search your playlists.") }
        let all = (try? await nowPlaying.bridge.playlists()) ?? []
        return (all.filter { $0.name.localizedStandardContains(query) }.prefix(20).map(Result.playlist), "No playlist called “\(query)”.")
    }

    func open(_ result: Result) {
        switch result {
        case .library(let item): run { await self.nowPlaying.bridge.play(item, inQueue: false) }
        case .playlist(let list): run { await self.nowPlaying.bridge.play(list) }
        case .catalog(let hit): usesSpotify ? openInSpotify(hit) : play(hit)
        }
    }

    /// Spotify only takes songs by its own IDs, which need a developer account to look up.
    private var usesSpotify: Bool {
        let source = preferences.values.source
        return Player.spotify.appURL != nil && (source == .spotify || (source == .auto && nowPlaying.track?.player == .spotify))
    }
    func playsHere(_ result: Result) -> Bool { if case .catalog = result { !usesSpotify } else { true } }

    private func openInSpotify(_ hit: CatalogClient.Hit) {
        let query = "\(hit.title) \(hit.artist)".addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        if let url = URL(string: "spotify:search:" + query) { NSWorkspace.shared.open(url) }
    }

    private func play(_ hit: CatalogClient.Hit) {
        guard starting == nil else { return }
        starting = "c" + hit.id
        problem = nil
        Task {
            switch await CatalogPlayer.play(title: hit.title, page: hit.page) {
            case .playing: problem = nil
            case .needsPermission: problem = "Allow Overture under Privacy & Security › Accessibility so it can press play in Music. Then try again."
            case .notFound: problem = "Couldn’t start this one. Its page is open in Music."
            }
            for _ in 0..<4 {
                try? await Task.sleep(for: .milliseconds(500))
                nowPlaying.refresh()
            }
            starting = nil
        }
    }

    private func run(_ work: @escaping () async -> Void) {
        Task {
            await work()
            try? await Task.sleep(for: .milliseconds(250))
            nowPlaying.refresh()
        }
    }

    // MARK: Queue

    func loadQueue() async {
        guard nowPlaying.track?.player == .music else {
            queue = []
            queueMessage = nowPlaying.track == nil ? "Nothing is playing." : "\(nowPlaying.track?.player == .spotify ? "Spotify" : "This app") doesn’t share its queue."
            return
        }
        let track = nowPlaying.track
        var next = ((try? await nowPlaying.bridge.upNext()) ?? []).map(Result.library)
        // Music only tells scripts about its library. Anything else was started from its album.
        if next.isEmpty, let track, preferences.values.searchAppleMusic, nowPlaying.current?.isShuffling != true {
            next = ((try? await CatalogClient().rest(ofAlbumWith: track)) ?? []).map(Result.catalog)
        }
        guard !Task.isCancelled, nowPlaying.track?.id == track?.id else { return }
        queue = next
        queueMessage = queue.isEmpty ? "Nothing after this one." : nowPlaying.current?.isShuffling == true ? "Shuffle is on, so the order may differ." : nil
    }

    func playFromQueue(_ item: Result) {
        guard case .library(let song) = item else { open(item); return }
        run { await self.nowPlaying.bridge.play(song, inQueue: true); await self.loadQueue() }
    }

    // MARK: Covers

    func loadImage(for result: Result) {
        switch result {
        case .library(let item): loadImage(for: item)
        case .catalog(let hit): fetch(result.id) { if let url = hit.artworkURL { try? await DiskCache.fetch(url, ext: "jpg") } else { nil } }
        case .playlist: break
        }
    }

    func loadImage(for item: LibraryItem) {
        fetch("l" + item.id) {
            let file = DiskCache.file(for: URL(filePath: "/library/\(item.id)"), ext: "img")
            if FileManager.default.fileExists(atPath: file.path) { return file }
            guard let data = await self.nowPlaying.bridge.artwork(of: item), data.count > 100, (try? data.write(to: file)) != nil else { return nil }
            return file
        }
    }

    private func fetch(_ key: String, _ work: @escaping () async -> URL?) {
        guard images[key] == nil, requested.insert(key).inserted else { return }
        Task {
            guard let file = await work(), let image = await SharedImages.shared.image(file, covering: CGSize(width: 96, height: 96)) else { return }
            if images.count > 200 { images.removeAll(); requested.removeAll() }
            images[key] = NSImage(cgImage: image, size: .zero)
        }
    }

    #if DEBUG
    /// Stands in for a library while there is none to ask.
    func fillDemoQueue() {
        queueMessage = nil
        queue = [("Save Your Tears", "The Weeknd"), ("In Your Eyes", "The Weeknd"), ("Levitating", "Dua Lipa"), ("Go Easy", "Dua Lipa")]
            .map { .library(LibraryItem(id: $0.0, title: $0.0, artist: $0.1, album: "", duration: 200)) }
        for item in queue {
            fetch(item.id) {
                guard let url = (try? await CatalogClient().songs(matching: item.title + " " + item.detail))?.first?.artworkURL else { return nil }
                return try? await DiskCache.fetch(url, ext: "jpg")
            }
        }
    }
    #endif
}
