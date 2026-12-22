import AVFoundation
import CoreGraphics

/// Finds black bars that are part of a video's picture, so it can be enlarged past them.
/// Most music videos are wider than the 16:9 file they come in.
enum Letterbox {
    struct Picture: Equatable, Sendable {
        var video: CGSize
        /// The part that isn't black, 0...1 from the top-left.
        var content: CGRect

        /// Where to place the whole video so that its content covers `bounds`.
        func frame(covering bounds: CGRect) -> CGRect {
            let scale = max(bounds.width / (video.width * content.width), bounds.height / (video.height * content.height))
            let size = CGSize(width: video.width * scale, height: video.height * scale)
            // Layers measure from the bottom-left.
            return CGRect(x: bounds.midX - content.midX * size.width, y: bounds.midY - (1 - content.midY) * size.height,
                          width: size.width, height: size.height)
        }
    }

    static func measure(_ url: URL) async -> Picture? {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration).seconds, duration > 0,
              let track = try? await asset.loadTracks(withMediaType: .video).first,
              let size = try? await track.load(.naturalSize), size.width > 0 else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 320, height: 320)
        generator.requestedTimeToleranceBefore = .positiveInfinity
        generator.requestedTimeToleranceAfter = .positiveInfinity
        let times = (1...12).map { CMTime(seconds: duration * Double($0) / 13, preferredTimescale: 600) }
        var frames: [CGRect] = []
        for await result in generator.images(for: times) {
            if let image = try? result.image, let content = content(of: image) { frames.append(content) }
        }
        let (x, y) = bars(in: frames)
        guard x > 0.015 || y > 0.015 else { return nil }
        // Shave a hair more, where bars blend into the picture.
        return Picture(video: size, content: CGRect(x: 0, y: 0, width: 1, height: 1).insetBy(dx: x > 0.015 ? x + 0.006 : 0, dy: y > 0.015 ? y + 0.006 : 0))
    }

    /// The deepest bars any shot has, since some videos change shape as they go. Real bars are
    /// the same on both sides, which tells them apart from a dark sky or floor.
    static func bars(in frames: [CGRect]) -> (x: CGFloat, y: CGFloat) {
        func deepest(_ pairs: [(CGFloat, CGFloat)]) -> CGFloat {
            pairs.filter { abs($0 - $1) < 0.013 && $0 < 0.17 }.map { min($0, $1) }.max() ?? 0
        }
        return (deepest(frames.map { ($0.minX, 1 - $0.maxX) }), deepest(frames.map { ($0.minY, 1 - $0.maxY) }))
    }

    static func content(of image: CGImage) -> CGRect? {
        let w = image.width, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        // A few stray bright pixels are compression noise, not picture.
        func isLit(_ count: Int, of length: Int) -> Bool { count > max(2, length / 50) }
        let rows = (0..<h).filter { y in isLit((0..<w).reduce(0) { $0 + (pixels[y * w + $1] > 22 ? 1 : 0) }, of: w) }
        let columns = (0..<w).filter { x in isLit((0..<h).reduce(0) { $0 + (pixels[$1 * w + x] > 22 ? 1 : 0) }, of: h) }
        guard let top = rows.first, let bottom = rows.last, let left = columns.first, let right = columns.last else { return nil }
        return CGRect(x: Double(left) / Double(w), y: Double(top) / Double(h), width: Double(right - left + 1) / Double(w), height: Double(bottom - top + 1) / Double(h))
    }
}
