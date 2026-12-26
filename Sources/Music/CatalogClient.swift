import Foundation

/// Finds a song's music video, album page and full-size artwork with Apple's public
/// iTunes Search API. No account or key is needed.
struct CatalogClient {
    private static var region: String { Locale.current.region?.identifier ?? "US" }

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
        // Knowing which song it is beats looking for one like it.
        if let id = track.store?.song ?? track.store?.album {
            for country in [Self.region, "US"] {
                let items = (try? await Web.json(Response.self, "https://itunes.apple.com/lookup", ["id": String(id), "country": country]).results) ?? []
                if let art = items.first?.artworkUrl100 { return Song(artworkURL: art.resized(3000), albumPageURL: track.store?.albumPage ?? items.first?.collectionViewUrl) }
            }
        }
        func distance(_ item: Item) -> Double { abs((item.trackTimeMillis ?? 0) / 1000 - track.duration) }
        var found: Item?
        // Some songs are only sold in some countries.
        for country in Self.region == "US" ? ["US"] : [Self.region, "US"] where found == nil {
            found = try await search(track, media: "music", country: country)
                .filter { TrackMatch.matches(title: $0.trackName ?? "", artist: $0.artistName ?? "", track) }
                .min { distance($0) < distance($1) }
        }
        guard let item = found else { return nil }
        // The same address serves any size up to the original's; 3000 px covers a 6K display well.
        let art = item.artworkUrl100?.resized(3000)
        return Song(artworkURL: art, albumPageURL: item.collectionViewUrl)
    }

    struct Hit: Identifiable, Equatable, Sendable {
        var id: String { page.absoluteString }
        var song: Int
        var album: Int?
        var title: String
        var artist: String
        var artworkURL: URL?
        var page: URL
    }

    /// Songs in the whole Apple Music catalogue.
    func songs(matching text: String, limit: Int = 12) async throws -> [Hit] {
        let reply = try await Web.json(Listing.self, "https://itunes.apple.com/search", [
            "term": text, "media": "music", "entity": "song", "limit": String(limit), "country": Locale.current.region?.identifier ?? "US",
        ])
        return reply.results.compactMap(\.hit)
    }

    private struct Listing: Decodable {
        struct Song: Decodable {
            var trackId: Int?, trackName: String?, artistName: String?, collectionName: String?, collectionId: Int?, artworkUrl100: URL?, trackViewUrl: URL?
            var hit: Hit? {
                guard let trackId, let trackName, let trackViewUrl else { return nil }
                return Hit(song: trackId, album: collectionId, title: trackName, artist: artistName ?? "", artworkURL: artworkUrl100?.resized(160), page: trackViewUrl)
            }
        }
        var results: [Song]
    }

    /// What follows a song on its album.
    func rest(after hit: Hit) async throws -> [Hit] {
        guard let album = hit.album else { return [] }
        let songs = try await songs(onAlbum: album)
        guard let index = songs.firstIndex(where: { $0.song == hit.song }) else { return [] }
        return Array(songs[(index + 1)...].prefix(30))
    }

    private func songs(onAlbum id: Int) async throws -> [Hit] {
        try await Web.json(Listing.self, "https://itunes.apple.com/lookup", ["id": String(id), "entity": "song", "limit": "200", "country": Self.region]).results.compactMap(\.hit)
    }

    /// The songs after this one on its album, which is what plays next when it was started from there.
    func rest(ofAlbumWith track: Track) async throws -> [Hit] {
        func isThis(_ hit: Hit) -> Bool { hit.song == track.store?.song || TrackMatch.matches(title: hit.title, artist: hit.artist, track) }
        var album = track.store?.album
        if album == nil {
            let found = try await Web.json(Listing.self, "https://itunes.apple.com/search", [
                "term": "\(track.artist) \(track.title) \(track.album)", "media": "music", "entity": "song", "limit": "20", "country": Self.region,
            ]).results
            let name = TrackMatch.normalized(track.album)
            album = found.first { $0.hit.map(isThis) == true && TrackMatch.normalized($0.collectionName ?? "") == name }?.collectionId
        }
        guard let id = album else { return [] }
        let songs = try await songs(onAlbum: id)
        guard let index = songs.firstIndex(where: isThis) else { return [] }
        return Array(songs[(index + 1)...].prefix(30))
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
        URL(string: absoluteString.replacing(/\d+x\d+(bb|cc|sr)/) { "\(side)x\(side)\($0.output.1)" }) ?? self
    }
}
