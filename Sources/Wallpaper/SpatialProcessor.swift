import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Splits a photo into its subject and what is behind it, on device.
///
/// The two layers move by different amounts, which is what makes the picture feel deep,
/// and the subject can stand in front of the Lock Screen clock.
enum SpatialProcessor {
    static func split(_ url: URL, background: URL, subject: URL) -> Bool {
        guard let source = ImageLoader.load(url, covering: CGSize(width: 6016, height: 3384)) else { return false }
        let handler = VNImageRequestHandler(cgImage: source)
        let request = VNGenerateForegroundInstanceMaskRequest()
        do {
            try handler.perform([request])
            guard let found = request.results?.first, !found.allInstances.isEmpty else { return false }
            let mask = CIImage(cvPixelBuffer: try found.generateScaledMaskForImage(forInstances: found.allInstances, from: handler))
            let image = CIImage(cgImage: source)

            let coverage = average(mask)
            // Next to nothing, or nearly everything: neither has any depth to show.
            guard coverage > 0.01, coverage < 0.75 else { return false }

            let context = CIContext(options: [.cacheIntermediates: false])
            let space = source.colorSpace ?? CGColorSpace(name: CGColorSpace.displayP3)!

            let cut = CIFilter.blendWithMask()
            cut.inputImage = image
            cut.backgroundImage = CIImage.empty()
            cut.maskImage = mask
            guard let cutout = cut.outputImage?.cropped(to: image.extent),
                  let front = context.createCGImage(cutout, from: image.extent, format: .RGBA8, colorSpace: space),
                  let back = context.createCGImage(fill(image, without: mask), from: image.extent, format: .RGBA8, colorSpace: space)
            else { return false }
            return ImageLoader.write(front, to: subject) && ImageLoader.write(back, to: background)
        } catch {
            log.error("Splitting image: \(error)")
            return false
        }
    }

    private static func average(_ mask: CIImage) -> Double {
        let filter = CIFilter.areaAverage()
        filter.inputImage = mask
        filter.extent = mask.extent
        guard let output = filter.outputImage else { return 0 }
        var pixel: Float = 0
        CIContext(options: [.workingColorSpace: NSNull()]).render(output, toBitmap: &pixel, rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .Rf, colorSpace: nil)
        return Double(pixel)
    }

    /// Paints over the subject with its surroundings, so moving it never uncovers a copy of itself.
    private static func fill(_ image: CIImage, without mask: CIImage) -> CIImage {
        let extent = image.extent
        let unit = max(extent.width, extent.height)
        let grown = mask.applyingFilter("CIMorphologyMaximum", parameters: ["inputRadius": unit * 0.004]).cropped(to: extent)
        let hole = CIFilter.blendWithMask()
        hole.inputImage = CIImage.empty()
        hole.backgroundImage = image
        hole.maskImage = grown
        guard let holed = hole.outputImage?.cropped(to: extent) else { return image }

        // Blurring premultiplied pixels and dividing by alpha averages only what is outside the
        // subject. Wide passes reach the middle, narrow ones keep the edges believable.
        var result = image.applyingGaussianBlur(sigma: unit * 0.08).cropped(to: extent)
        for sigma in [0.05, 0.02, 0.008] {
            let near = holed.applyingGaussianBlur(sigma: unit * sigma).cropped(to: extent)
            let solid = near.unpremultiplyingAlpha().applyingFilter("CIColorClamp")
                .premultiplyingAlpha()
            result = solid.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
                .composited(over: result)
        }
        return holed.composited(over: result).cropped(to: extent)
    }
}
