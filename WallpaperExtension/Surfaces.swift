// Adapted from Phosphene (https://github.com/kageroumado/phosphene), MIT License. See THIRD_PARTY_NOTICES.md.
import ImageIO
import QuartzCore

/// One place macOS shows the wallpaper: a space, the lock screen, or the picture in System Settings.
final class HostedSurface {
    let context: CAContext
    let display: UInt32
    private let root = CALayer(), host = CALayerHost()
    private var shown: LiveWallpaper.Display?

    init?(display: UInt32, size: CGSize, scale: CGFloat) {
        let options: [String: Any] = display == 0 ? [:] : ["displayId": display]
        guard let context = CAContext.remoteContext(withOptions: options) as? CAContext, context.contextId != 0 else { return nil }
        self.context = context
        self.display = display
        root.backgroundColor = CGColor(gray: 0, alpha: 1)
        root.contentsGravity = .resizeAspectFill
        root.masksToBounds = true
        root.addSublayer(host)
        resize(size, scale: scale)
        context.layer = root
    }

    func resize(_ size: CGSize, scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.frame = CGRect(origin: .zero, size: size)
        root.contentsScale = scale
        fit()
        CATransaction.commit()
    }

    /// The live layer is as large as the display. Anywhere smaller, it's scaled to fit.
    private func fit() {
        let screen = display == 0 ? .zero : CGDisplayBounds(display).size
        let size = screen.width > 0 ? screen : root.bounds.size
        host.bounds = CGRect(origin: .zero, size: size)
        host.position = CGPoint(x: root.bounds.midX, y: root.bounds.midY)
        let scale = max(root.bounds.width / size.width, root.bounds.height / size.height)
        host.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
    }

    func show(_ live: LiveWallpaper) {
        let next = live.displays[String(display)] ?? live.displays.first?.value
        guard next != shown else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let still = next?.still, still != shown?.still, let image = Still.load(still) { root.contents = image }
        host.contextId = next?.context ?? 0
        CATransaction.commit()
        shown = next
    }

    /// Letting go isn't enough: macOS keeps the layers alive until the context is invalidated.
    func end() { context.invalidate() }
}

enum Still {
    static func load(_ name: String, side: Int? = nil) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(LiveWallpaper.folder.appending(path: name) as CFURL, nil) else { return nil }
        guard let side else { return CGImageSourceCreateImageAtIndex(source, 0, nil) }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side,
        ] as CFDictionary)
    }
}

/// Every surface, touched only on `queue`: macOS talks over several connections at once.
final class Surfaces {
    static let queue = DispatchQueue(label: "dev.patrickjak.overture.wallpaper")
    static let shared = Surfaces()
    private var surfaces: [UUID: HostedSurface] = [:]
    private var endings: [UUID: DispatchWorkItem] = [:]

    func acquire(_ id: UUID, display: UInt32, size: CGSize, scale: CGFloat) -> UInt32? {
        endings.removeValue(forKey: id)?.cancel()
        if let surface = surfaces[id], surface.display == display {
            surface.resize(size, scale: scale)
            surface.show(.load())
            CATransaction.flush()
            return surface.context.contextId
        }
        surfaces[id]?.end()
        guard let surface = HostedSurface(display: display, size: size, scale: scale) else { return nil }
        surface.show(.load())
        CATransaction.flush()
        surfaces[id] = surface
        log.info("Showing on display \(display), \(size.width)x\(size.height)")
        return surface.context.contextId
    }

    /// macOS often lets go of a surface and asks for it again a moment later, as when a display wakes.
    func release(_ id: UUID) {
        endings[id]?.cancel()
        let ending = DispatchWorkItem { [self] in
            surfaces.removeValue(forKey: id)?.end()
            endings[id] = nil
        }
        endings[id] = ending
        Self.queue.asyncAfter(deadline: .now() + 15, execute: ending)
    }

    func reload() {
        let live = LiveWallpaper.load()
        surfaces.values.forEach { $0.show(live) }
        CATransaction.flush()
    }
}
