// Adapted from Phosphene (https://github.com/kageroumado/phosphene), MIT License. See THIRD_PARTY_NOTICES.md.
import CoreGraphics
import Foundation
import IOSurface

private struct WallpaperError: LocalizedError { let errorDescription: String? }

/// Answers macOS. Its request types are private Swift structs, so they are read by property name.
final class WallpaperHandler: NSObject, WallpaperExtensionXPCProtocol {
    typealias Reply = (Error?) -> Void
    typealias ValueReply = (Any?, Error?) -> Void

    // MARK: Showing

    func acquire(withId id: Any?, request: Any?, reply: @escaping ValueReply) {
        Surfaces.queue.async {
            let destination = request.flatMap { Self.find("destination", in: $0) }
            let display = destination.flatMap { Self.find("directDisplayID", in: $0) } as? UInt32 ?? 0
            let size = destination.flatMap { Self.find("size", in: $0) } as? CGSize ?? CGSize(width: 1920, height: 1080)
            let scale = destination.flatMap { Self.find("scaleFactor", in: $0) } as? CGFloat ?? 2
            let surface = Self.uuid(in: id) ?? UUID(uuidString: String(format: "00000000-0000-0000-0000-%012x", display))!
            if let context = Surfaces.shared.acquire(surface, display: display, size: size, scale: scale), let answer = Self.wrap(context: context) {
                reply(answer, nil)
            } else {
                reply(nil, WallpaperError(errorDescription: "Couldn't create a layer to show"))
            }
        }
    }

    func update(withId id: Any?, request: Any?, reply: @escaping Reply) { reply(nil) }

    func invalidate(withId id: Any?, reply: @escaping Reply) {
        Surfaces.queue.async {
            if let surface = Self.uuid(in: id) { Surfaces.shared.release(surface) }
            reply(nil)
        }
    }

    func snapshot(withId id: Any?, reply: @escaping ValueReply) {
        let still = LiveWallpaper.load().displays.values.lazy.compactMap(\.still).first
        reply(still.flatMap { Still.load($0) }.flatMap(Self.wrap(image:)), nil)
    }

    // MARK: System Settings

    func provideSettingsViewModels(withContentTypes types: Any?, reply: @escaping ValueReply) { reply(SettingsModels.make(), nil) }
    func addChoiceRequest(withChoiceRequest request: Any?, onBehalfOfProcess process: Any?, reply: @escaping ValueReply) { reply(nil, nil) }
    func removeChoiceRequest(withChoiceRequest request: Any?, reply: @escaping Reply) { reply(nil) }
    func selectedChoicesDidChange(for id: Any?, reply: @escaping Reply) { reply(nil) }
    func invokeContextMenuAction(withMenuItemID item: Any?, groupItemID group: Any?, reply: @escaping Reply) { reply(nil) }

    // MARK: Nothing to download, move or shuffle

    func isChoiceDownloaded(with id: Any?, reply: @escaping (NSNumber?, Error?) -> Void) { reply(true, nil) }
    func download(withChoiceID id: Any?, reply: @escaping Reply) -> Any? { reply(nil); return nil }
    func pauseDownload(for id: Any?, reply: @escaping Reply) { reply(nil) }
    func cancelDownload(for id: Any?, reply: @escaping Reply) { reply(nil) }
    func resumeDownload(for id: Any?, reply: @escaping Reply) { reply(nil) }
    func removeDownload(for id: Any?, reply: @escaping Reply) { reply(nil) }
    func migrateSelectedChoice(for id: Any?, reply: @escaping ValueReply) { reply(nil, nil) }
    func migrate(from: Any?, to: Any?, reply: @escaping Reply) { reply(nil) }
    func skipShuffledContent(withId id: Any?, reply: @escaping Reply) { reply(nil) }
    func canSkipShuffledContent(withId id: Any?, reply: @escaping (Bool, Error?) -> Void) { reply(false, nil) }
    func handleDebugRequest(for request: Any?, reply: @escaping ValueReply) { reply(nil, nil) }
    func handleNotification(withNamed name: Any?, reply: @escaping Reply) { reply(nil) }

    // MARK: Reading and making macOS's own types

    static func find(_ name: String, in value: Any, depth: Int = 0) -> Any? {
        guard depth < 6 else { return nil }
        for child in Mirror(reflecting: value).children {
            if child.label == name { return child.value }
            if let found = find(name, in: child.value, depth: depth + 1) { return found }
        }
        return nil
    }

    private static func uuid(in value: Any?, depth: Int = 0) -> UUID? {
        guard let value, depth < 8 else { return nil }
        if let id = value as? UUID { return id }
        for child in Mirror(reflecting: value).children {
            if let found = uuid(in: child.value, depth: depth + 1) { return found }
        }
        return nil
    }

    /// Both replies hold a single value with no public way to set it. The size check means a
    /// changed layout in a later macOS fails here rather than writing over something else.
    private static func fill<T>(_ name: String, _ variable: String, with value: T) -> AnyObject? {
        guard let type = objc_getClass(name) as? AnyClass, let object = class_createInstance(type, 0) as AnyObject? else { return nil }
        let offset = class_getInstanceVariable(type, variable).map(ivar_getOffset) ?? 8
        guard offset >= 8, offset + MemoryLayout<T>.size <= class_getInstanceSize(type) else {
            log.error("\(name) has changed")
            return nil
        }
        Unmanaged.passUnretained(object).toOpaque().advanced(by: offset).storeBytes(of: value, as: T.self)
        return object
    }

    private static func wrap(context: UInt32) -> AnyObject? { fill("WallpaperRemoteContextXPC", "box", with: context) }

    private static func wrap(image: CGImage) -> AnyObject? {
        guard let surface = IOSurface(properties: [.width: image.width, .height: image.height, .bytesPerElement: 4, .pixelFormat: 0x4247_5241]) else { return nil }
        surface.lock(options: [], seed: nil)
        defer { surface.unlock(options: [], seed: nil) }
        guard let canvas = CGContext(data: surface.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: surface.bytesPerRow,
                                     space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let owned = Unmanaged.passRetained(surface)
        guard let answer = fill("WallpaperSnapshotXPC", "rawValue", with: UnsafeRawPointer(owned.toOpaque())) else { owned.release(); return nil }
        return answer
    }
}
