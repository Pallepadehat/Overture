import AppKit
import Metal
import QuartzCore
import SwiftUI

/// One clock for everything that moves with the sound. It stops when nothing does.
@MainActor
private final class SoundTicker: NSObject {
    static let shared = SoundTicker()
    private var views: [ObjectIdentifier: SoundView] = [:]
    private var link: CADisplayLink?
    private var screen: NSScreen?

    func add(_ view: SoundView) {
        views[ObjectIdentifier(view)] = view
        guard link == nil || screen.map({ !NSScreen.screens.contains($0) }) == true, let screen = view.window?.screen ?? NSScreen.main else { return }
        link?.invalidate()
        let link = screen.displayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 40, preferred: 30)
        link.add(to: .main, forMode: .common)
        self.link = link
        self.screen = screen
    }

    func remove(_ view: SoundView) {
        views[ObjectIdentifier(view)] = nil
        if views.isEmpty { link?.invalidate(); link = nil; screen = nil }
    }

    @objc private func tick() {
        let sound = SoundLevels.shared.read(isPlaying: true), silence = SoundLevels.Bands(repeating: 0)
        // Drawn together, so the window server is asked once however many there are.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for view in views.values where !view.follow(view.isPlaying ? sound : silence) { remove(view) }
        CATransaction.commit()
    }
}

/// Moves while music plays, and not at all otherwise.
@MainActor
class SoundView: NSView {
    private var levels = SoundLevels.Bands(repeating: 0)
    var isPlaying = false { didSet { if isPlaying != oldValue, window != nil { SoundTicker.shared.add(self) } } }
    /// How quickly the picture follows a louder and a quieter sound.
    var attack: Float { 0.55 }
    var release: Float { 0.16 }

    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { SoundTicker.shared.remove(self) } else { SoundTicker.shared.add(self) }
    }
    override func layout() { super.layout(); render(levels) }

    /// False once it has come to rest.
    fileprivate func follow(_ target: SoundLevels.Bands) -> Bool {
        guard let window else { return false }
        // Windows above the lock screen are never reported as visible.
        guard window.occlusionState.contains(.visible) || window.level.rawValue > 1_000_000 else { return true }
        var moved: Float = 0
        for i in 0..<SoundLevels.count {
            let delta = target[i] - levels[i]
            levels[i] += delta * (delta > 0 ? attack : release)
            moved = max(moved, abs(delta))
        }
        render(levels)
        return isPlaying || moved >= 0.004
    }

    func render(_ levels: SoundLevels.Bands) {}
}

private final class WaveformNSView: SoundView {
    private static let order = [3, 1, 0, 2, 4]
    private let bars = order.map { _ in CALayer() }
    private var drawn: (size: CGSize, heights: [CGFloat]) = (.zero, [])
    var color = NSColor.white { didSet { if color != oldValue { bars.forEach { $0.backgroundColor = color.cgColor } } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        for bar in bars {
            bar.actions = ["bounds": NSNull(), "position": NSNull(), "backgroundColor": NSNull(), "cornerRadius": NSNull()]
            bar.backgroundColor = color.cgColor
            layer?.addSublayer(bar)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func render(_ levels: SoundLevels.Bands) {
        let step = bounds.width / CGFloat(bars.count), width = step * 0.52
        // Half a point is one pixel. A change smaller than that can't be seen.
        let heights = Self.order.map { max(width, (bounds.height * (0.16 + 0.84 * CGFloat(levels[$0])) * 2).rounded() / 2) }
        guard drawn.size != bounds.size || drawn.heights != heights else { return }
        drawn = (bounds.size, heights)
        for (bar, (i, height)) in zip(bars, heights.enumerated()) {
            bar.bounds = CGRect(x: 0, y: 0, width: width, height: height)
            bar.position = CGPoint(x: step * (CGFloat(i) + 0.5), y: bounds.midY)
            bar.cornerRadius = width / 2
        }
    }
}

/// Bars that move with the sound, and settle into dots when it stops.
struct Waveform: NSViewRepresentable {
    var isPlaying: Bool
    var color: NSColor = .white

    func makeNSView(context: Context) -> SoundView { WaveformNSView(frame: .zero) }
    func updateNSView(_ view: SoundView, context: Context) {
        (view as? WaveformNSView)?.color = color
        view.isPlaying = isPlaying
    }
}

private final class GlowRenderer {
    static let shared = GlowRenderer()
    struct Uniforms { var size: SIMD2<Float>; var time: Float; var strength: Float; var color: SIMD4<Float>; var low: SIMD4<Float>; var high: SIMD4<Float> }
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState

    private init() {
        let device = SceneRenderer.shared.device
        self.device = device
        queue = device.makeCommandQueue()!
        let library = device.makeDefaultLibrary()!, d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "sceneVertex")
        d.fragmentFunction = library.makeFunction(name: "glowFragment")
        d.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline = try! device.makeRenderPipelineState(descriptor: d)
    }

    func draw(in layer: CAMetalLayer, _ uniforms: Uniforms) {
        guard let drawable = layer.nextDrawable(), let buffer = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        var u = uniforms
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }
}

private final class GlowNSView: SoundView {
    private let metal = CAMetalLayer()
    var color = SIMD4<Float>(1, 1, 1, 1)
    var strength: Float = 0.8
    override var attack: Float { 0.32 }
    override var release: Float { 0.09 }

    override init(frame: NSRect) {
        super.init(frame: frame)
        metal.device = GlowRenderer.shared.device
        metal.pixelFormat = .bgra8Unorm
        metal.isOpaque = false
        metal.maximumDrawableCount = 2
        metal.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull()]
        layer = metal
    }
    required init?(coder: NSCoder) { fatalError() }

    override func render(_ levels: SoundLevels.Bands) {
        // It is all soft light, so half the pixels look the same for a quarter of the work.
        let size = CGSize(width: ceil(bounds.width), height: ceil(bounds.height))
        guard size.width > 1, size.height > 1 else { return }
        if metal.drawableSize != size { metal.drawableSize = size }
        GlowRenderer.shared.draw(in: metal, .init(
            size: SIMD2(Float(size.width), Float(size.height)), time: Float(CACurrentMediaTime().truncatingRemainder(dividingBy: 1000)), strength: strength, color: color,
            low: SIMD4(levels[0], levels[1], levels[2], levels[3]), high: SIMD4(levels[4], levels[5], 0, 0)))
    }
}

/// Light in the cover's colour that rises from below with the music.
struct SoundGlow: View {
    var scale = 1.0
    @Environment(AppModel.self) private var model

    var body: some View {
        let v = model.preferences.values
        if v.glow, model.nowPlaying.track != nil {
            Represented(isPlaying: model.nowPlaying.isPlaying, color: model.nowPlaying.glowColor ?? .white, strength: v.glowStrength * scale)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private struct Represented: NSViewRepresentable {
        var isPlaying: Bool
        var color: NSColor
        var strength: Double
        func makeNSView(context: Context) -> SoundView { GlowNSView(frame: .zero) }
        func updateNSView(_ view: SoundView, context: Context) {
            guard let view = view as? GlowNSView else { return }
            let c = color.usingColorSpace(.sRGB) ?? .white
            view.color = SIMD4(Float(c.redComponent), Float(c.greenComponent), Float(c.blueComponent), 1)
            view.strength = Float(strength)
            view.isPlaying = isPlaying
            view.needsLayout = true
        }
    }
}
