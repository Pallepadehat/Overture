import AppKit
import Metal
import QuartzCore
import os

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
        var seed: Float
        var a, b, c, d: SIMD4<Float>
    }

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let library: MTLLibrary
    private struct Key: Hashable { var kind: SceneSpec.Kind; var format: MTLPixelFormat }
    /// Made the first time each is needed. Metal keeps what it compiled on disk, so later launches only load them.
    private let pipelines = OSAllocatedUnfairLock(initialState: [Key: MTLRenderPipelineState]())

    private init() {
        // Every Mac this app can be installed on has a Metal GPU and the bundled library.
        let device = MTLCreateSystemDefaultDevice()!
        self.device = device
        queue = device.makeCommandQueue()!
        library = device.makeDefaultLibrary()!
    }

    private func pipeline(_ kind: SceneSpec.Kind, _ format: MTLPixelFormat) -> MTLRenderPipelineState {
        let key = Key(kind: kind, format: format)
        if let made = pipelines.withLock({ $0[key] }) { return made }
        let constants = MTLFunctionConstantValues(), d = MTLRenderPipelineDescriptor()
        var value = kind.rawValue
        constants.setConstantValue(&value, type: .int, index: 0)
        d.vertexFunction = library.makeFunction(name: "sceneVertex")
        d.fragmentFunction = try! library.makeFunction(name: "sceneFragment", constantValues: constants)
        d.colorAttachments[0].pixelFormat = format
        let made = try! device.makeRenderPipelineState(descriptor: d)
        pipelines.withLock { $0[key] = made }
        return made
    }

    /// The moment stills and thumbnails show, and where every scene starts.
    static let stillTime: Float = 40

    /// Runs back and forth over two hours, because a Float would run out of precision on a Mac that is never restarted.
    @MainActor static var time: Float {
        let period = 7200.0
        let t = (SceneClock.elapsed + Double(stillTime)).truncatingRemainder(dividingBy: period * 2)
        return Float(t < period ? t : period * 2 - t)
    }

    private static func color(_ hex: UInt32, alpha: Float = 1) -> SIMD4<Float> {
        SIMD4(Float(hex >> 16 & 255), Float(hex >> 8 & 255), Float(hex & 255), 255 * alpha) / 255
    }

    private func encode(_ spec: SceneSpec, into texture: MTLTexture, time: Float, parallax: SIMD2<Float>) -> MTLCommandBuffer? {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        var u = Uniforms(size: SIMD2(Float(texture.width), Float(texture.height)), parallax: parallax, time: time, seed: spec.seed,
                         a: Self.color(spec.shadow), b: Self.color(spec.body),
                         c: Self.color(spec.light), d: Self.color(spec.accent, alpha: spec.iridescence))
        encoder.setRenderPipelineState(pipeline(spec.kind, texture.pixelFormat))
        encoder.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return buffer
    }

    @MainActor func draw(_ spec: SceneSpec, in layer: CAMetalLayer, parallax: SIMD2<Float>, time: Float? = nil) {
        guard let drawable = layer.nextDrawable(),
              let buffer = encode(spec, into: drawable.texture, time: time ?? Self.time, parallax: parallax) else { return }
        buffer.present(drawable)
        buffer.commit()
    }

    func image(_ spec: SceneSpec, width: Int, height: Int, time: Float = SceneRenderer.stillTime) -> CGImage? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: d),
              let buffer = encode(spec, into: texture, time: time, parallax: .zero) else { return nil }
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
