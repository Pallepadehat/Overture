import AppKit
import AVFoundation
import Observation
import UniformTypeIdentifiers

/// What a screen shows.
enum Backdrop: Equatable {
    case scene(SceneSpec)
    case image(URL)
    case spatial(background: URL, subject: URL)
    case video(URL)
    /// Album art, enlarged and softened to fill the screen.
    case artwork(URL)
    /// A song's video or animated cover, dimmed so text over it stays readable. Loops, or
    /// follows the song when it is the whole video.
    case songVideo(URL, follows: Bool)
}

struct Wallpaper: Identifiable, Equatable {
    enum Source: Equatable {
        case scene(SceneSpec)
        case file(ImportedFile)
    }

    var source: Source

    var id: String { switch source { case .scene(let s): s.id; case .file(let f): f.id } }
    var name: String { switch source { case .scene(let s): s.name; case .file(let f): f.name } }

    var backdrop: Backdrop {
        switch source {
        case .scene(let spec): .scene(spec)
        case .file(let file):
            if file.isVideo { .video(file.url) }
            else if file.hasDepth { .spatial(background: file.backgroundURL, subject: file.subjectURL) }
            else { .image(file.url) }
        }
    }

    var isScene: Bool { if case .scene = source { true } else { false } }

    var searchText: String {
        switch source {
        case .scene(let s): "\(s.name) \(s.kind.collection.title) \(s.kind.keywords) live".lowercased()
        case .file(let f): "\(f.name) yours \(f.isVideo ? "video live" : "photo") \(f.hasDepth ? "spatial" : "")".lowercased()
        }
    }

    var detail: String {
        switch source {
        case .scene: "Live · Spatial"
        case .file(let f):
            ([f.isVideo ? "Live" : nil, f.hasDepth ? "Spatial" : nil, f.resolution] as [String?]).compactMap { $0 }.joined(separator: " · ")
        }
    }
}

struct ImportedFile: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var filename: String
    var isVideo: Bool
    var hasDepth = false
    var width = 0
    var height = 0

    var url: URL { Folders.library.appending(path: filename) }
    var backgroundURL: URL { Folders.library.appending(path: id + "-back.heic") }
    var subjectURL: URL { Folders.library.appending(path: id + "-subject.heic") }

    var resolution: String {
        switch max(width, height) {
        case 7600...: "8K"
        case 5900...: "6K"
        case 5000...: "5K"
        case 3800...: "4K"
        default: "\(width) × \(height)"
        }
    }
}

@MainActor @Observable
final class WallpaperLibrary {
    private(set) var imported: [ImportedFile] = []
    /// Files being copied and analysed.
    private(set) var importing = 0
    private(set) var failure: String?

