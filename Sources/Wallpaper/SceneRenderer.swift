import AppKit
import Metal
import QuartzCore

/// A wallpaper drawn by the GPU at whatever resolution the display has.
struct SceneSpec: Equatable, Hashable {
    enum Kind: Int32 { case fins, silk, dunes, fluted }
    var id: String
    var name: String
    var kind: Kind
    var shadow: UInt32
    var body: UInt32
    var light: UInt32
    var accent: UInt32
    var iridescence: Float = 1

    static let all: [SceneSpec] = [
        .init(id: "fins.steel", name: "Steel", kind: .fins, shadow: 0x03080F, body: 0x34618A, light: 0xBFD6E6, accent: 0xEAF6FF),
        .init(id: "silk.oil", name: "Oil", kind: .silk, shadow: 0x040405, body: 0x4A4C52, light: 0xF1F2F6, accent: 0xFFFFFF),
        .init(id: "dunes.dusk", name: "Dusk", kind: .dunes, shadow: 0x2A1526, body: 0xB0604A, light: 0xF2B58A, accent: 0xFFD9A0),
        .init(id: "fluted.lagoon", name: "Lagoon", kind: .fluted, shadow: 0x041418, body: 0x0E6E78, light: 0xE9A26B, accent: 0xF3EBD6),
        .init(id: "fins.ember", name: "Ember", kind: .fins, shadow: 0x120302, body: 0xA32E12, light: 0xFFB37A, accent: 0xFFE9D2),
        .init(id: "silk.moss", name: "Moss", kind: .silk, shadow: 0x050905, body: 0x4B6B3C, light: 0xE6EFC2, accent: 0xD8E8A0, iridescence: 0.35),
        .init(id: "dunes.moon", name: "Moonrise", kind: .dunes, shadow: 0x05070F, body: 0x33435F, light: 0x7E8FA8, accent: 0xDCE6F2),
        .init(id: "fluted.signal", name: "Signal", kind: .fluted, shadow: 0x0B0A10, body: 0xD8331F, light: 0x20356E, accent: 0xFFC08A),
        .init(id: "fins.graphite", name: "Graphite", kind: .fins, shadow: 0x050505, body: 0x3F4042, light: 0xC9C8C4, accent: 0xFFFFFF),
        .init(id: "silk.garnet", name: "Garnet", kind: .silk, shadow: 0x0A0204, body: 0x7C1A2C, light: 0xFFC9B8, accent: 0xFFB0A0, iridescence: 0.3),
    ]
}

/// Shared by every display so scenes move together. Stops while none of them move, so a scene
/// carries on from where it was.
@MainActor
enum SceneClock {
    private static var total = 0.0
    private static var started = 0.0
    static var running = 0 {
        didSet {
            if oldValue == 0, running > 0 { started = CACurrentMediaTime() }
            if oldValue > 0, running == 0 { total += CACurrentMediaTime() - started }
        }
    }
    static var elapsed: Double { total + (running > 0 ? CACurrentMediaTime() - started : 0) }
}

final class SceneRenderer {
    static let shared = SceneRenderer()
    static let format = MTLPixelFormat.bgr10a2Unorm
    static let colorSpace = CGColorSpace(name: CGColorSpace.displayP3)!

    private struct Uniforms {
        var size: SIMD2<Float>
        var parallax: SIMD2<Float>
        var time: Float
        var scene: Int32
        var a, b, c, d: SIMD4<Float>
    }

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let live: MTLRenderPipelineState
    private let still: MTLRenderPipelineState

    private init() {
        // Every Mac this app can be installed on has a Metal GPU and the bundled library.
        let device = MTLCreateSystemDefaultDevice()!
        self.device = device
        queue = device.makeCommandQueue()!
        let library = device.makeDefaultLibrary()!
        func pipeline(_ format: MTLPixelFormat) -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: "sceneVertex")
            d.fragmentFunction = library.makeFunction(name: "sceneFragment")
            d.colorAttachments[0].pixelFormat = format
            return try! device.makeRenderPipelineState(descriptor: d)
        }
        live = pipeline(Self.format)
        still = pipeline(.bgra8Unorm)
    }

    /// Runs back and forth over two
    /// hours, because a Float would run out of precision on a Mac that is never restarted.
    @MainActor static var time: Float {
        let period = 7200.0
        let t = (SceneClock.elapsed + 40).truncatingRemainder(dividingBy: period * 2)
        return Float(t < period ? t : period * 2 - t)
    }

    private static func color(_ hex: UInt32, alpha: Float = 1) -> SIMD4<Float> {
        SIMD4(Float(hex >> 16 & 255), Float(hex >> 8 & 255), Float(hex & 255), 255 * alpha) / 255
    }

    private func encode(_ spec: SceneSpec, into texture: MTLTexture, time: Float, parallax: SIMD2<Float>,
                        pipeline: MTLRenderPipelineState) -> MTLCommandBuffer? {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        var u = Uniforms(size: SIMD2(Float(texture.width), Float(texture.height)), parallax: parallax, time: time,
                         scene: spec.kind.rawValue, a: Self.color(spec.shadow), b: Self.color(spec.body),
                         c: Self.color(spec.light), d: Self.color(spec.accent, alpha: spec.iridescence))
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return buffer
    }

    @MainActor func draw(_ spec: SceneSpec, in layer: CAMetalLayer, parallax: SIMD2<Float>) {
        guard let drawable = layer.nextDrawable(),
              let buffer = encode(spec, into: drawable.texture, time: Self.time, parallax: parallax, pipeline: live) else { return }
        buffer.present(drawable)
        buffer.commit()
    }

    func image(_ spec: SceneSpec, width: Int, height: Int, time: Float = 40) -> CGImage? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: d),
              let buffer = encode(spec, into: texture, time: time, parallax: .zero, pipeline: still) else { return nil }
        buffer.commit()
        buffer.waitUntilCompleted()
        let row = width * 4
        var bytes = Data(count: row * height)
        bytes.withUnsafeMutableBytes {
            texture.getBytes($0.baseAddress!, bytesPerRow: row, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
        guard let provider = CGDataProvider(data: bytes as CFData) else { return nil }
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row,
                       space: Self.colorSpace, bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
