import AppKit
import AVFoundation
import CoreImage
import QuartzCore

/// One kind of picture, filling a screen.
@MainActor
class Surface: NSView {
    var onReady: (() -> Void)?
    var isSpatial: Bool { false }
    /// Whether it may use power to move right now.
    var isActive = false
    /// The display it's for, when it's drawn in the macOS wallpaper rather than a window.
    var detachedScreen: NSScreen?
    var screen: NSScreen? { window?.screen ?? detachedScreen ?? .main }
    var scale: CGFloat { window?.backingScaleFactor ?? screen?.backingScaleFactor ?? 2 }
    var pixels: CGSize { CGSize(width: bounds.width * scale, height: bounds.height * scale) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        autoresizingMask = [.width, .height]
    }
    required init?(coder: NSCoder) { fatalError() }

    func begin() {}
    func end() {}
    /// AppKit only lays out views in a window.
    func arrange() { if window == nil { layout() } else { needsLayout = true } }
    func setParallax(_ offset: SIMD2<Float>) {}
    /// The parallax has come to rest.
    func settle() {}

    static func still(_ layer: CALayer = CALayer()) -> CALayer {
        layer.contentsGravity = .resizeAspectFill
        layer.actions = ["contents": NSNull(), "position": NSNull(), "bounds": NSNull(), "transform": NSNull()]
        layer.masksToBounds = true
        return layer
    }
}

/// Decoded once, at the screen's own resolution. After that it costs nothing.
final class ImageSurface: Surface {
    private let url: URL
    private let softened: Bool
    private var loadedFor = CGSize.zero
    private var task: Task<Void, Never>?

    init(url: URL, softened: Bool = false) {
        self.url = url
        self.softened = softened
        super.init(frame: .zero)
        layer = Self.still()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func begin() { load() }
    override func end() { task?.cancel() }
    override func layout() { super.layout(); if loadedFor != .zero { load() } }

    private func load() {
        let size = pixels
        guard size.width > 0, size != loadedFor else { return }
        loadedFor = size
        task?.cancel()
        task = Task { [url, softened] in
            let image = softened
                ? await Task.detached(priority: .userInitiated) { Self.soften(url, size: size) }.value
                : await SharedImages.shared.image(url, covering: size)
            guard !Task.isCancelled else { return }
            layer?.contents = image
            onReady?()
            onReady = nil
        }
    }

    /// Album art is square and small next to a display, so enlarge it once with a light blur
    /// instead of paying for a blur on every frame.
    private nonisolated static func soften(_ url: URL, size: CGSize) -> CGImage? {
        let work = CGSize(width: size.width / 2, height: size.height / 2)
        guard let source = ImageLoader.load(url, covering: work) else { return nil }
        var image = CIImage(cgImage: source)
        let fill = max(work.width / image.extent.width, work.height / image.extent.height) * 1.02
        image = image.samplingLinear().transformed(by: .init(scaleX: fill, y: fill))
        let frame = CGRect(x: image.extent.midX - work.width / 2, y: image.extent.midY - work.height / 2, width: work.width, height: work.height).integral
        let soft = image.clampedToExtent().applyingGaussianBlur(sigma: work.width * 0.0045)
            .applyingFilter("CIColorControls", parameters: ["inputSaturation": 1.06, "inputBrightness": -0.05])
            .applyingFilter("CIExposureAdjust", parameters: ["inputEV": -0.55])
            .cropped(to: frame)
        return CIContext(options: [.cacheIntermediates: false]).createCGImage(soft, from: frame, format: .RGBA8, colorSpace: source.colorSpace ?? SceneRenderer.colorSpace)
    }
}

/// Background and subject on separate layers that shift against each other.
final class SpatialSurface: Surface {
    private let backgroundURL: URL, subjectURL: URL
    private let back = Surface.still(), front = Surface.still()
    private var loadedFor = CGSize.zero
    private var task: Task<Void, Never>?
    override var isSpatial: Bool { true }