    /// Bounded, so browsing everything doesn't keep everything.
    @ObservationIgnored private let thumbnails: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 60_000_000
        return cache
    }()
    static let scenes = SceneSpec.all.map { Wallpaper(source: .scene($0)) }
    private static let scenesByID = Dictionary(uniqueKeysWithValues: scenes.map { ($0.id, $0) })
    private static let index = Folders.support.appending(path: "library.json")

    var all: [Wallpaper] {
        yours + Self.scenes
    }
    var yours: [Wallpaper] { imported.map { Wallpaper(source: .file($0)) } }

    /// Wallpapers whose name, shelf or subject has every word of `text`.
    func matching(_ text: String) -> [Wallpaper] {
        let words = text.lowercased().split(separator: " ")
        return all.filter { wallpaper in words.allSatisfy { wallpaper.searchText.contains($0) } }
    }

    init() {
        if let data = try? Data(contentsOf: Self.index), let files = try? JSONDecoder().decode([ImportedFile].self, from: data) {
            imported = files.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        }
    }

    /// Falls back to the first scene, so a deleted wallpaper never leaves a black screen.
    func wallpaper(_ id: String) -> Wallpaper { find(id) ?? Wallpaper(source: .scene(SceneSpec.standard)) }
    func find(_ id: String) -> Wallpaper? { Self.scenesByID[id] ?? imported.first { $0.id == id }.map { Wallpaper(source: .file($0)) } }

    private func save() {
        do { try JSONEncoder().encode(imported).write(to: Self.index, options: .atomic) } catch { log.error("Saving library: \(error)") }
    }

    /// Returns the id of the last wallpaper added.
    @discardableResult
    func add(_ urls: [URL]) async -> String? {
        failure = nil
        importing += urls.count
        var last: String?
        for url in urls {
            if let file = await Self.copy(url) {
                imported.insert(file, at: 0)
                last = file.id
                save()
            } else {
                failure = "\(url.lastPathComponent) isn’t an image or video Overture can open."
            }
            importing -= 1
        }
        return last
    }

    func remove(_ file: ImportedFile) {
        imported.removeAll { $0.id == file.id }
        thumbnails.removeObject(forKey: file.id as NSString)
        save()
        for url in [file.url, file.backgroundURL, file.subjectURL, Self.thumbnailURL(file)] { try? FileManager.default.removeItem(at: url) }
    }

    private nonisolated static func copy(_ url: URL) async -> ImportedFile? {
        await Task.detached(priority: .userInitiated) { () -> ImportedFile? in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let type = UTType(filenameExtension: url.pathExtension) else { return nil }
            let id = UUID().uuidString
            var file = ImportedFile(id: id, name: url.deletingPathExtension().lastPathComponent,
                                    filename: id + "." + url.pathExtension.lowercased(), isVideo: type.conforms(to: .movie))
            if file.isVideo {
                let asset = AVURLAsset(url: url)
                guard let track = try? await asset.loadTracks(withMediaType: .video).first,
                      let (size, turn) = try? await track.load(.naturalSize, .preferredTransform) else { return nil }
                let shown = size.applying(turn)
                file.width = Int(abs(shown.width)); file.height = Int(abs(shown.height))
            } else {
                guard type.conforms(to: .image), let size = ImageLoader.pixelSize(of: url) else { return nil }
                file.width = Int(size.width); file.height = Int(size.height)
            }
            guard (try? FileManager.default.copyItem(at: url, to: file.url)) != nil else { return nil }
            if !file.isVideo {
                file.hasDepth = SpatialProcessor.split(file.url, background: file.backgroundURL, subject: file.subjectURL)
            }
            return file
        }.value
    }

    func thumbnail(_ wallpaper: Wallpaper) async -> NSImage? {
        if let cached = cachedThumbnail(wallpaper) { return cached }
        let size = CGSize(width: 520, height: 325)
        let image: CGImage? = await Task.detached(priority: .userInitiated) {
            switch wallpaper.source {
            case .scene(let spec): return SceneRenderer.shared.image(spec, width: Int(size.width), height: Int(size.height))
            case .file(let file):
                // An 8K photo takes a while to decode, so its small copy is kept.
                let kept = Self.thumbnailURL(file)
                if let image = ImageLoader.load(kept, covering: size) { return image }
                let image = file.isVideo ? await Self.frame(of: file.url, covering: size) : ImageLoader.load(file.url, covering: size)
                if let image { ImageLoader.write(image, to: kept, quality: 0.85) }
                return image
            }
        }.value
        guard let image else { return nil }
        let result = NSImage(cgImage: image, size: .zero)
        thumbnails.setObject(result, forKey: wallpaper.id as NSString, cost: image.bytesPerRow * image.height)
        return result
    }

    func cachedThumbnail(_ wallpaper: Wallpaper) -> NSImage? { thumbnails.object(forKey: wallpaper.id as NSString) }
    /// Nothing is showing them any more.
    func releaseThumbnails() { thumbnails.removeAllObjects() }

    private nonisolated static func thumbnailURL(_ file: ImportedFile) -> URL { Folders.library.appending(path: file.id + "-small.heic") }

    nonisolated static func frame(of url: URL, covering size: CGSize) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: size.width * 1.8, height: 0)
        return try? await generator.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image
    }

    /// A full-resolution still, for the system wallpaper and for exporting.
    nonisolated static func still(_ wallpaper: Wallpaper, size: CGSize) async -> CGImage? {
        switch wallpaper.source {
        case .scene(let spec): SceneRenderer.shared.image(spec, width: Int(size.width), height: Int(size.height))
        case .file(let file) where file.isVideo: await frame(of: file.url, covering: size)
        case .file(let file): ImageLoader.load(file.url, covering: size)
        }
    }
}
