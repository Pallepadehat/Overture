import Foundation

/// Finds an album's animated cover: the looping video Apple Music plays in place of the artwork.
///
/// There's no public API for these, so this reads the album's page on music.apple.com, which
/// embeds the cover's HLS stream, then picks its sharpest version. If Apple changes the page, it
/// simply finds nothing.
struct AnimatedCoverClient {
    /// The cover's video, square if there is one, otherwise portrait, at its best quality.
    ///
    /// Usually a plain MP4 file, which can be downloaded whole (to make a system wallpaper from);
    /// otherwise an HLS stream.
    func coverVideo(onAlbumPage pageURL: URL) async throws -> URL? {
        var request = URLRequest(url: pageURL)
        // The page only includes the video for browsers.
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            throw URLError(.badServerResponse)
        }
        let page = String(decoding: data, as: UTF8.self)

        // Landscape screens crop the square cover least.
        guard let stream = Self.video(named: "motionDetailSquare", in: page) ?? Self.video(named: "motionDetailTall", in: page) else {
            return nil
        }
        guard let variant = try? await sharpestVariant(of: stream) else { return stream }
        return (try? await singleFile(of: variant)) ?? variant
    }

    /// The one file behind a media playlist, when — as for animated covers — every segment is a
    /// byte range of the same MP4.
    private func singleFile(of playlist: URL) async throws -> URL? {
        let (data, _) = try await URLSession.shared.data(from: playlist)
        let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)

        var files = Set<String>()
        for line in lines {
            if let map = line.firstMatch(of: /#EXT-X-MAP:URI="([^"]+)"/) {
                files.insert(String(map.1))
            } else if !line.hasPrefix("#"), !line.isEmpty {
                files.insert(String(line))
            }
        }
        guard files.count == 1, let file = files.first, file.hasSuffix(".mp4") else { return nil }
        return URL(string: file, relativeTo: playlist)?.absoluteURL
    }

    /// The highest-resolution SDR variant listed in an HLS master playlist.
    ///
    /// Given the master playlist, AVPlayer starts at the lowest quality and only works its way up
    /// over many seconds — too blurry for a full-screen wallpaper — so we pick the variant ourselves.
    /// Of the variants at the top resolution, the leanest is plenty for a muted loop.
    private func sharpestVariant(of master: URL) async throws -> URL? {
        let (data, _) = try await URLSession.shared.data(from: master)
        let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)

        var variants: [(pixels: Int, bandwidth: Int, url: URL)] = []
        for (index, line) in lines.enumerated() where line.hasPrefix("#EXT-X-STREAM-INF:") {
            guard index + 1 < lines.count, !lines[index + 1].hasPrefix("#"),
                  let url = URL(string: lines[index + 1], relativeTo: master)?.absoluteURL,
                  let resolution = line.firstMatch(of: /RESOLUTION=(\d+)x(\d+)/),
                  let width = Int(resolution.1), let height = Int(resolution.2),
                  let bandwidth = line.firstMatch(of: /[^-]BANDWIDTH=(\d+)/).flatMap({ Int($0.1) })
            else { continue }
            // HDR variants look washed out once composited.
            if let range = line.firstMatch(of: /VIDEO-RANGE=(\w+)/), range.1 != "SDR" { continue }
            variants.append((width * height, bandwidth, url))
        }

        return variants.max { lhs, rhs in
            lhs.pixels != rhs.pixels ? lhs.pixels < rhs.pixels : lhs.bandwidth > rhs.bandwidth
        }?.url
    }

    /// The stream in `"<name>":{"previewFrame":{…},"video":"https://….m3u8"}`.
    private static func video(named name: String, in page: String) -> URL? {
        guard let start = page.range(of: "\"\(name)\":") else { return nil }
        let rest = page[start.upperBound...].prefix(4000)
        guard let match = rest.firstMatch(of: /"video":"(https:[^"]+?\.m3u8)"/) else { return nil }
        return URL(string: String(match.1))
    }
}
