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
        let art = item.artworkUrl100.flatMap { URL(string: $0.absoluteString.replacingOccurrences(of: "100x100bb", with: "3000x3000bb")) }
        return Song(artworkURL: art, albumPageURL: item.collectionViewUrl)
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