    init(background: URL, subject: URL) {
        backgroundURL = background
        subjectURL = subject
        super.init(frame: .zero)
        layer?.masksToBounds = true
        layer?.addSublayer(back)
        layer?.addSublayer(front)
        setParallax(.zero)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func begin() { load() }
    override func end() { task?.cancel() }
    override func layout() {
        super.layout()
        for layer in [back, front] {
            layer.bounds = bounds
            layer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        }
        if loadedFor != .zero { load() }
    }

    private func load() {
        let size = pixels
        guard size.width > 0, size != loadedFor else { return }
        loadedFor = size
        arrange()
        task?.cancel()
        task = Task { [backgroundURL, subjectURL] in
            async let b = SharedImages.shared.image(backgroundURL, covering: size)
            async let f = SharedImages.shared.image(subjectURL, covering: size)
            let (backImage, frontImage) = await (b, f)
            guard !Task.isCancelled else { return }
            back.contents = backImage
            front.contents = frontImage
            onReady?()
            onReady = nil
        }
    }

    static func transforms(_ p: SIMD2<Float>, width: CGFloat) -> (back: CGAffineTransform, front: CGAffineTransform) {
        let x = CGFloat(p.x) * width, y = CGFloat(p.y) * width
        return (CGAffineTransform(translationX: x * 0.004, y: y * 0.004).scaledBy(x: 1.03, y: 1.03),
                CGAffineTransform(translationX: -x * 0.010, y: -y * 0.010).scaledBy(x: 1.04, y: 1.04))
    }

    override func setParallax(_ offset: SIMD2<Float>) {
        let t = Self.transforms(offset, width: bounds.width)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        back.setAffineTransform(t.back)
        front.setAffineTransform(t.front)
        CATransaction.commit()
    }
}

/// Just the subject, for placing in front of the Lock Screen clock.
final class SubjectView: NSView {
    private let front = Surface.still()

    /// Reports how much of `clock` the subject would hide, 0...1.
    init(url: URL, size: CGSize, clock: CGRect, onMeasure: @escaping (Double) -> Void) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.addSublayer(front)
        autoresizingMask = [.width, .height]
        Task {
            let image = await SharedImages.shared.image(url, covering: size)
            front.contents = image
            if let image { onMeasure(await Task.detached { Self.coverage(of: image, over: clock, in: size) }.value) }
        }
    }

    /// The share of `area` (0...1, from the top-left) that is opaque once `image` fills `screen`.
    nonisolated static func coverage(of image: CGImage, over area: CGRect, in screen: CGSize) -> Double {
        let w = 160, h = max(1, Int(160 * screen.height / screen.width))
        var alpha = [UInt8](repeating: 0, count: w * h)
        alpha.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return }
            let scale = max(Double(w) / Double(image.width), Double(h) / Double(image.height))
            let iw = Double(image.width) * scale, ih = Double(image.height) * scale
            context.draw(image, in: CGRect(x: (Double(w) - iw) / 2, y: (Double(h) - ih) / 2, width: iw, height: ih))
        }
        var hidden = 0, total = 0
        for y in Int(area.minY * Double(h))..<min(h, Int((area.maxY * Double(h)).rounded(.up))) {
            for x in max(0, Int(area.minX * Double(w)))..<min(w, Int((area.maxX * Double(w)).rounded(.up))) {
                total += 1
                if alpha[y * w + x] > 127 { hidden += 1 }
            }
        }
        return total == 0 ? 0 : Double(hidden) / Double(total)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        front.bounds = bounds
        front.position = CGPoint(x: bounds.midX, y: bounds.midY)
        setParallax(.zero)
    }
    func setParallax(_ offset: SIMD2<Float>) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        front.setAffineTransform(SpatialSurface.transforms(offset, width: bounds.width).front)
        CATransaction.commit()
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Decoded by the media engine and handed straight to the display; the CPU stays idle.
final class VideoSurface: Surface {
    private let url: URL
    private let clock: PlaybackClock?
    private let player: AVQueuePlayer
    private var looper: AVPlayerLooper?
    private var ready: NSKeyValueObservation?
    private var ended: NSObjectProtocol?
    private let video: AVPlayerLayer
    private let shade = CALayer()
    private let isSong: Bool
    private var picture: Letterbox.Picture?
    private var measuring: Task<Void, Never>?

    /// With a clock the video follows the song; without one it loops.
    init(url: URL, following clock: PlaybackClock? = nil, isSong: Bool = false) {
        self.url = url
        self.isSong = isSong
        self.clock = clock
        player = AVQueuePlayer()
        player.isMuted = true
        // Muted wallpaper must not keep the display awake.
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.allowsExternalPlayback = false
        video = AVPlayerLayer(player: player)
        super.init(frame: .zero)
        video.videoGravity = .resizeAspectFill
        video.actions = ["bounds": NSNull(), "position": NSNull()]
        layer?.masksToBounds = true
        layer?.addSublayer(video)
        if isSong {
            shade.backgroundColor = CGColor(gray: 0, alpha: 0.34)
            shade.actions = ["bounds": NSNull(), "position": NSNull()]
            layer?.addSublayer(shade)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isActive: Bool { didSet { isActive ? player.play() : player.pause() } }

    override func begin() {
        let item = AVPlayerItem(url: url)
        if clock != nil {
            player.insert(item, after: nil)
            player.actionAtItemEnd = .pause
        } else if url.pathExtension == "m3u8" {
            // AVPlayerLooper does not support streams.
            player.insert(item, after: nil)
            player.actionAtItemEnd = .none
            ended = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [player] _ in
                player.seek(to: .zero)
            }
        } else {
            looper = AVPlayerLooper(player: player, templateItem: item)
        }
        if let clock { follow(clock) }
        measuring = Task { [weak self, url, isSong] in
            // Measured before the first frame shows, so the picture never jumps.
            let picture = isSong && url.isFileURL ? await Letterbox.measure(url) : nil
            guard let self, !Task.isCancelled else { return }
            self.picture = picture
            self.arrange()
            self.ready = self.video.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
                guard layer.isReadyForDisplay else { return }
                Task { @MainActor in self?.onReady?(); self?.onReady = nil }
            }
        }
    }

