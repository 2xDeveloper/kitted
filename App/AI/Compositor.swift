import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

/// What the edit is allowed to touch.
enum EditScope: String, Codable {
    case car      // the car changes, everything else stays pixel-exact
    case scene    // the user asked to change the surroundings too
}

/// How much of the car a request is meant to change. Decides how solid the final mask gets.
enum EditKind {
    case wholeCar // paint, wraps: every panel changes in place
    case reshape  // ride height, widebody: the car's outline moves, so old and new shapes must not mix
    case part     // wheels, calipers, a lip: the rest of the car stays the photo
    case unknown  // free text: judged by how much the model really changed
}

struct CompositeOutcome {
    let image: CGImage
    /// True when the surroundings were locked to the original pixels.
    let locked: Bool
    /// True when the AI's image needed nudging into register with the original.
    let aligned: Bool
    /// Share of the car the AI actually changed. Near zero means it ignored the request.
    let changed: Double
    /// How far the background drifted from the photo, in levels out of 255. Models sometimes redraw the
    /// whole picture from another angle, and this is how that shows up.
    var backgroundDrift: Double = 0
}

/// The 1:1 step. AI image models redraw the whole frame, so everything drifts a little: background texture,
/// exposure, framing, panel edges. This puts the AI's image back in register with the photo, works out what
/// really changed, and keeps every other pixel from the photo.
///
/// The mask follows the change, not the outline of the car. Vision often merges a car with the one parked
/// behind it, and a wheel swap should not replace the doors. New shadows on the ground are carried over as
/// shading on the photo's own pixels, so the asphalt stays the real asphalt.
enum Compositor {
    static let context: CIContext = {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        return CIContext(options: [.workingColorSpace: srgb, .outputColorSpace: srgb])
    }()

    /// tools/compositor_bench listens here to see the final mask. Nil in the app.
    nonisolated(unsafe) static var debugMask: ((CIImage) -> Void)?

    static func composite(original: CGImage, edited: CGImage, scope: EditScope, instruction: String) -> CompositeOutcome {
        composite(original: original, edited: edited, scope: scope, kind: EditPrompt.kind(of: instruction))
    }

