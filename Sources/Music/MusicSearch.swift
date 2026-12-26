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
    /// The one just added to the queue.
    private(set) var added: String?

    private(set) var queue: [Result] = []
    private(set) var queueMessage: String?
    private(set) var images: [String: NSImage] = [:]

    @ObservationIgnored private let nowPlaying: NowPlaying
    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var planned: [Result] = []
    /// The song `planned` comes after.
    @ObservationIgnored private var plannedFor: String?
    @ObservationIgnored private var requested: Set<String> = []

    init(nowPlaying: NowPlaying, preferences: Preferences) {
        self.nowPlaying = nowPlaying
        self.preferences = preferences
    }

    private var canUseLibrary: Bool { Player.music.isRunning && nowPlaying.access == .granted }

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
        case .catalog(let hit): play(hit)
        }
    }

    /// Starts a song from the store. What follows it on its album, or `rest`, plays after.
    private func play(_ hit: CatalogClient.Hit, then rest: [CatalogClient.Hit]? = nil) {
        guard starting == nil else { return }
        starting = "c" + hit.id
        problem = nil
        Task {
            defer { starting = nil }
            let songs = [hit] + (rest ?? [])
            guard await CatalogPlayer.play(songs.map(\.song)) == .done, await hasStarted(hit) else {
                problem = "Music couldn’t play this one. Check that you’re signed in to Apple Music there."
                return
            }
            plan(songs.map(Result.catalog))
            // Looked up afterwards, so the song itself never waits for it.
            if rest == nil, let more = try? await CatalogClient().rest(after: hit), !more.isEmpty, isPlaying(hit),
               await CatalogPlayer.playNext(more.map(\.song)) == .done { plan((songs + more).map(Result.catalog)) }
        }
    }

    private func isPlaying(_ hit: CatalogClient.Hit) -> Bool { nowPlaying.track.map { matches(.catalog(hit), $0) } ?? false }

    private func hasStarted(_ hit: CatalogClient.Hit) async -> Bool {
        for _ in 0..<40 {
            nowPlaying.refresh()
            try? await Task.sleep(for: .milliseconds(200))
            if isPlaying(hit) { return true }
        }
        // Without permission to ask Music there is no telling, so take its word for it.
        return nowPlaying.access != .granted
    }

    /// Puts a song after the one playing now.
    func playNext(_ result: Result) {
        guard nowPlaying.track?.player == .music else { open(result); return }
        problem = nil
        Task {
            var hit: CatalogClient.Hit?
            switch result {
            case .catalog(let found): hit = found
            case .library(let item):
                // Only songs from the store can be added, so find this one there.
                let wanted = Track(id: item.id, title: item.title, artist: item.artist, album: item.album, duration: item.duration, player: .music)
                hit = (try? await CatalogClient().songs(matching: "\(item.title) \(item.artist)"))?.first { TrackMatch.matches(title: $0.title, artist: $0.artist, wanted) }
            case .playlist: return
            }
            guard let hit, await CatalogPlayer.playNext([hit.song]) == .done else {
                problem = "Couldn’t add “\(result.title)” to the queue."
                return
            }
            var next = queue
            next.removeAll { $0.id == "c" + hit.id }
            next.insert(.catalog(hit), at: 0)
            planned = next
            plannedFor = nowPlaying.track?.id
            queue = next
            queueMessage = nil
            added = result.id
            try? await Task.sleep(for: .seconds(1.6))
            if added == result.id { added = nil }
        }
    }

    // MARK: What was asked for

    private func plan(_ songs: [Result]) {
        planned = songs
        plannedFor = nil
        Task { await loadQueue() }
    }

    private func matches(_ result: Result, _ track: Track) -> Bool {
        if case .catalog(let hit) = result, let song = track.store?.song, hit.song == song { return true }
        return TrackMatch.matches(title: result.title, artist: result.detail, track)
    }

    /// Music doesn't share its queue, but what was put there from here is known.
    private func plannedQueue(after track: Track) -> [Result]? {
        if plannedFor == track.id { return planned }
        guard let index = planned.firstIndex(where: { matches($0, track) }) else { return nil }
        planned = Array(planned[(index + 1)...])
        plannedFor = track.id
        return planned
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
            queueMessage = nowPlaying.track == nil ? "Nothing is playing." : "This app doesn’t share its queue."
            return
        }
        let track = nowPlaying.track
        if nowPlaying.current?.isShuffling != true, let track, let next = plannedQueue(after: track), !next.isEmpty {
            queue = next
            queueMessage = nil
            return
        }
        if let station = track?.store?.station {
            queue = []
            queueMessage = "\(station) picks what comes next."
            return
        }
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
        if case .catalog(let hit) = item {
            let after = queue.firstIndex(of: item).map { queue[($0 + 1)...] } ?? []
            play(hit, then: after.compactMap { if case .catalog(let next) = $0 { next } else { nil } })
            return
        }
        guard case .library(let song) = item else { return }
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