    override func layout() {
        super.layout()
        shade.frame = bounds
        video.frame = picture?.frame(covering: bounds) ?? bounds
    }

    override func end() {
        measuring?.cancel()
        player.pause()
        looper?.disableLooping()
        player.removeAllItems()
        if let ended { NotificationCenter.default.removeObserver(ended) }
    }

    func follow(_ clock: PlaybackClock) {
        guard self.clock != nil else { return }
        let target = clock.position(at: .now)
        if abs(player.currentTime().seconds - target) > 0.4 {
            player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
        isActive && clock.isPlaying ? player.play() : player.pause()
    }
}

/// Drawn by the GPU. Paused, it holds one frame at full resolution.
final class SceneSurface: Surface {
    private let spec: SceneSpec
    private let metal = CAMetalLayer()
    private var link: CADisplayLink?
    private var offset = SIMD2<Float>.zero
    private var drawnSize = CGSize.zero
    private var lastDraw = 0.0
    private var isMoving = false
    private var isCounted = false
    private var hasBegun = false
    /// In the library: keeps its own time from the moment the thumbnail shows, so it starts to
    /// move from exactly that picture and never disturbs the desktop's clock.
    var isPreview = false
    private var previewTime = 0.0
    var smooth = false { didSet { if smooth != oldValue { restart() } } }
    override var isSpatial: Bool { true }

    /// Moving scenes are drawn a little smaller and scaled up, which can't be seen in motion and
    /// leaves the GPU room for everything else. At rest they get every pixel.
    private static func livePixels(_ all: CGFloat) -> CGFloat { min(max(4_200_000, all * 0.45), 8_300_000) }

    init(spec: SceneSpec) {
        self.spec = spec
        super.init(frame: .zero)
        metal.device = SceneRenderer.shared.device
        metal.pixelFormat = SceneRenderer.format
        metal.colorspace = SceneRenderer.colorSpace
        metal.maximumDrawableCount = 3
        metal.isOpaque = true
        metal.contentsGravity = .resize
        metal.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull()]
        layer = metal
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isActive: Bool { didSet { if isActive != oldValue { restart() } } }

    override func begin() {
        hasBegun = true
        draw()
        restart()
        onReady?()
        onReady = nil
    }

    override func end() { link?.invalidate(); link = nil; count(false) }
    private func count(_ running: Bool) {
        guard running != isCounted else { return }
        isCounted = running
        SceneClock.running += running ? 1 : -1
    }
    override func layout() { super.layout(); if hasBegun, link == nil, bounds.size != drawnSize { draw() } }

