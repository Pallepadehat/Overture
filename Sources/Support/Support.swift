import AppKit
import ImageIO
import UniformTypeIdentifiers
import os

let log = Logger(subsystem: "dev.patrickjak.overture", category: "app")

enum Folders {
    static let support = make(.applicationSupportDirectory)
    static let library = make(.applicationSupportDirectory, "Library")
    static let stills = make(.applicationSupportDirectory, "Stills")
    static let cache = make(.cachesDirectory)
    /// Drop "Artist - Title.mp4" here to use a full-length video of your own.
    static let videos = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Movies/Overture")

    private static func make(_ base: FileManager.SearchPathDirectory, _ sub: String = "") -> URL {
        let url = FileManager.default.urls(for: base, in: .userDomainMask)[0]
            .appending(path: "Overture").appending(path: sub)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
    }

    /// Stable across reboots and re-plugging, unlike `displayID`.
    var uuid: String {
        guard let id = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else { return "\(displayID)" }
        return CFUUIDCreateString(nil, id) as String
    }

    var pixelSize: CGSize {
        CGSize(width: frame.width * backingScaleFactor, height: frame.height * backingScaleFactor)
    }
}

enum ImageLoader {
    static func pixelSize(of url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Double,
              let h = info[kCGImagePropertyPixelHeight] as? Double else { return nil }
        let turned = (info[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        return turned ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
    }

    /// Decodes only as many pixels as are needed to cover `target`, so a 6K file on
    /// a small display costs a small display's worth of memory.
    static func load(_ url: URL, covering target: CGSize) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let size = pixelSize(of: url),
              size.width > 0, size.height > 0 else { return nil }
        let scale = min(1, max(target.width / size.width, target.height / size.height))
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: ceil(max(size.width, size.height) * scale),
        ] as CFDictionary)
    }

    @discardableResult
    static func write(_ image: CGImage, to url: URL, type: UTType = .heic, quality: Double = 0.92) -> Bool {
        guard let out = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(out)
    }
}

/// Hands every window that shows the same picture the same decoded copy. Holds on to nothing:
/// once the last window lets go, the memory is returned.
actor SharedImages {
    static let shared = SharedImages()
    private let decoded = NSMapTable<NSString, CGImage>.strongToWeakObjects()
    private var loading: [NSString: Task<CGImage?, Never>] = [:]

    func image(_ url: URL, covering size: CGSize) async -> CGImage? {
        let key = "\(url.path)|\(Int(size.width))x\(Int(size.height))" as NSString
        if let image = decoded.object(forKey: key) { return image }
        if let task = loading[key] { return await task.value }
        let task = Task.detached(priority: .userInitiated) { ImageLoader.load(url, covering: size) }
        loading[key] = task
        let image = await task.value
        loading[key] = nil
        if let image { decoded.setObject(image, forKey: key) }
        return image
    }
}

/// Files fetched from the network, trimmed oldest-first once past the limit.
enum DiskCache {
    static let limit = 1_000_000_000

    static func file(for remote: URL, ext: String) -> URL {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in remote.absoluteString.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return Folders.cache.appending(path: String(hash, radix: 16) + "." + ext)
    }

    static func fetch(_ remote: URL, ext: String) async throws -> URL {
        let local = file(for: remote, ext: ext)
        let fm = FileManager.default
        if fm.fileExists(atPath: local.path) {
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: local.path)
            return local
        }
        let (temp, response) = try await Web.session.download(from: remote)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        try? fm.removeItem(at: local)
        try fm.moveItem(at: temp, to: local)
        trim(keeping: local)
        return local
    }

    static func trim(keeping: URL? = nil) {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: Folders.cache, includingPropertiesForKeys: Array(keys))) ?? []
        let entries = files.compactMap { url -> (URL, Date, Int)? in
            guard let v = try? url.resourceValues(forKeys: keys), let size = v.fileSize else { return nil }
            return (url, v.contentModificationDate ?? .distantPast, size)
        }
        var total = entries.reduce(0) { $0 + $1.2 }
        for (url, _, size) in entries.sorted(by: { $0.1 < $1.1 }) where total > limit {
            if url.lastPathComponent == keeping?.lastPathComponent { continue }
            try? FileManager.default.removeItem(at: url)
            total -= size
        }
    }
}

enum Web {
    static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.httpAdditionalHeaders = ["User-Agent": "Overture/0.1 (macOS)"]
        return URLSession(configuration: config)
    }()

    static func json<T: Decodable>(_ type: T.Type, _ base: String, _ query: [String: String]) async throws -> T {
        var parts = URLComponents(string: base)!
        parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        // URLComponents leaves "+" alone, but servers read it as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        let (data, response) = try await session.data(from: parts.url!)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