    static func composite(original: CGImage, edited: CGImage, scope: EditScope, kind: EditKind) -> CompositeOutcome {
        let canvas = canvasSize(original: original, edited: edited)
        let origFull = resize(CIImage(cgImage: original), to: canvas)
        let editUnaligned = resize(CIImage(cgImage: edited), to: canvas)
        var editFull = editUnaligned
        let whole = CGRect(origin: .zero, size: canvas)

        // 1. Register the AI frame to the photo.
        let alignSize = fitted(canvas, long: 1024)
        var warp = Registration.solve(photo: Frame(origFull, size: alignSize).luma(), edit: Frame(editFull, size: alignSize).luma())
        if let warp { editFull = apply(warp, to: editUnaligned, canvas: canvas) }

        if scope == .scene {
            let out = render(editFull, size: canvas) ?? edited
            return CompositeOutcome(image: out, locked: false, aligned: warp != nil, changed: 1)
        }

        // Everything below is judged on small copies. Top-left origin, values 0 to 255.
        let size = fitted(canvas, long: Tuning.analysisLong)
        let w = Int(size.width), h = Int(size.height)
        let long = max(w, h)
        func px(_ fraction: Double) -> Int { max(1, Int((fraction * Double(long)).rounded())) }

        let O = Frame(origFull, size: size)
        var E = Frame(editFull, size: size)

        // 2. Find the car. Keep the things the model actually changed, not just the biggest thing in frame.
        let rawChange = Binary.hysteresis(patchDifference(O, E), w: w, h: h, low: 10, high: 20)
        let subject = findSubject(photo: origFull, edit: editFull, visionSize: alignSize, w: w, h: h, change: rawChange)

        // 3. Models nudge the whole picture brighter or flatter. Read that off the far background and take it out,
        //    so the car still sits in the photo's light.
        let far = subject.map { $0.dilated(px(0.07)).inverted() } ?? Binary(w: w, h: h, fill: 1)
        let tone = ToneFit.solve(photo: O, edit: E, region: far)
        if !tone.isIdentity {
            editFull = tone.apply(to: editFull)
            E = tone.apply(to: E)
        }

        // How noisy the model's redraw is, read off the background while the frame is still lined up with it.
        var difference = patchDifference(O, E)
        let floor = noiseFloor(difference, region: far)

        // The model can also nudge the car against the background. For a one-part edit the rest of the car has
        // to line back up, or its edges read as changes. Not for ride height, where the car is meant to move.
        var carE: Frame?
        if kind == .part || kind == .unknown, let subject,
           let nudge = Registration.refine(photo: O.luma(), edit: E.luma(), region: subject.dilated(px(0.005))) {
            let combined = (warp ?? Warp()).then(nudge)
            editFull = tone.apply(to: apply(combined, to: editUnaligned, canvas: canvas))
            carE = Frame(editFull, size: size)
            warp = combined
        }

        // 4. Shadows on the ground become shading on the photo's own pixels.
        let shade = subject.flatMap { shadeMap(photo: O, edit: E, subject: $0, px: px) }
        let shadedPhoto = shade.map { O.multiplied(by: $0) } ?? O

        // 5. What is really different now? The ground is judged against the frame as it lines up with the
        //    background, and the car against the frame as it lines up with the car.
        if shade != nil { difference = patchDifference(shadedPhoto, E) }
        if let carE, let subject {
            let onCar = patchDifference(O, carE)
            let area = subject.dilated(px(0.003))
            for i in difference.indices where area.v[i] != 0 { difference[i] = onCar[i] }
        }
        let change = Binary.hysteresis(difference, w: w, h: h,
                                       low: max(Tuning.lowLevel, min(18, floor * 1.4)),
                                       high: max(Tuning.highLevel, min(36, floor * 2.4)))
            .opened(1)

        // 6. Turn the change into a clean mask.
        var mask: Binary
        var changed = Double(change.count) / Double(max(w * h, 1))
        if let subject {
            // New parts can stick out past the car's outline. If the model redrew the whole background though,
            // anything beyond the car is just that redraw, so the reach stays short.
            let kept = change.intersection(subject.dilated(px(floor > 20 ? 0.015 : 0.10)))
                .reconstructed(from: subject.dilated(px(0.01)))
                .removingSmall(minArea: 12)
            changed = min(1, Double(kept.overlap(subject)) / Double(max(subject.count, 1)))
            let solid: Bool
            switch kind {
            case .wholeCar, .reshape: solid = true
            case .part: solid = changed >= 0.60
            case .unknown: solid = changed >= 0.35
            }
            if kind == .reshape {
                // The body moved a little everywhere, so most of it reads as unchanged. Take the whole car from
                // the model, limited to the area that really changed, which keeps most of a car parked behind it.
                var area = subject
                if Double(kept.overlap(subject)) >= Double(subject.count) * 0.015 {
                    area = subject.intersection(kept.boundingBox(margin: px(0.03)))
                }
                mask = area.union(kept).dilated(px(0.003))
                // A small drop mostly shows under the car, so count that too, or it reads as "almost unchanged".
                changed = max(changed, min(1, Double(kept.count) / Double(max(subject.count, 1))))
            } else if solid {
                // Paint, wraps and ride height: fill the panels in so no old color is left in the shadows,
                // but stay on what the model changed, so a car parked behind it stays the photo.
                mask = kept.closed(px(0.03)).holesFilled()
                    .intersection(subject.dilated(px(0.008)).union(kept))
                    .dilated(px(0.003))
            } else {
                // One part: spoke gaps fill in, and the rest of the car stays the photo.
                mask = kept.closed(px(0.006)).holesFilled(maxArea: w * h / 300).dilated(px(0.005))
            }
        } else {
            mask = change.removingSmall(minArea: w * h / 300).closed(px(0.006)).dilated(px(0.005))
        }

        // 7. Put it together.
        let soft = blurred(mask.floats(), w: w, h: h, radius: 1)
        let maskFull = planeImage([soft, soft, soft], w: w, h: h, canvas: canvas)
        debugMask?(maskFull)
        var base = origFull
        if let shade {
            let f = CIFilter.multiplyCompositing()
            f.inputImage = planeImage(shade, w: w, h: h, canvas: canvas)
            f.backgroundImage = origFull
            base = (f.outputImage ?? origFull).cropped(to: whole)
        }
        let blend = CIFilter.blendWithMask()
        blend.inputImage = editFull
        blend.backgroundImage = base
        blend.maskImage = maskFull
        let output = blend.outputImage ?? editFull
        let out = render(output, size: canvas) ?? edited
        // With no car found, the whole frame counts as background, so a repaint would look like a redraw.
        return CompositeOutcome(image: out, locked: true, aligned: warp != nil, changed: changed, backgroundDrift: subject == nil ? 0 : Double(floor))
    }

    /// The knobs. Levels are out of 255.
    enum Tuning {
        /// Size the change is measured at.
        static let analysisLong = 640
        /// How far, in analysis pixels, the model's redraw may wander before it counts as a change.
        static let reach = 3
        /// Half-size of the patch being compared.
        static let patch = 2
        static let lowLevel: Float = 7
        static let highLevel: Float = 15
        /// Above this background drift the model drew a different picture. Real edits measured 5 to 17,
        /// and the one render that came back from another angle measured 35.
        static let redrawnDrift: Double = 26
    }

    // MARK: Sizes

    private static func canvasSize(original: CGImage, edited: CGImage) -> CGSize {
        let origLong = CGFloat(max(original.width, original.height))
        let editLong = CGFloat(max(edited.width, edited.height))
        let long = min(4096, max(editLong, min(origLong, 2048)))
        let k = long / origLong
        return CGSize(width: (CGFloat(original.width) * k).rounded(), height: (CGFloat(original.height) * k).rounded())
    }

    private static func fitted(_ size: CGSize, long: Int) -> CGSize {
        let k = min(1, CGFloat(long) / max(size.width, size.height))
        return CGSize(width: max(1, (size.width * k).rounded()), height: max(1, (size.height * k).rounded()))
    }

