import AppKit

enum ArtworkTint {
    /// Averages the cover with vivid, bright pixels counting most, then lightens the result
    /// until it reads as tinted glass. Grey covers stay neutral.
    static func color(of image: CGImage) -> NSColor? {
        strongest(of: image).map { NSColor(hue: $0.hueComponent, saturation: min($0.saturationComponent * 0.55, 0.48), brightness: 0.96, alpha: 1) }
    }

    /// The cover's colour at full strength, for light rather than glass.
    static func glow(of image: CGImage) -> NSColor? {
        strongest(of: image).map { NSColor(hue: $0.hueComponent, saturation: min($0.saturationComponent * 1.05, 0.82), brightness: 0.98, alpha: 1) }
    }

    private static func strongest(of image: CGImage) -> NSColor? {
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        var sum = SIMD3<Double>.zero, weight = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let c = SIMD3(Double(pixels[i]), Double(pixels[i + 1]), Double(pixels[i + 2])) / 255
            let w = pow(c.max() - c.min(), 1.5) * c.max() + 0.001
            sum += c * w
            weight += w
        }
        let c = sum / weight
        return NSColor(srgbRed: c.x, green: c.y, blue: c.z, alpha: 1)
    }
}
