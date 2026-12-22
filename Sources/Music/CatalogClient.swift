import Foundation

/// Finds a song's music video, album page and full-size artwork with Apple's public
/// iTunes Search API. No account or key is needed.
struct CatalogClient {
    struct Song: Sendable {
        var artworkURL: URL?
        var albumPageURL: URL?
    }

    private struct Response: Decodable { var results: [Item] }
    private struct Item: Decodable {
        var trackName: String?
        var artistName: String?
        var trackTimeMillis: Double?
        var previewUrl: URL?
        var artworkUrl100: URL?
        var collectionViewUrl: URL?
    }

    /// Apple's muted-friendly 1080p clip of the music video.
    func musicVideo(for track: Track) async throws -> URL? {
        let region = Locale.current.region?.identifier ?? "US"
        for country in region == "US" ? ["US"] : [region, "US"] {
            let items = try await search(track, media: "musicVideo", country: country)
            let hits = items.filter { $0.previewUrl != nil && TrackMatch.matches(title: $0.trackName ?? "", artist: $0.artistName ?? "", track) }
            // Prefer the real video over a lyric video.
            if let url = (hits.first { !($0.trackName ?? "").lowercased().contains("lyric") } ?? hits.first)?.previewUrl { return url }
        }
        return nil
    }

    func song(for track: Track) async throws -> Song? {
        let items = try await search(track, media: "music", country: Locale.current.region?.identifier ?? "US")
            .filter { TrackMatch.matches(title: $0.trackName ?? "", artist: $0.artistName ?? "", track) }
        func distance(_ item: Item) -> Double { abs((item.trackTimeMillis ?? 0) / 1000 - track.duration) }
        guard let item = items.min(by: { distance($0) < distance($1) }) else { return nil }
        // The same address serves any size up to the original's; 3000 px covers a 6K display well.
        let art = item.artworkUrl100?.resized(3000)
        return Song(artworkURL: art, albumPageURL: item.collectionViewUrl)
    }

    struct Hit: Identifiable, Equatable, Sendable {
        var id: String { page.absoluteString }
        var title: String
        var artist: String
        var artworkURL: URL?
        var page: URL
    }

    /// Songs in the whole Apple Music catalogue.
    func songs(matching text: String, limit: Int = 12) async throws -> [Hit] {
        struct Reply: Decodable { struct Song: Decodable { var trackName: String?; var artistName: String?; var artworkUrl100: URL?; var trackViewUrl: URL? }; var results: [Song] }
        let reply = try await Web.json(Reply.self, "https://itunes.apple.com/search", [
            "term": text, "media": "music", "entity": "song", "limit": String(limit), "country": Locale.current.region?.identifier ?? "US",
        ])
        return reply.results.compactMap { song in
            guard let title = song.trackName, let page = song.trackViewUrl else { return nil }
            return Hit(title: title, artist: song.artistName ?? "", artworkURL: song.artworkUrl100?.resized(160), page: page)
        }
    }

    /// The songs after this one on its album, which is what plays next when it was started from there.
    func rest(ofAlbumWith track: Track) async throws -> [Hit] {
        struct Song: Decodable { var trackName: String?; var artistName: String?; var collectionName: String?; var collectionId: Int?; var artworkUrl100: URL?; var trackViewUrl: URL? }
        struct Reply: Decodable { var results: [Song] }
        let country = Locale.current.region?.identifier ?? "US"
        func isThis(_ song: Song) -> Bool { TrackMatch.matches(title: song.trackName ?? "", artist: song.artistName ?? "", track) }
        let found = try await Web.json(Reply.self, "https://itunes.apple.com/search", [
            "term": "\(track.artist) \(track.title) \(track.album)", "media": "music", "entity": "song", "limit": "20", "country": country,
        ]).results
        let album = TrackMatch.normalized(track.album)
        guard let id = found.first(where: { isThis($0) && TrackMatch.normalized($0.collectionName ?? "") == album })?.collectionId else { return [] }
        let songs = try await Web.json(Reply.self, "https://itunes.apple.com/lookup", ["id": String(id), "entity": "song", "limit": "200", "country": country]).results.filter { $0.trackName != nil }
        guard let index = songs.firstIndex(where: isThis) else { return [] }
        return songs[(index + 1)...].prefix(30).compactMap { song in
            guard let title = song.trackName, let page = song.trackViewUrl else { return nil }
            return Hit(title: title, artist: song.artistName ?? "", artworkURL: song.artworkUrl100?.resized(160), page: page)
        }
    }

    private func search(_ track: Track, media: String, country: String) async throws -> [Item] {
        let artist = track.artist.split(whereSeparator: { ",&;".contains($0) }).first.map(String.init) ?? track.artist
        let title = track.title.replacing(/\s*[\(\[].*?[\)\]]/, with: "")
        return try await Web.json(Response.self, "https://itunes.apple.com/search", [
            "term": "\(artist) \(title.isEmpty ? track.title : title)", "media": media, "limit": "15", "country": country,
        ]).results
    }
}

/// Full-length videos the user keeps in ~/Movies/Overture, named "Artist - Title".
enum LocalVideos {
    static func match(_ track: Track, in folder: URL = Folders.videos) -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.first { file in
            guard ["mp4", "mov", "m4v"].contains(file.pathExtension.lowercased()) else { return false }
            let name = file.deletingPathExtension().lastPathComponent
            guard let dash = name.range(of: " - ") else { return false }
            return TrackMatch.matches(title: String(name[dash.upperBound...]), artist: String(name[..<dash.lowerBound]), track)
        }
    }
}

extension URL {
    /// Apple's image servers make any size on request; the size is part of the address.
    func resized(_ side: Int) -> URL {
        URL(string: absoluteString.replacing(/\d+x\d+bb/, with: "\(side)x\(side)bb")) ?? self
    }
}