    static func resize(_ image: CIImage, to size: CGSize) -> CIImage {
        let e = image.extent
        let sx = size.width / e.width, sy = size.height / e.height
        let moved = image.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
        if abs(sx - 1) < 0.0005 && abs(sy - 1) < 0.0005 {
            return moved.cropped(to: CGRect(origin: .zero, size: size))
        }
        if abs(sx - sy) < 0.0005 && sx < 1 {
            let f = CIFilter.lanczosScaleTransform()
            f.inputImage = moved
            f.scale = Float(sy)
            f.aspectRatio = Float(sx / sy)
            if let o = f.outputImage {
                let oe = o.extent
                return o.transformed(by: CGAffineTransform(translationX: -oe.minX, y: -oe.minY))
                    .cropped(to: CGRect(origin: .zero, size: size))
            }
        }
        return moved.clampedToExtent().samplingLinear().transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            .cropped(to: CGRect(origin: .zero, size: size))
    }

    private static func render(_ image: CIImage, size: CGSize) -> CGImage? {
        context.createCGImage(image, from: CGRect(origin: .zero, size: size))
    }

    // MARK: Alignment

    private static func apply(_ w: Warp, to image: CIImage, canvas: CGSize) -> CIImage {
        let cx = canvas.width / 2, cy = canvas.height / 2
        let tf = CGAffineTransform(translationX: -cx, y: -cy)
            .concatenating(CGAffineTransform(scaleX: CGFloat(w.sx), y: CGFloat(w.sy)))
            // Core Image counts up from the bottom, the warp counts down from the top.
            .concatenating(CGAffineTransform(translationX: cx + CGFloat(w.tx) * canvas.width, y: cy - CGFloat(w.ty) * canvas.height))
        // Fill any sliver at the edge with the nearest pixels.
        return image.clampedToExtent().transformed(by: tf).cropped(to: CGRect(origin: .zero, size: canvas))
    }

    // MARK: Subject

    private static func findSubject(photo: CIImage, edit: CIImage, visionSize: CGSize, w: Int, h: Int, change: Binary) -> Binary? {
        func pick(_ list: [Binary]) -> Binary? {
            guard let largest = list.max(by: { $0.count < $1.count }) else { return nil }
            let overlaps = list.map { $0.overlap(change) }
            let best = overlaps.max() ?? 0
            guard best > w * h / 5000 else { return largest }
            var out = Binary(w: w, h: h)
            for (m, o) in zip(list, overlaps) where Double(o) >= Double(best) * 0.25 { out = out.union(m) }
            return out
        }
        let a = render(resize(photo, to: visionSize), size: visionSize).map { pick(instances(in: $0, w: w, h: h)) } ?? nil
        let b = render(resize(edit, to: visionSize), size: visionSize).map { pick(instances(in: $0, w: w, h: h)) } ?? nil
        switch (a, b) {
        case let (a?, b?): return a.union(b)
        case let (a?, nil): return a
        case let (nil, b?): return b
        default: return nil
        }
    }