    private func restart() {
        link?.invalidate()
        link = nil
        count(isActive && !isPreview)
        guard isActive, let screen else { draw(); return }
        // From the screen rather than the view: a view's link stops above the lock screen.
        let link = screen.displayLink(target: self, selector: #selector(tick))
        let rate: Float = smooth ? 60 : 30
        link.preferredFrameRateRange = CAFrameRateRange(minimum: rate / 2, maximum: rate, preferred: rate)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// While the parallax moves, it sets the pace.
    @objc private func tick() { if !isMoving { draw() } }

    private func draw() {
        var size = pixels
        guard size.width > 0 else { return }
        if isActive || isMoving {
            let all = size.width * size.height, shrink = min(1, sqrt(Self.livePixels(all) / all))
            size = CGSize(width: (size.width * shrink).rounded(), height: (size.height * shrink).rounded())
        }
        if metal.drawableSize != size { metal.drawableSize = size }
        drawnSize = bounds.size
        let now = CACurrentMediaTime()
        if isActive { previewTime += min(now - lastDraw, 0.1) }
        lastDraw = now
        SceneRenderer.shared.draw(spec, in: metal, parallax: offset, time: isPreview ? SceneRenderer.stillTime + Float(previewTime) : nil)
    }

    override func setParallax(_ offset: SIMD2<Float>) {
        self.offset = offset
        // Not on screen yet.
        guard drawnSize != .zero else { return }
        isMoving = true
        // 60 a second is plenty, also on displays that refresh twice as often.
        if CACurrentMediaTime() - lastDraw > 1.0 / 75 { draw() }
    }

    override func settle() {
        guard isMoving else { return }
        isMoving = false
        draw()
    }
}

/// Shows one backdrop at a time and fades between them.
@MainActor
class BackdropView: NSView {
    private(set) var backdrop: Backdrop?
    private var surface: Surface?
    private var retiring: [Surface] = []
    /// Lets the Lock Screen move its own copy of the subject in step.
    var onParallax: ((SIMD2<Float>) -> Void)?
    var fade: TimeInterval = 0.9
    /// Set when the view isn't in a window but in the macOS wallpaper. AppKit then leaves its
    /// layers alone, so they are attached, laid out and faded here.
    var detachedScreen: NSScreen? {
        didSet {
            surface?.detachedScreen = detachedScreen
            // While empty, the still beneath shows through.
            layer?.backgroundColor = detachedScreen == nil ? .black : .clear
        }
    }

    func arrangeDetached() {
        guard window == nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for view in retiring + [surface].compactMap(\.self) { view.frame = bounds; view.layer?.frame = bounds; view.layout() }
        CATransaction.commit()
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = .black
        autoresizingMask = [.width, .height]
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Part of a window rather than a whole display. Set before showing anything.
    var isPreview = false
    var isActive = false { didSet { surface?.isActive = isActive } }
    var smooth = false { didSet { (surface as? SceneSurface)?.smooth = smooth } }
    var isSpatial = true { didSet { updateParallax() } }
    /// Not visible at all: stop following the pointer too.
    var isSuspended = false { didSet { updateParallax() } }

    private func updateParallax() {
        if isSpatial, !isSuspended, surface?.isSpatial == true { Parallax.shared.add(self) } else { Parallax.shared.remove(self) }
    }

    private(set) var parallax = SIMD2<Float>.zero
    var displayedOn: NSScreen? { window?.screen ?? detachedScreen }

    func setParallax(_ offset: SIMD2<Float>) {
        parallax = offset
        surface?.setParallax(offset)
        onParallax?(offset)
    }
    func settle() { surface?.settle() }

    func follow(_ clock: PlaybackClock) { (surface as? VideoSurface)?.follow(clock) }

    func show(_ next: Backdrop, clock: PlaybackClock = .stopped) {
        guard next != backdrop else { return }
        backdrop = next
        let view: Surface = switch next {
        case .scene(let spec): SceneSurface(spec: spec)
        case .image(let url): ImageSurface(url: url)
        case .artwork(let url): ImageSurface(url: url, softened: true)
        case .spatial(let back, let subject): SpatialSurface(background: back, subject: subject)
        case .video(let url): VideoSurface(url: url)
        case .songVideo(let url, let follows): VideoSurface(url: url, following: follows ? clock : nil, isSong: true)
        }
        let old = surface
        surface = view
        view.detachedScreen = detachedScreen
        view.frame = bounds
        view.alphaValue = old == nil ? 1 : 0
        addSubview(view)
        if detachedScreen != nil, let shown = view.layer {
            shown.opacity = 0
            if shown.superlayer !== layer { layer?.addSublayer(shown) }
            arrangeDetached()
        }
        (view as? SceneSurface)?.smooth = smooth
        (view as? SceneSurface)?.isPreview = isPreview
        view.onReady = { [weak self, weak view] in
            guard let self, let view, view === self.surface else { return }
            // In the wallpaper there is always a still to fade from.
            guard old != nil || self.detachedScreen != nil else { return }
            self.crossfade(to: view)
        }
        if let old { retiring.append(old) }
        view.setParallax(parallax)
        view.settle()
        view.begin()
        view.isActive = isActive
        updateParallax()
    }

    private func crossfade(to new: Surface) {
        if detachedScreen != nil, let shown = new.layer {
            let animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = 0
            animation.duration = fade
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            CATransaction.setCompletionBlock { [weak self] in MainActor.assumeIsolated { self?.retire() } }
            shown.opacity = 1
            shown.add(animation, forKey: "fade")
            CATransaction.commit()
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = fade
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            new.animator().alphaValue = 1
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.retire() }
        }
    }

    /// Anything older than the surface that just arrived is hidden behind it now.
    private func retire() {
        for view in retiring where view !== surface { discard(view) }
        retiring.removeAll()
    }

    private func discard(_ view: Surface) {
        view.end()
        view.removeFromSuperview()
        if detachedScreen != nil { view.layer?.removeFromSuperlayer() }
    }

    func clear() {
        Parallax.shared.remove(self)
        for view in retiring + [surface].compactMap(\.self) { discard(view) }
        retiring = []
        surface = nil
        backdrop = nil
    }
}
