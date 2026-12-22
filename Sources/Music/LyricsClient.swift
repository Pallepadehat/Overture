import Foundation

/// Time-synced lyrics from LRCLIB (https://lrclib.net), a free, open lyrics database.
///
/// Same lookup as WatchMyMusic: the exact match first, then a looser search. On top of
/// that it prefers whichever entry has real word timings.
struct LyricsClient {
    struct Record: Decodable {
        var trackName: String?
        var artistName: String?
        var duration: Double?
        var instrumental: Bool?
        var hasWordSync: Bool?
        var syncedLyrics: String?
        var lyricsfile: String?

        var lyrics: Lyrics? {
            if hasWordSync == true, let file = lyricsfile, let parsed = LyricsFile.parse(file) { return parsed }
            return syncedLyrics.flatMap(LRCParser.parse)
        }
    }

    private static let base = "https://lrclib.net/api/"

    func lyrics(for track: Track) async throws -> Lyrics? {
        let query = ["track_name": track.title, "artist_name": track.artist]
        var details = ["album_name": track.album]
        if track.duration > 0 { details["duration"] = String(Int(track.duration.rounded())) }
        let precise = query.merging(details) { $1 }
        async let search = Web.json([Record].self, Self.base + "search", query)
        // A miss answers 404, which is not a failure worth reporting.
        async let exact = try? Web.json(Record.self, Self.base + "get", precise)

        let best = await exact
        if best?.hasWordSync == true, let lyrics = best?.lyrics { return lyrics }
        let found: [Record]
        do { found = try await search } catch { if let lyrics = best?.lyrics { return lyrics }; throw error }
        return Self.pick(from: found, for: track, exact: best)?.lyrics
    }

    static func pick(from records: [Record], for track: Track, exact: Record?) -> Record? {
        let close = records.filter { record in
            guard record.syncedLyrics != nil || record.hasWordSync == true else { return false }
            guard TrackMatch.matches(title: record.trackName ?? "", artist: record.artistName ?? "", track) else { return false }
            // A different length is a different cut, and its timings would drift.
            return track.duration <= 0 || abs((record.duration ?? 0) - track.duration) <= 3
        }
        func distance(_ r: Record) -> Double { abs((r.duration ?? 0) - track.duration) }
        if let words = close.filter({ $0.hasWordSync == true }).min(by: { distance($0) < distance($1) }) { return words }
        if exact?.syncedLyrics != nil { return exact }
        return close.min { distance($0) < distance($1) }
    }
}