    /// Everything Vision lifts out of the frame, one mask per thing.
    private static func instances(in cg: CGImage, w: Int, h: Int) -> [Binary] {
        let req = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        guard (try? handler.perform([req])) != nil, let obs = req.results?.first else { return [] }
        var out: [Binary] = []
        for idx in obs.allInstances {
            guard let buf = try? obs.generateScaledMaskForImage(forInstances: IndexSet(integer: idx), from: handler) else { continue }
            CVPixelBufferLockBaseAddress(buf, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buf, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(buf) else { continue }
            let bw = CVPixelBufferGetWidth(buf), bh = CVPixelBufferGetHeight(buf), row = CVPixelBufferGetBytesPerRow(buf)
            var m = Binary(w: w, h: h)
            for y in 0..<h {
                let by = min(bh - 1, y * bh / h)
                let p = base.advanced(by: by * row).assumingMemoryBound(to: Float32.self)
                for x in 0..<w where p[min(bw - 1, x * bw / w)] > 0.5 { m.v[y * w + x] = 1 }
            }
            if m.count > w * h / 200 { out.append(m) }
        }
        return out
    }

    // MARK: Shading

    /// Per-channel multipliers that bring the photo's ground to the model's light, or nil if nothing changed.
    private static func shadeMap(photo o: Frame, edit e: Frame, subject: Binary, px: (Double) -> Int) -> [[Float]]? {
        let w = o.w, h = o.h
        let outside = subject.dilated(px(0.006)).inverted().floats()
        let radius = px(0.007)
        let weight = blurred(outside, w: w, h: h, radius: radius)

        // Stronger right by the car, gone a few percent away, and only on the lower half of the car,
        // since that is where the ground is. Shadows do not land on the wall behind it.
        var falloff = blurred(subject.dilated(px(0.055)).floats(), w: w, h: h, radius: px(0.012))
        var sumY: Float = 0, cnt: Float = 0
        for y in 0..<h {
            for x in 0..<w where subject.v[y * w + x] != 0 {
                sumY += Float(y)
                cnt += 1
            }
        }
        guard cnt > 0 else { return nil }
        let center = sumY / cnt
        let ramp = max(1, Float(h) * 0.05)
        let inCar = blurred(subject.dilated(px(0.003)).floats(), w: w, h: h, radius: 1)
        for y in 0..<h {
            let t = min(1, max(0, (Float(y) - center + ramp) / (2 * ramp)))
            let gate = t * t * (3 - 2 * t)
            for x in 0..<w {
                let i = y * w + x
                falloff[i] *= gate * (1 - inCar[i])
            }
        }

        var out: [[Float]] = []
        var any = false
        for (a, b) in [(o.r, e.r), (o.g, e.g), (o.b, e.b)] {
            var num = b, den = a
            for i in num.indices {
                num[i] *= outside[i]
                den[i] *= outside[i]
            }
            num = blurred(num, w: w, h: h, radius: radius)
            den = blurred(den, w: w, h: h, radius: radius)
            var s = [Float](repeating: 1, count: w * h)
            for i in s.indices where falloff[i] > 0.01 && weight[i] > 0.08 {
                var ratio = (num[i] + 4 * weight[i]) / (den[i] + 4 * weight[i])
                ratio = min(1.6, max(0.4, ratio))
                // Tiny differences are the model's noise, not light. Fades in, so real shadows keep full strength.
                let d = ratio - 1
                let t = min(1, max(0, (abs(d) - 0.02) / 0.02))
                let live = d * t * t * (3 - 2 * t)
                s[i] = 1 + live * falloff[i]
                if live != 0 { any = true }
            }
            out.append(s)
        }
        return any ? out : nil
    }

    // MARK: Difference

    /// Local color difference between two frames, in levels, after letting the second one slide a few pixels
    /// to find its best match. Panel edges the model nudged line back up and read as nothing. A new wheel
    /// design matches at no shift, so it still reads as a change.
    private static func patchDifference(_ a: Frame, _ b: Frame) -> [Float] {
        let w = a.w, h = a.h, n = w * h
        let reach = Tuning.reach, patch = Tuning.patch
        var best = [Float](repeating: .greatestFiniteMagnitude, count: n)
        var sq = [Float](repeating: 0, count: n)
        var box = [Float](repeating: 0, count: n)
        let count = Float((2 * patch + 1) * (2 * patch + 1))
        for dy in -reach...reach {
            for dx in -reach...reach {
                a.r.withUnsafeBufferPointer { ar in
                    a.g.withUnsafeBufferPointer { ag in
                        a.b.withUnsafeBufferPointer { ab in
                            b.r.withUnsafeBufferPointer { br in
                                b.g.withUnsafeBufferPointer { bg in
                                    b.b.withUnsafeBufferPointer { bb in
                                        sq.withUnsafeMutableBufferPointer { s in
                                            for y in 0..<h {
                                                let sy = min(max(y + dy, 0), h - 1)
                                                for x in 0..<w {
                                                    let sx = min(max(x + dx, 0), w - 1)
                                                    let i = y * w + x, j = sy * w + sx
                                                    let dr = ar[i] - br[j], dg = ag[i] - bg[j], db = ab[i] - bb[j]
                                                    s[i] = dr * dr + dg * dg + db * db
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                boxSum(sq, into: &box, w: w, h: h, radius: patch)
                best.withUnsafeMutableBufferPointer { bp in
                    box.withUnsafeBufferPointer { bx in
                        for i in 0..<n where bx[i] < bp[i] { bp[i] = bx[i] }
                    }
                }
            }
        }
        for i in 0..<n { best[i] = (max(best[i], 0) / (3 * count)).squareRoot() }
        return best
    }

    /// Sum over a square around each pixel. Clamps at the frame edge.
    private static func boxSum(_ src: [Float], into dst: inout [Float], w: Int, h: Int, radius: Int) {
        var row = [Float](repeating: 0, count: w * h)
        src.withUnsafeBufferPointer { s in
            row.withUnsafeMutableBufferPointer { r in
                for y in 0..<h {
                    let o = y * w
                    var sum: Float = 0
                    for i in -radius...radius { sum += s[o + min(max(i, 0), w - 1)] }
                    for x in 0..<w {
                        r[o + x] = sum
                        sum += s[o + min(x + radius + 1, w - 1)] - s[o + max(x - radius, 0)]
                    }
                }
            }
        }
        row.withUnsafeBufferPointer { r in
            dst.withUnsafeMutableBufferPointer { d in
                for x in 0..<w {
                    var sum: Float = 0
                    for i in -radius...radius { sum += r[min(max(i, 0), h - 1) * w + x] }
                    for y in 0..<h {
                        d[y * w + x] = sum
                        sum += r[min(y + radius + 1, h - 1) * w + x] - r[max(y - radius, 0) * w + x]
                    }
                }
            }
        }
    }

    /// How noisy the model's redraw is, read off the far background. Noisier models need a higher bar.
    private static func noiseFloor(_ d: [Float], region: Binary) -> Float {
        var sample: [Float] = []
        sample.reserveCapacity(d.count / 4)
        var i = 0
        while i < d.count {
            if region.v[i] != 0 { sample.append(d[i]) }
            i += 3
        }
        guard sample.count > d.count / 60 else { return 0 }
        sample.sort()
        return sample[sample.count * 95 / 100]
    }

    // MARK: Images from analysis data

    /// Float planes, top-left origin, as a Core Image the size of the canvas.
    private static func planeImage(_ planes: [[Float]], w: Int, h: Int, canvas: CGSize) -> CIImage {
        var data = [Float32](repeating: 1, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let src = y * w + x
                let dst = src * 4
                data[dst] = planes[0][src]
                data[dst + 1] = planes[1][src]
                data[dst + 2] = planes[2][src]
            }
        }
        let bytes = data.withUnsafeBufferPointer { Data(buffer: $0) }
        let img = CIImage(bitmapData: bytes, bytesPerRow: w * 16, size: CGSize(width: w, height: h), format: .RGBAf, colorSpace: nil)
        return img.clampedToExtent().samplingLinear()
            .transformed(by: CGAffineTransform(scaleX: canvas.width / CGFloat(w), y: canvas.height / CGFloat(h)))
            .cropped(to: CGRect(origin: .zero, size: canvas))
    }
}

// MARK: - Analysis data

/// Three-channel frame, top-left origin, values 0 to 255.
private struct Frame {
    let w: Int
    let h: Int
    var r: [Float]
    var g: [Float]
    var b: [Float]

    init(w: Int, h: Int, r: [Float], g: [Float], b: [Float]) {
        self.w = w
        self.h = h
        self.r = r
        self.g = g
        self.b = b
    }

    init(_ image: CIImage, size: CGSize) {
        let W = Int(size.width), H = Int(size.height)
        var px = [UInt8](repeating: 255, count: W * H * 4)
        let small = Compositor.resize(image, to: size)
        if let cg = Compositor.context.createCGImage(small, from: CGRect(origin: .zero, size: size)) {
            px.withUnsafeMutableBytes { p in
                let ctx = CGContext(data: p.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
                ctx?.interpolationQuality = .none
                ctx?.draw(cg, in: CGRect(origin: .zero, size: size))
            }
        }
        var r = [Float](repeating: 0, count: W * H), g = r, b = r
        for i in 0..<(W * H) {
            r[i] = Float(px[i * 4])
            g[i] = Float(px[i * 4 + 1])
            b[i] = Float(px[i * 4 + 2])
        }
        self.init(w: W, h: H, r: r, g: g, b: b)
    }

    func luma() -> Plane {
        var v = [Float](repeating: 0, count: w * h)
        for i in v.indices { v[i] = 0.299 * r[i] + 0.587 * g[i] + 0.114 * b[i] }
        return Plane(w: w, h: h, v: v)
    }

    func multiplied(by s: [[Float]]) -> Frame {
        var o = self
        for i in r.indices {
            o.r[i] = min(255, r[i] * s[0][i])
            o.g[i] = min(255, g[i] * s[1][i])
            o.b[i] = min(255, b[i] * s[2][i])
        }
        return o
    }
}

private struct Plane {
    let w: Int
    let h: Int
    var v: [Float]

    func halved() -> Plane {
        let W = max(1, w / 2), H = max(1, h / 2)
        var o = [Float](repeating: 0, count: W * H)
        for y in 0..<H {
            for x in 0..<W {
                let a = y * 2 * w + x * 2
                let right = x * 2 + 1 < w ? 1 : 0
                let down = y * 2 + 1 < h ? w : 0
                o[y * W + x] = (v[a] + v[a + right] + v[a + down] + v[a + down + right]) * 0.25
            }
        }
        return Plane(w: W, h: H, v: o)
    }
}

/// Three box passes, close enough to a Gaussian.
private func blurred(_ src: [Float], w: Int, h: Int, radius: Int) -> [Float] {
    guard radius > 0 else { return src }
    var a = src, b = src
    let n = Float(2 * radius + 1)
    for _ in 0..<3 {
        a.withUnsafeBufferPointer { s in
            b.withUnsafeMutableBufferPointer { d in
                for y in 0..<h {
                    let o = y * w
                    var sum: Float = 0
                    for i in -radius...radius { sum += s[o + min(max(i, 0), w - 1)] }
                    for x in 0..<w {
                        d[o + x] = sum / n
                        sum += s[o + min(x + radius + 1, w - 1)] - s[o + max(x - radius, 0)]
                    }
                }
            }
        }
        b.withUnsafeBufferPointer { s in
            a.withUnsafeMutableBufferPointer { d in
                for x in 0..<w {
                    var sum: Float = 0
                    for i in -radius...radius { sum += s[min(max(i, 0), h - 1) * w + x] }
                    for y in 0..<h {
                        d[y * w + x] = sum / n
                        sum += s[min(y + radius + 1, h - 1) * w + x] - s[max(y - radius, 0) * w + x]
                    }
                }
            }
        }
    }
    return a
}

/// On/off mask, top-left origin.
private struct Binary {
    let w: Int
    let h: Int
    var v: [UInt8]

    init(w: Int, h: Int, fill: UInt8 = 0) {
        self.w = w
        self.h = h
        v = [UInt8](repeating: fill, count: w * h)
    }

    var count: Int { v.reduce(0) { $0 + Int($1) } }

    func floats() -> [Float] { v.map { Float($0) } }

    func inverted() -> Binary {
        var o = self
        for i in o.v.indices { o.v[i] = 1 - o.v[i] }
        return o
    }

    func union(_ m: Binary) -> Binary {
        var o = self
        for i in o.v.indices { o.v[i] = o.v[i] | m.v[i] }
        return o
    }

    func intersection(_ m: Binary) -> Binary {
        var o = self
        for i in o.v.indices { o.v[i] = o.v[i] & m.v[i] }
        return o
    }

    func overlap(_ m: Binary) -> Int {
        var n = 0
        for i in v.indices where v[i] & m.v[i] != 0 { n += 1 }
        return n
    }

    /// Grows by a square. Runs in time independent of the radius.
    func dilated(_ r: Int) -> Binary {
        guard r > 0 else { return self }
        var a = self
        for y in 0..<h {
            let o = y * w
            var last = -1_000_000
            for x in 0..<w {
                if v[o + x] != 0 { last = x }
                if x - last <= r { a.v[o + x] = 1 }
            }
            last = 1_000_000
            for x in stride(from: w - 1, through: 0, by: -1) {
                if v[o + x] != 0 { last = x }
                if last - x <= r { a.v[o + x] = 1 }
            }
        }
        var b = a
        for x in 0..<w {
            var last = -1_000_000
            for y in 0..<h {
                if a.v[y * w + x] != 0 { last = y }
                if y - last <= r { b.v[y * w + x] = 1 }
            }
            last = 1_000_000
            for y in stride(from: h - 1, through: 0, by: -1) {
                if a.v[y * w + x] != 0 { last = y }
                if last - y <= r { b.v[y * w + x] = 1 }
            }
        }
        return b
    }

    func eroded(_ r: Int) -> Binary { inverted().dilated(r).inverted() }
    func closed(_ r: Int) -> Binary { dilated(r).eroded(r) }
    func opened(_ r: Int) -> Binary { eroded(r).dilated(r) }

    /// Pixels at or above `high`, plus anything at or above `low` connected to them.
    static func hysteresis(_ d: [Float], w: Int, h: Int, low: Float, high: Float) -> Binary {
        var out = Binary(w: w, h: h)
        var stack: [Int] = []
        for i in d.indices where d[i] >= high {
            out.v[i] = 1
            stack.append(i)
        }
        while let i = stack.popLast() {
            let x = i % w, y = i / w
            if x > 0, out.v[i - 1] == 0, d[i - 1] >= low { out.v[i - 1] = 1; stack.append(i - 1) }
            if x < w - 1, out.v[i + 1] == 0, d[i + 1] >= low { out.v[i + 1] = 1; stack.append(i + 1) }
            if y > 0, out.v[i - w] == 0, d[i - w] >= low { out.v[i - w] = 1; stack.append(i - w) }
            if y < h - 1, out.v[i + w] == 0, d[i + w] >= low { out.v[i + w] = 1; stack.append(i + w) }
        }
        return out
    }

    /// Only the connected pieces of this mask that touch `seed`.
    func reconstructed(from seed: Binary) -> Binary {
        var out = Binary(w: w, h: h)
        var stack: [Int] = []
        for i in v.indices where v[i] != 0 && seed.v[i] != 0 {
            out.v[i] = 1
            stack.append(i)
        }
        while let i = stack.popLast() {
            let x = i % w, y = i / w
            if x > 0, out.v[i - 1] == 0, v[i - 1] != 0 { out.v[i - 1] = 1; stack.append(i - 1) }
            if x < w - 1, out.v[i + 1] == 0, v[i + 1] != 0 { out.v[i + 1] = 1; stack.append(i + 1) }
            if y > 0, out.v[i - w] == 0, v[i - w] != 0 { out.v[i - w] = 1; stack.append(i - w) }
            if y < h - 1, out.v[i + w] == 0, v[i + w] != 0 { out.v[i + w] = 1; stack.append(i + w) }
        }
        return out
    }

    func removingSmall(minArea: Int) -> Binary {
        var out = Binary(w: w, h: h)
        var seen = [Bool](repeating: false, count: w * h)
        var stack: [Int] = []
        var piece: [Int] = []
        for start in v.indices where v[start] != 0 && !seen[start] {
            piece.removeAll(keepingCapacity: true)
            stack.append(start)
            seen[start] = true
            while let i = stack.popLast() {
                piece.append(i)
                let x = i % w, y = i / w
                if x > 0, v[i - 1] != 0, !seen[i - 1] { seen[i - 1] = true; stack.append(i - 1) }
                if x < w - 1, v[i + 1] != 0, !seen[i + 1] { seen[i + 1] = true; stack.append(i + 1) }
                if y > 0, v[i - w] != 0, !seen[i - w] { seen[i - w] = true; stack.append(i - w) }
                if y < h - 1, v[i + w] != 0, !seen[i + w] { seen[i + w] = true; stack.append(i + w) }
            }
            if piece.count >= minArea {
                for i in piece { out.v[i] = 1 }
            }
        }
        return out
    }

    /// A filled rectangle around everything that is on, grown by `margin`.
    func boundingBox(margin: Int) -> Binary {
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            for x in 0..<w where v[y * w + x] != 0 {
                minX = min(minX, x)
                maxX = max(maxX, x)
                minY = min(minY, y)
                maxY = max(maxY, y)
            }
        }
        var o = Binary(w: w, h: h)
        guard maxX >= 0 else { return o }
        for y in max(0, minY - margin)...min(h - 1, maxY + margin) {
            for x in max(0, minX - margin)...min(w - 1, maxX + margin) { o.v[y * w + x] = 1 }
        }
        return o
    }

    /// Fills what the mask fully encloses. With `maxArea`, only holes up to that size.
    func holesFilled(maxArea: Int? = nil) -> Binary {
        var seen = [Bool](repeating: false, count: w * h)
        var stack: [Int] = []
        var piece: [Int] = []
        var o = self
        for start in v.indices where v[start] == 0 && !seen[start] {
            piece.removeAll(keepingCapacity: true)
            var touchesEdge = false
            seen[start] = true
            stack.append(start)
            while let i = stack.popLast() {
                piece.append(i)
                let x = i % w, y = i / w
                if x == 0 || y == 0 || x == w - 1 || y == h - 1 { touchesEdge = true }
                if x > 0, v[i - 1] == 0, !seen[i - 1] { seen[i - 1] = true; stack.append(i - 1) }
                if x < w - 1, v[i + 1] == 0, !seen[i + 1] { seen[i + 1] = true; stack.append(i + 1) }
                if y > 0, v[i - w] == 0, !seen[i - w] { seen[i - w] = true; stack.append(i - w) }
                if y < h - 1, v[i + w] == 0, !seen[i + w] { seen[i + w] = true; stack.append(i + w) }
            }
            if !touchesEdge, piece.count <= (maxArea ?? Int.max) {
                for i in piece { o.v[i] = 1 }
            }
        }
        return o
    }
}

// MARK: - Registration

/// Maps the AI frame onto the photo: stretch about the center, then shift. Shifts are fractions of the frame,
/// counted from the top left. Width and height stretch separately because the model's output shapes do not
/// exactly match the shape it was given.
private struct Warp {
    var sx: Float = 1
    var sy: Float = 1
    var tx: Float = 0
    var ty: Float = 0

    /// This warp followed by another, as one, so the picture is only resampled once.
    func then(_ next: Warp) -> Warp {
        Warp(sx: sx * next.sx, sy: sy * next.sy, tx: next.sx * tx + next.tx, ty: next.sy * ty + next.ty)
    }
}

private enum Registration {
    /// Differences above this are something the model really changed, and say nothing about alignment.
    static let cap: Float = 24

    static func cost(_ o: Plane, _ e: Plane, _ m: Warp, step: Int, region: Binary? = nil) -> Float {
        let W = Float(o.w), H = Float(o.h)
        let cx = W / 2, cy = H / 2
        var sum: Float = 0
        var n = 0, total = 0
        let ew = e.w
        e.v.withUnsafeBufferPointer { ev in
            o.v.withUnsafeBufferPointer { ov in
                var v = step / 2
                while v < o.h {
                    let y = (Float(v) - cy - m.ty * H) / m.sy + cy
                    var u = step / 2
                    while u < o.w {
                        if let region, region.v[v * o.w + u] == 0 {
                            u += step
                            continue
                        }
                        total += 1
                        let x = (Float(u) - cx - m.tx * W) / m.sx + cx
                        if x >= 0, y >= 0, x < W - 1, y < H - 1 {
                            let x0 = Int(x), y0 = Int(y)
                            let ax = x - Float(x0), ay = y - Float(y0)
                            let i = y0 * ew + x0
                            let top = ev[i] * (1 - ax) + ev[i + 1] * ax
                            let bot = ev[i + ew] * (1 - ax) + ev[i + ew + 1] * ax
                            let val = top * (1 - ay) + bot * ay
                            sum += min(abs(ov[v * o.w + u] - val), cap)
                            n += 1
                        }
                        u += step
                    }
                    v += step
                }
            }
        }
        return n * 10 > total * 7 ? sum / Float(n) : .greatestFiniteMagnitude
    }

    static func descend(_ o: Plane, _ e: Plane, _ m: inout Warp, scale: Float, shift: Float, rounds: Int, step: Int, region: Binary? = nil) {
        var best = cost(o, e, m, step: step, region: region)
        var sc = scale, sh = shift
        for _ in 0..<rounds {
            for _ in 0..<3 {
                var moved = false
                for k in 0..<4 {
                    for sign: Float in [-1, 1] {
                        var t = m
                        switch k {
                        case 0: t.sx += sign * sc
                        case 1: t.sy += sign * sc
                        case 2: t.tx += sign * sh
                        default: t.ty += sign * sh
                        }
                        guard abs(t.sx - 1) < 0.06, abs(t.sy - 1) < 0.06, abs(t.tx) < 0.06, abs(t.ty) < 0.06 else { continue }
                        let c = cost(o, e, t, step: step, region: region)
                        if c < best {
                            best = c
                            m = t
                            moved = true
                        }
                    }
                }
                if !moved { break }
            }
            sc *= 0.5
            sh *= 0.5
        }
    }

    /// Nil when doing nothing is about as good.
    static func solve(photo o: Plane, edit e: Plane) -> Warp? {
        guard o.w == e.w, o.h == e.h, o.w > 16, o.h > 16 else { return nil }
        let o1 = o.halved(), e1 = e.halved()
        let o2 = o1.halved(), e2 = e1.halved()

        // Wide look for a shift first, on the smallest copy.
        var m = Warp()
        var best = cost(o2, e2, m, step: 2)
        let grid: Float = 0.006
        for dy in -8...8 {
            for dx in -8...8 {
                let t = Warp(tx: Float(dx) * grid, ty: Float(dy) * grid)
                let c = cost(o2, e2, t, step: 2)
                if c < best {
                    best = c
                    m = t
                }
            }
        }
        descend(o2, e2, &m, scale: 0.005, shift: 0.003, rounds: 3, step: 2)
        descend(o1, e1, &m, scale: 0.0012, shift: 0.0008, rounds: 2, step: 2)
        descend(o, e, &m, scale: 0.0004, shift: 0.0003, rounds: 2, step: 3)

        let before = cost(o, e, Warp(), step: 3), after = cost(o, e, m, step: 3)
        return after < before * 0.985 ? m : nil
    }
}

extension Registration {
    /// The small extra shift and zoom that lines the model's car up with the photo's car, once the frame as a
    /// whole is in register. Nil when it would not clearly help.
    static func refine(photo o: Plane, edit e: Plane, region: Binary) -> Warp? {
        guard region.count > o.w * o.h / 100 else { return nil }
        var m = Warp()
        let before = cost(o, e, m, step: 2, region: region)
        var best = before
        let grid: Float = 0.004
        for dy in -4...4 {
            for dx in -4...4 {
                let t = Warp(tx: Float(dx) * grid, ty: Float(dy) * grid)
                let c = cost(o, e, t, step: 3, region: region)
                if c < best {
                    best = c
                    m = t
                }
            }
        }
        descend(o, e, &m, scale: 0.002, shift: 0.002, rounds: 3, step: 2, region: region)
        let after = cost(o, e, m, step: 2, region: region)
        return after < before * 0.97 ? m : nil
    }
}

// MARK: - Tone

/// Per-channel gain and offset that undoes the model's overall grade, measured on background that should not
/// have changed. Values are out of 255.
private struct ToneFit {
    var gain: [Float] = [1, 1, 1]
    var bias: [Float] = [0, 0, 0]

    var isIdentity: Bool {
        (0..<3).allSatisfy { abs(gain[$0] - 1) < 0.002 && abs(bias[$0]) < 0.3 }
    }

    static func solve(photo o: Frame, edit e: Frame, region: Binary) -> ToneFit {
        guard region.count > o.w * o.h / 16 else { return ToneFit() }
        var fit = ToneFit()
        for (c, (a, b)) in [(o.r, e.r), (o.g, e.g), (o.b, e.b)].enumerated() {
            var pairs: [(Float, Float)] = []
            pairs.reserveCapacity(a.count / 3)
            var i = 0
            while i < a.count {
                if region.v[i] != 0, abs(a[i] - b[i]) < 40 { pairs.append((b[i], a[i])) }
                i += 2
            }
            guard pairs.count > 200 else { continue }
            var g: Float = 1, k: Float = 0
            for pass in 0..<3 {
                let limit: Float = pass == 0 ? 40 : 10
                var n: Float = 0, sx: Float = 0, sy: Float = 0, sxx: Float = 0, sxy: Float = 0
                for (x, y) in pairs where abs(y - (g * x + k)) < limit {
                    n += 1
                    sx += x
                    sy += y
                    sxx += x * x
                    sxy += x * y
                }
                guard n > 100 else { break }
                let denom = n * sxx - sx * sx
                if denom > n * n * 64 {
                    g = (n * sxy - sx * sy) / denom
                    k = (sy - g * sx) / n
                } else {
                    g = 1
                    k = (sy - sx) / n
                }
            }
            fit.gain[c] = min(1.15, max(0.87, g))
            fit.bias[c] = min(24, max(-24, k))
        }
        return fit
    }

    func apply(to f: Frame) -> Frame {
        var o = f
        for i in f.r.indices {
            o.r[i] = min(255, max(0, f.r[i] * gain[0] + bias[0]))
            o.g[i] = min(255, max(0, f.g[i] * gain[1] + bias[1]))
            o.b[i] = min(255, max(0, f.b[i] * gain[2] + bias[2]))
        }
        return o
    }

    func apply(to image: CIImage) -> CIImage {
        let m = CIFilter.colorMatrix()
        m.inputImage = image
        m.rVector = CIVector(x: CGFloat(gain[0]), y: 0, z: 0, w: 0)
        m.gVector = CIVector(x: 0, y: CGFloat(gain[1]), z: 0, w: 0)
        m.bVector = CIVector(x: 0, y: 0, z: CGFloat(gain[2]), w: 0)
        m.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        m.biasVector = CIVector(x: CGFloat(bias[0] / 255), y: CGFloat(bias[1] / 255), z: CGFloat(bias[2] / 255), w: 0)
        return m.outputImage ?? image
    }
}
