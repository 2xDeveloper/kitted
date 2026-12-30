import CoreGraphics
import CoreImage

/// Fits a photo to a shape the image model can output, and undoes that afterwards.
/// Core Graphics only, so tools/compositor_bench can run exactly this code on a Mac.
enum RenderFraming {
    /// The sizes Google really returns. Its "4:3" is 1200x896, not exactly 4:3.
    static let aspects: [(name: String, ratio: CGFloat)] = [
        ("1:1", 1), ("5:4", 1152.0 / 928), ("4:3", 1200.0 / 896), ("3:2", 1264.0 / 848), ("16:9", 1376.0 / 768), ("21:9", 1584.0 / 672),
        ("4:5", 928.0 / 1152), ("3:4", 896.0 / 1200), ("2:3", 848.0 / 1264), ("9:16", 768.0 / 1376),
    ]

    /// The closest shape the model can output.
    static func nearestAspect(_ size: CGSize) -> (name: String, ratio: CGFloat) {
        let r = size.width / max(size.height, 1)
        return aspects.min { abs($0.ratio - r) < abs($1.ratio - r) } ?? ("1:1", 1)
    }

    private static func context(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    }

    /// Extends the photo to the model's shape with a blurred fill, and remembers where the photo sits.
    /// `crop` is relative to the padded image, with its origin at the top left.
    static func padded(_ image: CGImage, ratio: CGFloat) -> (image: CGImage, crop: CGRect) {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let r = w / h
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
        if abs(r - ratio) / ratio < 0.002 { return (image, whole) }
        var cw = w, ch = h
        if r < ratio { cw = h * ratio } else { ch = w / ratio }
        let W = Int(cw.rounded()), H = Int(ch.rounded())
        guard let ctx = context(width: W, height: H) else { return (image, whole) }
        let left = ((CGFloat(W) - w) / 2).rounded(), top = ((CGFloat(H) - h) / 2).rounded()
        let ci = CIImage(cgImage: image)
        let scale = max(CGFloat(W) / w, CGFloat(H) / h)
        let fill = ci.clampedToExtent().applyingGaussianBlur(sigma: 28).cropped(to: ci.extent)
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        if let bg = Compositor.context.createCGImage(fill, from: fill.extent) {
            ctx.interpolationQuality = .high
            ctx.draw(bg, in: CGRect(x: 0, y: 0, width: W, height: H))
        }
        // Core Graphics counts up from the bottom.
        ctx.draw(image, in: CGRect(x: left, y: CGFloat(H) - top - h, width: w, height: h))
        guard let out = ctx.makeImage() else { return (image, whole) }
        return (out, CGRect(x: left / CGFloat(W), y: top / CGFloat(H), width: w / CGFloat(W), height: h / CGFloat(H)))
    }

    static func cropBack(_ image: CGImage, to rel: CGRect) -> CGImage {
        guard rel != CGRect(x: 0, y: 0, width: 1, height: 1) else { return image }
        let r = CGRect(x: rel.minX * CGFloat(image.width), y: rel.minY * CGFloat(image.height),
                       width: rel.width * CGFloat(image.width), height: rel.height * CGFloat(image.height)).integral
        return image.cropping(to: r) ?? image
    }

    /// If the model answered in a very different shape than asked, trim it rather than squash the car.
    /// Small differences are left for the compositor's alignment to measure and correct.
    static func matchShape(_ image: CGImage, to size: CGSize) -> CGImage {
        let want = size.width / max(size.height, 1)
        let have = CGFloat(image.width) / CGFloat(max(image.height, 1))
        guard abs(want - have) / want > 0.06 else { return image }
        var w = CGFloat(image.width), h = CGFloat(image.height)
        if have > want { w = h * want } else { h = w / want }
        let r = CGRect(x: (CGFloat(image.width) - w) / 2, y: (CGFloat(image.height) - h) / 2, width: w, height: h).integral
        return image.cropping(to: r) ?? image
    }
}
