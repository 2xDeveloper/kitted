// Runs the app's real framing, prompt and compositor code on a Mac, without the app, a server or a key.
//
//   compositor_bench prompts                                  checks the prompt rules against every preset's wording
//   compositor_bench printprompt <car or ""> <car|scene> <request>
//   compositor_bench instances <photo> <outdir>               what Vision sees in a photo
//   compositor_bench sim <photo> <kind> <severity> <outdir>   a fake AI edit with a known right answer
//   compositor_bench compose <photo> <edited> <car|scene> <request> <outdir>
//
// `sim` edits the photo in code, so it knows which pixels should change. Then it redraws the whole frame the way an
// image model does (drift, new grain, shifted colors), runs the app's compositor on that, and measures how much of the
// photo and how much of the edit came through. `compose` does the same with a real edit: <edited> is what an image
// model made from <photo>. Both write their pictures and metrics.json to <outdir>.
//
// Kinds: paint wheels calipers wing lower wide glow none. Severity: mild normal drift hard wild.
// OUTPUT_K=2 makes the fake model answer at 2K instead of 1K.
//
// `sim` needs to know where things are. Put a .json file with the photo's name beside it. Every number is a share of
// the picture's width or height, measured from the top left:
//   {
//     "seed":     [0.5, 0.6],                 a point on the car
//     "wheels":   [[cx, cy, rx, ry], ...],    ellipses, for wheels and lower
//     "calipers": [[cx, cy, rx, ry], ...],    ellipses, for calipers
//     "wing":     [[x, y], ...],              outline of the new wing, for wing
//     "notCar":   [[x, y], ...]               outline of a car behind it that Vision merged with this one
//   }
import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Stand-in for App/Models/Car.swift. EditPrompt only needs the name.
struct Car { let fullName: String }

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

// MARK: - Pixels

struct Bitmap {
    let w: Int
    let h: Int
    var px: [UInt8]

    init(w: Int, h: Int) {
        self.w = w
        self.h = h
        px = [UInt8](repeating: 255, count: w * h * 4)
    }

    init(_ cg: CGImage, w: Int? = nil, h: Int? = nil) {
        let W = w ?? cg.width, H = h ?? cg.height
        self.w = W
        self.h = H
        var buf = [UInt8](repeating: 255, count: W * H * 4)
        buf.withUnsafeMutableBytes { p in
            let ctx = CGContext(data: p.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            ctx.interpolationQuality = (W == cg.width && H == cg.height) ? .none : .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H))
        }
        px = buf
    }

    var cg: CGImage {
        CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: sRGB,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                provider: CGDataProvider(data: Data(px) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    @inline(__always) func sample(_ x: Float, _ y: Float, _ c: Int) -> Float {
        let fx = min(max(x, 0), Float(w - 1)), fy = min(max(y, 0), Float(h - 1))
        let x0 = Int(fx), y0 = Int(fy)
        let x1 = min(x0 + 1, w - 1), y1 = min(y0 + 1, h - 1)
        let ax = fx - Float(x0), ay = fy - Float(y0)
        let a = Float(px[(y0 * w + x0) * 4 + c]), b = Float(px[(y0 * w + x1) * 4 + c])
        let d = Float(px[(y1 * w + x0) * 4 + c]), e = Float(px[(y1 * w + x1) * 4 + c])
        return (a * (1 - ax) + b * ax) * (1 - ay) + (d * (1 - ax) + e * ax) * ay
    }
}

struct Mask {
    let w: Int
    let h: Int
    var v: [Float]

    init(w: Int, h: Int, fill: Float = 0) {
        self.w = w
        self.h = h
        v = [Float](repeating: fill, count: w * h)
    }

    func resized(_ W: Int, _ H: Int) -> Mask {
        if W == w && H == h { return self }
        var out = Mask(w: W, h: H)
        let sx = Float(w) / Float(W), sy = Float(h) / Float(H)
        for y in 0..<H {
            let fy = (Float(y) + 0.5) * sy - 0.5
            let y0 = min(max(Int(fy), 0), h - 1), y1 = min(y0 + 1, h - 1)
            let ay = min(max(fy - Float(y0), 0), 1)
            for x in 0..<W {
                let fx = (Float(x) + 0.5) * sx - 0.5
                let x0 = min(max(Int(fx), 0), w - 1), x1 = min(x0 + 1, w - 1)
                let ax = min(max(fx - Float(x0), 0), 1)
                let a = v[y0 * w + x0] * (1 - ax) + v[y0 * w + x1] * ax
                let b = v[y1 * w + x0] * (1 - ax) + v[y1 * w + x1] * ax
                out.v[y * W + x] = a * (1 - ay) + b * ay
            }
        }
        return out
    }

    func thresholded(_ t: Float = 0.5) -> Mask {
        var o = self
        for i in o.v.indices { o.v[i] = o.v[i] >= t ? 1 : 0 }
        return o
    }

    /// Fast square dilation of a 0/1 mask.
    func dilated(_ r: Int) -> Mask {
        guard r > 0 else { return self }
        var a = self
        for y in 0..<h {
            var lastOn = -1_000_000
            for x in 0..<w {
                if v[y * w + x] > 0.5 { lastOn = x }
                if x - lastOn <= r { a.v[y * w + x] = 1 }
            }
            lastOn = 1_000_000
            for x in stride(from: w - 1, through: 0, by: -1) {
                if v[y * w + x] > 0.5 { lastOn = x }
                if lastOn - x <= r { a.v[y * w + x] = 1 }
            }
        }
        var b = a
        for x in 0..<w {
            var lastOn = -1_000_000
            for y in 0..<h {
                if a.v[y * w + x] > 0.5 { lastOn = y }
                if y - lastOn <= r { b.v[y * w + x] = 1 }
            }
            lastOn = 1_000_000
            for y in stride(from: h - 1, through: 0, by: -1) {
                if a.v[y * w + x] > 0.5 { lastOn = y }
                if lastOn - y <= r { b.v[y * w + x] = 1 }
            }
        }
        return b
    }

    func inverted() -> Mask {
        var o = self
        for i in o.v.indices { o.v[i] = 1 - o.v[i] }
        return o
    }

    func eroded(_ r: Int) -> Mask { inverted().dilated(r).inverted() }

    func union(_ m: Mask) -> Mask {
        var o = self
        for i in o.v.indices { o.v[i] = max(o.v[i], m.v[i]) }
        return o
    }

    func minus(_ m: Mask) -> Mask {
        var o = self
        for i in o.v.indices { o.v[i] = min(o.v[i], 1 - m.v[i]) }
        return o
    }

    func count() -> Int { v.reduce(0) { $0 + ($1 > 0.5 ? 1 : 0) } }
}

/// Three box passes, close enough to a Gaussian.
func boxBlur(_ src: [Float], w: Int, h: Int, radius: Int) -> [Float] {
    guard radius > 0 else { return src }
    var a = src, b = src
    let n = Float(2 * radius + 1)
    for _ in 0..<3 {
        for y in 0..<h {
            var sum: Float = 0
            for i in -radius...radius { sum += a[y * w + min(max(i, 0), w - 1)] }
            for x in 0..<w {
                b[y * w + x] = sum / n
                sum += a[y * w + min(x + radius + 1, w - 1)] - a[y * w + max(x - radius, 0)]
            }
        }
        for x in 0..<w {
            var sum: Float = 0
            for i in -radius...radius { sum += b[min(max(i, 0), h - 1) * w + x] }
            for y in 0..<h {
                a[y * w + x] = sum / n
                sum += b[min(y + radius + 1, h - 1) * w + x] - b[max(y - radius, 0) * w + x]
            }
        }
    }
    return a
}

/// Small reproducible random numbers, so runs can be compared.
struct RNG {
    var s: UInt64
    mutating func next() -> Float {
        s ^= s << 13
        s ^= s >> 7
        s ^= s << 17
        return Float(s & 0xFFFFF) / Float(0xFFFFF)
    }
}

// MARK: - Files

func loadPhoto(_ path: String, maxLong: Int = 2600) -> CGImage {
    let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil)!
    let opts: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: maxLong,
    ]
    let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)!
    return Bitmap(cg).cg
}

func jpeg(_ cg: CGImage, quality: CGFloat = 0.92) -> Data {
    let data = NSMutableData()
    let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    CGImageDestinationFinalize(dest)
    return data as Data
}

func save(_ cg: CGImage, _ dir: String, _ name: String, quality: CGFloat = 0.9) {
    try? jpeg(cg, quality: quality).write(to: URL(fileURLWithPath: "\(dir)/\(name).jpg"))
}

/// The .json file beside a photo. The format is at the top of this file.
struct PhotoNotes: Decodable {
    var seed: [Float]?
    var wheels: [[Float]]?
    var calipers: [[Float]]?
    var wing: [[Float]]?
    /// Vision can merge a car with the one behind it. This polygon cuts the neighbor out of the ground truth.
    var notCar: [[Float]]?
}

func notes(for photo: String) -> PhotoNotes {
    let url = URL(fileURLWithPath: photo).deletingPathExtension().appendingPathExtension("json")
    guard let d = try? Data(contentsOf: url), let n = try? JSONDecoder().decode(PhotoNotes.self, from: d) else { return PhotoNotes() }
    return n
}

// MARK: - Vision

func visionInstances(_ cg: CGImage) -> [Mask] {
    let req = VNGenerateForegroundInstanceMaskRequest()
    let handler = VNImageRequestHandler(cgImage: cg, options: [:])
    guard (try? handler.perform([req])) != nil, let obs = req.results?.first else { return [] }
    var out: [Mask] = []
    for idx in obs.allInstances {
        guard let buf = try? obs.generateScaledMaskForImage(forInstances: IndexSet(integer: idx), from: handler) else { continue }
        CVPixelBufferLockBaseAddress(buf, .readOnly)
        let W = CVPixelBufferGetWidth(buf), H = CVPixelBufferGetHeight(buf), row = CVPixelBufferGetBytesPerRow(buf)
        let base = CVPixelBufferGetBaseAddress(buf)!
        var m = Mask(w: W, h: H)
        for y in 0..<H {
            let p = base.advanced(by: y * row).assumingMemoryBound(to: Float32.self)
            for x in 0..<W { m.v[y * W + x] = p[x] }
        }
        CVPixelBufferUnlockBaseAddress(buf, .readOnly)
        out.append(m.resized(cg.width, cg.height))
    }
    return out
}

/// The instance holding the seed point, or the biggest one.
func targetCar(_ instances: [Mask], seed: [Float]?) -> Mask? {
    if let seed, let first = instances.first {
        let i = min(Int(seed[1] * Float(first.h)), first.h - 1) * first.w + min(Int(seed[0] * Float(first.w)), first.w - 1)
        if let hit = instances.first(where: { $0.v[i] > 0.5 }) { return hit.thresholded() }
    }
    return instances.max { $0.count() < $1.count() }?.thresholded()
}

// MARK: - Fake AI: the edit itself

func ellipseMask(_ e: [Float], w: Int, h: Int, grow: Float = 1) -> Mask {
    var m = Mask(w: w, h: h)
    let cx = e[0] * Float(w), cy = e[1] * Float(h), rx = e[2] * Float(w) * grow, ry = e[3] * Float(h) * grow
    for y in max(0, Int(cy - ry))...min(h - 1, Int(cy + ry)) {
        for x in max(0, Int(cx - rx))...min(w - 1, Int(cx + rx)) {
            let dx = (Float(x) - cx) / rx, dy = (Float(y) - cy) / ry
            if dx * dx + dy * dy <= 1 { m.v[y * w + x] = 1 }
        }
    }
    return m
}

func polygonMask(_ pts: [[Float]], w: Int, h: Int) -> Mask {
    var m = Mask(w: w, h: h)
    let p = pts.map { (x: $0[0] * Float(w), y: $0[1] * Float(h)) }
    for y in 0..<h {
        let fy = Float(y) + 0.5
        var xs: [Float] = []
        for i in p.indices {
            let a = p[i], b = p[(i + 1) % p.count]
            if (a.y <= fy && b.y > fy) || (b.y <= fy && a.y > fy) {
                xs.append(a.x + (fy - a.y) / (b.y - a.y) * (b.x - a.x))
            }
        }
        xs.sort()
        var i = 0
        while i + 1 < xs.count {
            for x in max(0, Int(xs[i]))...min(w - 1, max(0, Int(xs[i + 1]))) { m.v[y * w + x] = 1 }
            i += 2
        }
    }
    return m
}

func yiq(_ r: Float, _ g: Float, _ b: Float) -> (Float, Float, Float) {
    (0.299 * r + 0.587 * g + 0.114 * b, 0.596 * r - 0.274 * g - 0.322 * b, 0.211 * r - 0.523 * g + 0.312 * b)
}

func rgb(_ y: Float, _ i: Float, _ q: Float) -> (Float, Float, Float) {
    (y + 0.956 * i + 0.621 * q, y - 0.272 * i - 0.647 * q, y - 1.106 * i + 1.703 * q)
}

@inline(__always) func clamp8(_ v: Float) -> UInt8 { UInt8(max(0, min(255, v.rounded()))) }

func setRGB(_ b: inout Bitmap, _ i: Int, _ c: (Float, Float, Float)) {
    b.px[i * 4] = clamp8(c.0)
    b.px[i * 4 + 1] = clamp8(c.1)
    b.px[i * 4 + 2] = clamp8(c.2)
}

/// Pixels of the car removed, with the surroundings dragged in from both sides. A crude clean plate.
func cleanPlate(_ o: Bitmap, car: Mask) -> Bitmap {
    var out = o
    let wide = car.dilated(max(2, o.w / 300))
    for y in 0..<o.h {
        var x = 0
        while x < o.w {
            if wide.v[y * o.w + x] > 0.5 {
                var e = x
                while e < o.w && wide.v[y * o.w + e] > 0.5 { e += 1 }
                let lc = x > 0 ? (y * o.w + x - 1) : (y * o.w + min(e, o.w - 1))
                let rc = e < o.w ? (y * o.w + e) : lc
                for k in x..<e {
                    let a = Float(k - x + 1) / Float(e - x + 1)
                    for c in 0..<3 {
                        out.px[(y * o.w + k) * 4 + c] = clamp8(Float(o.px[lc * 4 + c]) * (1 - a) + Float(o.px[rc * 4 + c]) * a)
                    }
                }
                x = e
            } else {
                x += 1
            }
        }
    }
    return out
}

struct FakeEdit {
    var image: Bitmap
    /// Where the edit really changed the picture. The final image must take these pixels from the AI.
    var changed: Mask
    /// Ground the edit darkens with a new shadow. The texture there must stay the photo's.
    var shadow: Mask
    var instruction: String
}

func fakeEdit(kind: String, photo o: Bitmap, car: Mask, notes n: PhotoNotes) -> FakeEdit {
    let w = o.w, h = o.h
    var e = o
    var changed = Mask(w: w, h: h)
    var shadow = Mask(w: w, h: h)
    var instruction = ""

    // New shadow: a soft darkening of the ground just under the car.
    func addShadow(_ strength: Float) {
        let reach = Int(Float(h) * 0.05)
        var below = Mask(w: w, h: h)
        for x in 0..<w {
            var bottom = -1
            for y in stride(from: h - 1, through: 0, by: -1) where car.v[y * w + x] > 0.5 {
                bottom = y
                break
            }
            guard bottom >= 0 else { continue }
            for y in bottom..<min(h, bottom + reach) {
                below.v[y * w + x] = 1 - Float(y - bottom) / Float(reach)
            }
        }
        let soft = boxBlur(below.v, w: w, h: h, radius: max(2, w / 200))
        for i in soft.indices where car.v[i] < 0.5 && soft[i] > 0.02 {
            let k = 1 - strength * soft[i]
            setRGB(&e, i, (Float(e.px[i * 4]) * k, Float(e.px[i * 4 + 1]) * k, Float(e.px[i * 4 + 2]) * k))
            if soft[i] > 0.08 { shadow.v[i] = 1 }
        }
    }

    switch kind {
    case "paint":
        instruction = "Wrap every painted body panel in satin Nardo Grey. Finish: satin."
        for i in car.v.indices where car.v[i] > 0.5 {
            let (y, _, _) = yiq(Float(o.px[i * 4]), Float(o.px[i * 4 + 1]), Float(o.px[i * 4 + 2]))
            let ny = y * 1.35 + 62
            setRGB(&e, i, rgb(ny, -2, 1))
        }
        changed = car
    case "wheels":
        instruction = "Replace all the wheels with gloss black mesh wheels."
        for spec in n.wheels ?? [] {
            let m = ellipseMask(spec, w: w, h: h)
            let cx = spec[0] * Float(w), cy = spec[1] * Float(h)
            for i in m.v.indices where m.v[i] > 0.5 {
                let x = Float(i % w) - cx, y = Float(i / w) - cy
                let ang = atan2(y, x)
                let rr = sqrt(x * x + y * y)
                let spoke = 0.5 + 0.5 * sin(ang * 10) * sin(rr * 0.28)
                let v = 14 + 46 * spoke
                setRGB(&e, i, (v, v, v * 1.02))
            }
            changed = changed.union(m)
        }
    case "calipers":
        instruction = "Paint the brake calipers bright red."
        for spec in n.calipers ?? [] {
            let m = ellipseMask(spec, w: w, h: h)
            for i in m.v.indices where m.v[i] > 0.5 {
                let (y, _, _) = yiq(Float(o.px[i * 4]), Float(o.px[i * 4 + 1]), Float(o.px[i * 4 + 2]))
                let v = 0.45 + y / 255 * 0.6
                setRGB(&e, i, (225 * v, 22 * v, 30 * v))
            }
            changed = changed.union(m)
        }
    case "wing":
        instruction = "Add to the car: A large GT wing on swan-neck mounts on the trunk. Material for the new parts: carbon fiber."
        let m = polygonMask(n.wing ?? [], w: w, h: h)
        for i in m.v.indices where m.v[i] > 0.5 {
            let x = i % w, y = i / w
            let weave = ((x / 3 + y / 3) % 2 == 0) ? Float(30) : Float(22)
            setRGB(&e, i, (weave, weave, weave + 2))
        }
        changed = m
    case "lower":
        instruction = "Lower the car's body by about two inches on coilovers, leaving a small even gap between the tires and fender arches."
        let plate = cleanPlate(o, car: car)
        let drop = max(2, Int(Float(h) * 0.012))
        var wheels = Mask(w: w, h: h)
        for spec in n.wheels ?? [] { wheels = wheels.union(ellipseMask(spec, w: w, h: h, grow: 1.28)) }
        var moved = Mask(w: w, h: h)
        for i in car.v.indices where car.v[i] > 0.5 { setRGB(&e, i, (Float(plate.px[i * 4]), Float(plate.px[i * 4 + 1]), Float(plate.px[i * 4 + 2]))) }
        for y in stride(from: h - 1, through: 0, by: -1) {
            for x in 0..<w where car.v[y * w + x] > 0.5 {
                let ny = y + drop
                guard ny < h else { continue }
                let from = (y * w + x) * 4
                setRGB(&e, ny * w + x, (Float(o.px[from]), Float(o.px[from + 1]), Float(o.px[from + 2])))
                moved.v[ny * w + x] = 1
            }
        }
        // The wheels stay put on the ground, drawn over the dropped body.
        for i in wheels.v.indices where wheels.v[i] > 0.5 {
            setRGB(&e, i, (Float(o.px[i * 4]), Float(o.px[i * 4 + 1]), Float(o.px[i * 4 + 2])))
        }
        changed = car.union(moved)
        addShadow(0.22)
    case "wide":
        instruction = "Add to the car: A bolt-on widebody kit: wider fender flares at all four corners with exposed rivets, and wheels pushed out to fill them. Material for the new parts: carbon fiber."
        var sum: Float = 0, cnt: Float = 0
        for i in car.v.indices where car.v[i] > 0.5 {
            sum += Float(i % w)
            cnt += 1
        }
        let cx = sum / max(cnt, 1)
        let k: Float = 1.03
        var grown = Mask(w: w, h: h)
        for y in 0..<h {
            for x in 0..<w {
                let sx = cx + (Float(x) - cx) / k
                let ix = min(max(Int(sx), 0), w - 1)
                if car.v[y * w + ix] > 0.5 {
                    setRGB(&e, y * w + x, (o.sample(sx, Float(y), 0), o.sample(sx, Float(y), 1), o.sample(sx, Float(y), 2)))
                    grown.v[y * w + x] = 1
                }
            }
        }
        changed = car.union(grown)
        addShadow(0.15)
    case "glow":
        // A bright new reflection on the ground. Shading has to be able to brighten too.
        instruction = "Wrap every painted body panel in satin Nardo Grey. Finish: satin."
        addShadow(-0.25)
    case "none":
        // The model changed nothing and only redrew the frame. The final picture should be the photo.
        instruction = "Replace all the wheels with gloss black mesh wheels."
    default:
        fatalError("unknown kind \(kind)")
    }
    return FakeEdit(image: e, changed: changed, shadow: shadow, instruction: instruction)
}

// MARK: - Fake AI: what a generative model does to the whole frame

struct Severity {
    var warp: Float       // peak local drift in pixels at 1024 long
    var keepDetail: Float // share of the photo's fine detail that survives
    var noise: Float      // invented texture, in 8-bit levels
    var lightWobble: Float
    var gains: (Float, Float, Float)
    var contrast: Float
    var shift: (Float, Float) // whole-frame shift, fraction of size
    var zoom: Float
    /// Extra shift of the car against the background, fraction of size.
    var carDrift: (Float, Float) = (0, 0)

    static func named(_ s: String) -> Severity {
        switch s {
        case "mild": return Severity(warp: 0.5, keepDetail: 0.7, noise: 1.5, lightWobble: 0.006, gains: (1.01, 1.005, 0.995), contrast: 1.01, shift: (0.001, -0.001), zoom: 1.003)
        case "drift": return Severity(warp: 1.5, keepDetail: 0.4, noise: 2.5, lightWobble: 0.012, gains: (1.025, 1.01, 0.985), contrast: 1.03, shift: (-0.004, 0.003), zoom: 1.008, carDrift: (0.008, -0.005))
        case "wild": return Severity(warp: 2.0, keepDetail: 0.3, noise: 3, lightWobble: 0.02, gains: (1.06, 1.03, 0.96), contrast: 1.08, shift: (-0.03, 0.025), zoom: 1.04)
        case "hard": return Severity(warp: 3.0, keepDetail: 0.2, noise: 4, lightWobble: 0.025, gains: (1.04, 1.02, 0.97), contrast: 1.05, shift: (-0.006, 0.005), zoom: 1.012)
        default: return Severity(warp: 1.5, keepDetail: 0.4, noise: 2.5, lightWobble: 0.012, gains: (1.025, 1.01, 0.985), contrast: 1.03, shift: (-0.004, 0.003), zoom: 1.008)
        }
    }
}

func fakeRerender(_ src: Bitmap, sev: Severity, outW: Int, outH: Int, carSoft: [Float]? = nil) -> Bitmap {
    let w = src.w, h = src.h
    let scale = Float(max(w, h)) / 1024
    var rng = RNG(s: 0x9E3779B97F4A7C15)

    // Local drift plus a small overall shift and zoom.
    var warped = [Float](repeating: 0, count: w * h * 3)
    let amp = sev.warp * scale
    let (cxf, cyf) = (Float(w) / 2, Float(h) / 2)
    for y in 0..<h {
        for x in 0..<w {
            let fx = Float(x), fy = Float(y)
            let dx = amp * (0.6 * sin(fx * 0.0071 / scale + fy * 0.0043 / scale + 1.3) + 0.4 * sin(fx * 0.019 / scale - fy * 0.013 / scale + 0.4))
            let dy = amp * (0.6 * sin(fx * 0.0053 / scale - fy * 0.0067 / scale + 2.1) + 0.4 * sin(fx * 0.017 / scale + fy * 0.021 / scale + 3.3))
            let onCar = carSoft?[y * w + x] ?? 0
            let sx = cxf + (fx - cxf) / sev.zoom + dx + (sev.shift.0 + onCar * sev.carDrift.0) * Float(w)
            let sy = cyf + (fy - cyf) / sev.zoom + dy + (sev.shift.1 + onCar * sev.carDrift.1) * Float(h)
            for c in 0..<3 { warped[(y * w + x) * 3 + c] = src.sample(sx, sy, c) }
        }
    }

    // The model keeps broad shapes and invents the fine texture.
    var channels = [[Float]](repeating: [Float](repeating: 0, count: w * h), count: 3)
    for i in 0..<(w * h) { for c in 0..<3 { channels[c][i] = warped[i * 3 + c] } }
    var noise = [Float](repeating: 0, count: w * h)
    for i in noise.indices { noise[i] = rng.next() - 0.5 }
    noise = boxBlur(noise, w: w, h: h, radius: max(1, Int(scale)))
    let rms = sqrt(noise.reduce(0) { $0 + $1 * $1 } / Float(noise.count))
    let k = sev.noise / max(rms, 1e-6)
    var slow = [Float](repeating: 0, count: w * h)
    for i in slow.indices { slow[i] = rng.next() - 0.5 }
    slow = boxBlur(slow, w: w, h: h, radius: Int(40 * scale))
    let slowRms = sqrt(slow.reduce(0) { $0 + $1 * $1 } / Float(slow.count))
    let slowK = sev.lightWobble / max(slowRms, 1e-6)

    var out = Bitmap(w: w, h: h)
    let gains = [sev.gains.0, sev.gains.1, sev.gains.2]
    for c in 0..<3 {
        let low = boxBlur(channels[c], w: w, h: h, radius: max(1, Int(scale)))
        for i in 0..<(w * h) {
            var v = low[i] + (channels[c][i] - low[i]) * sev.keepDetail + noise[i] * k
            v *= 1 + slow[i] * slowK
            v = (v - 128) * sev.contrast + 128
            v *= gains[c]
            out.px[i * 4 + c] = clamp8(v)
        }
    }
    return Bitmap(out.cg, w: outW, h: outH)
}

// MARK: - Measuring

func pct(_ a: Int, _ b: Int) -> Double { b > 0 ? 100 * Double(a) / Double(b) : 0 }

@inline(__always) func maxDiff(_ a: Bitmap, _ b: Bitmap, _ i: Int) -> Int {
    max(abs(Int(a.px[i * 4]) - Int(b.px[i * 4])), abs(Int(a.px[i * 4 + 1]) - Int(b.px[i * 4 + 1])), abs(Int(a.px[i * 4 + 2]) - Int(b.px[i * 4 + 2])))
}

func luma(_ b: Bitmap) -> [Float] {
    var o = [Float](repeating: 0, count: b.w * b.h)
    for i in o.indices { o[i] = 0.299 * Float(b.px[i * 4]) + 0.587 * Float(b.px[i * 4 + 1]) + 0.114 * Float(b.px[i * 4 + 2]) }
    return o
}

/// How much of the photo's fine texture survives in a region. 1 is untouched, 0 is unrelated.
func textureMatch(_ a: Bitmap, _ b: Bitmap, region: Mask) -> Double {
    let la = luma(a), lb = luma(b)
    let ba = boxBlur(la, w: a.w, h: a.h, radius: 2), bb = boxBlur(lb, w: a.w, h: a.h, radius: 2)
    var sab: Double = 0, saa: Double = 0, sbb: Double = 0
    for i in la.indices where region.v[i] > 0.5 {
        let x = Double(la[i] - ba[i]), y = Double(lb[i] - bb[i])
        sab += x * y
        saa += x * x
        sbb += y * y
    }
    return saa > 0 && sbb > 0 ? sab / (saa * sbb).squareRoot() : 1
}

func diffImage(_ a: Bitmap, _ b: Bitmap, gain: Int = 16) -> Bitmap {
    var d = Bitmap(w: a.w, h: a.h)
    for i in 0..<(a.w * a.h) {
        for c in 0..<3 {
            d.px[i * 4 + c] = UInt8(min(255, abs(Int(a.px[i * 4 + c]) - Int(b.px[i * 4 + c])) * gain))
        }
    }
    return d
}

func resizeLikeCompositor(_ cg: CGImage, _ W: Int, _ H: Int) -> Bitmap {
    let ci = Compositor.resize(CIImage(cgImage: cg), to: CGSize(width: W, height: H))
    return Bitmap(Compositor.context.createCGImage(ci, from: CGRect(x: 0, y: 0, width: W, height: H))!)
}

// MARK: - The real pipeline's steps, in the same order as RenderPipeline.run

struct Prepared {
    let photo: CGImage
    let aspect: (name: String, ratio: CGFloat)
    let crop: CGRect
}

func prepare(_ path: String) -> Prepared {
    let photo = loadPhoto(path)
    let aspect = RenderFraming.nearestAspect(CGSize(width: photo.width, height: photo.height))
    return Prepared(photo: photo, aspect: aspect, crop: RenderFraming.padded(photo, ratio: aspect.ratio).crop)
}

func unframe(_ raw: CGImage, _ p: Prepared) -> CGImage {
    let back = RenderFraming.cropBack(raw, to: p.crop)
    return RenderFraming.matchShape(back, to: CGSize(width: p.photo.width, height: p.photo.height))
}

func saveResults(photo: CGImage, ai: CGImage, result: CGImage, diff: Bitmap, mask: CIImage?, _ dir: String) {
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    save(photo, dir, "1-photo")
    save(ai, dir, "2-ai")
    save(result, dir, "3-final")
    save(diff.cg, dir, "4-diff16")
    if let mask, let cg = Compositor.context.createCGImage(mask, from: mask.extent) { save(cg, dir, "5-mask") }
}

func writeSummary(_ dict: [String: Any], _ dir: String) {
    let data = try! JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys, .prettyPrinted])
    try? data.write(to: URL(fileURLWithPath: "\(dir)/metrics.json"))
    print(String(data: try! JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]), encoding: .utf8)!)
}

/// Output size Google documents for the first-choice model at 1K.
func outputSize(aspect: String) -> (Int, Int) {
    switch aspect {
    case "1:1": return (1024, 1024)
    case "2:3": return (848, 1264)
    case "3:2": return (1264, 848)
    case "3:4": return (896, 1200)
    case "4:3": return (1200, 896)
    case "4:5": return (928, 1152)
    case "5:4": return (1152, 928)
    case "9:16": return (768, 1376)
    case "16:9": return (1376, 768)
    case "21:9": return (1584, 672)
    default: return (1024, 1024)
    }
}

// MARK: - Request reading

/// Every preset wording in the app, with what should fire for it. kind, then the guidance lines:
/// r reflections, p painted panels only, w wheels, h ride height, b body parts, t tint.
func runPromptTable() -> Bool {
    let table: [(String, String, String)] = [
        ("Wrap every painted body panel in satin Nardo Grey. Finish: satin.", "whole", "rp"),
        ("Wrap every painted body panel in chrome Liquid Silver. Finish: chrome.", "whole", "rp"),
        ("Change only the roof panel to gloss Jet Black. The rest of the car keeps its current paint.", "part", "r"),
        ("Change only the hood to matte Jet Black. The rest of the car keeps its current paint.", "part", "r"),
        ("Change only the mirror caps to gloss Rosso Red. The rest of the car keeps its current paint.", "part", "r"),
        ("Replace all the wheels with gloss black mesh wheels.", "part", "w"),
        ("Replace all the wheels with satin bronze deep dish wheels. Make them 2 inch larger in diameter than the current wheels, with a lower profile tire so the overall tire height stays the same.", "part", "w"),
        ("Lower the car's body by about one inch. Reduce the gap between the tires and fender arches evenly at all corners.", "reshape", "h"),
        ("Lower the car's body by about two inches on coilovers, leaving a small even gap between the tires and fender arches.", "reshape", "h"),
        ("Slam the car: lower the body until the fender lips sit right at the top of the tires, with no arch gap, as on air suspension. Keep the wheels on the ground.", "reshape", "h"),
        ("Give the car flush fitment: push the wheels out so the outer wheel face sits flush with the fender lips at all corners, with a small drop in ride height.", "reshape", "h"),
        ("Lift the vehicle about two inches with a leveling kit and slightly taller all-terrain tires.", "reshape", "h"),
        ("Lift the vehicle about four inches on an off-road suspension kit with large all-terrain tires that fill the arches.", "reshape", "h"),
        ("Add to the car: A low front lip splitter fitted under the front bumper. Material for the new parts: carbon fiber.", "part", "b"),
        ("Add to the car: Side skirt extensions along both rocker panels. Material for the new parts: gloss black.", "part", "b"),
        ("Add to the car: A rear diffuser with vertical fins under the rear bumper. Material for the new parts: body color.", "part", "b"),
        ("Add to the car: A subtle ducktail spoiler on the trunk lid. Material for the new parts: carbon fiber.", "part", "b"),
        ("Add to the car: A large GT wing on swan-neck mounts on the trunk. Material for the new parts: carbon fiber.", "part", "b"),
        ("Add to the car: A vented performance hood with heat extractors, replacing the stock hood. Material for the new parts: carbon fiber.", "part", "b"),
        ("Add to the car: A bolt-on widebody kit: wider fender flares at all four corners with exposed rivets, and wheels pushed out to fill them. Material for the new parts: carbon fiber.", "reshape", "b"),
        ("Tint all side and rear windows to a very dark 5 percent limo tint.", "part", "t"),
        ("Tint all side and rear windows to a medium 35 percent tint.", "part", "t"),
        ("Darken the taillight lenses with a smoked tint film.", "part", "t"),
        ("Give the fog lights a yellow selective tint.", "part", "t"),
        ("Black out all chrome trim, window surrounds and grille surrounds in gloss black.", "part", ""),
        ("Change the badges and emblems to gloss black.", "part", ""),
        ("Remove the badges and emblems from the body panels, leaving clean smooth paint.", "part", ""),
        ("Paint the brake calipers bright red.", "part", ""),
        ("Add twin center racing stripes running over the hood, roof and trunk in a color that contrasts with the paint.", "part", "r"),
        ("Wrap the roof panel in gloss black for a two-tone look.", "part", "r"),
        // Free text the chat might write.
        ("Paint it red.", "whole", "rp"),
        ("Make it matte black.", "whole", "rp"),
        ("Wrap all painted body panels in satin midnight purple.", "whole", "rp"),
        ("Respray the car in Miami Blue and keep the wheels.", "whole", "rp"),
        ("Paint it red with bronze wheels.", "whole", "rpw"),
        ("Drop it two inches.", "reshape", "h"),
        ("Make it look aggressive.", "unknown", ""),
    ]
    let marks: [(String, String)] = [("Paint is about reflections", "r"), ("Change only painted panels", "p"), ("New wheels must", "w"),
                                     ("Ride height changes", "h"), ("New body parts", "b"), ("Tinted glass", "t")]
    var ok = true
    for (text, wantKind, wantLines) in table {
        let kind: String
        switch EditPrompt.kind(of: text) {
        case .wholeCar: kind = "whole"
        case .reshape: kind = "reshape"
        case .part: kind = "part"
        case .unknown: kind = "unknown"
        }
        let g = EditPrompt.guidance(for: text)
        let lines = marks.filter { g.contains($0.0) }.map(\.1).joined()
        let good = kind == wantKind && lines == wantLines
        if !good { ok = false }
        print(good ? "ok  " : "FAIL", kind, "[\(lines)]", good ? "" : "want \(wantKind) [\(wantLines)]", String(text.prefix(70)))
    }
    print(ok ? "all \(table.count) ok" : "MISMATCHES")
    return ok
}

// MARK: - Commands

func runInstances(photoPath: String, dir: String) {
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let cg = loadPhoto(photoPath)
    let inst = visionInstances(cg)
    print("photo", cg.width, cg.height, "instances", inst.count)
    let colors: [(UInt8, UInt8, UInt8)] = [(255, 80, 80), (80, 220, 90), (90, 140, 255), (250, 210, 60), (230, 90, 230), (80, 230, 230)]
    var map = Bitmap(cg)
    let total = cg.width * cg.height
    for (n, m) in inst.enumerated() {
        let c = colors[n % colors.count]
        print(" instance", n, String(format: "%.1f%%", pct(m.count(), total)))
        for i in m.v.indices where m.v[i] > 0.5 {
            map.px[i * 4] = UInt8((Int(map.px[i * 4]) + Int(c.0)) / 2)
            map.px[i * 4 + 1] = UInt8((Int(map.px[i * 4 + 1]) + Int(c.1)) / 2)
            map.px[i * 4 + 2] = UInt8((Int(map.px[i * 4 + 2]) + Int(c.2)) / 2)
        }
    }
    save(map.cg, dir, "instances")
}

func runSim(photoPath: String, kind: String, severity: String, dir: String) {
    let n = notes(for: photoPath)
    let p = prepare(photoPath)
    let O = Bitmap(p.photo)
    let inst = visionInstances(p.photo)
    var car = targetCar(inst, seed: n.seed) ?? Mask(w: O.w, h: O.h)
    if let cut = n.notCar { car = car.minus(polygonMask(cut, w: car.w, h: car.h)) }

    let edit = fakeEdit(kind: kind, photo: O, car: car, notes: n)
    let sev = Severity.named(severity)
    // The fake model sees the padded frame, as the real one would.
    let padEdit = RenderFraming.padded(edit.image.cg, ratio: p.aspect.ratio)
    let k = Int(ProcessInfo.processInfo.environment["OUTPUT_K"] ?? "") ?? 1
    let (outW, outH) = { let s = outputSize(aspect: p.aspect.name); return (s.0 * k, s.1 * k) }()
    var carSoft: [Float]?
    if sev.carDrift != (0, 0) {
        let pw = padEdit.image.width, ph = padEdit.image.height
        let left = Int(padEdit.crop.minX * CGFloat(pw)), top = Int(padEdit.crop.minY * CGFloat(ph))
        var m = [Float](repeating: 0, count: pw * ph)
        for y in 0..<car.h {
            for x in 0..<car.w where car.v[y * car.w + x] > 0.5 { m[(y + top) * pw + x + left] = 1 }
        }
        carSoft = boxBlur(m, w: pw, h: ph, radius: 3)
    }
    let raw = fakeRerender(Bitmap(padEdit.image), sev: sev, outW: outW, outH: outH, carSoft: carSoft)
    let cleaned = unframe(raw.cg, p)

    let scope: EditScope = .car
    var capturedMask: CIImage?
    Compositor.debugMask = { capturedMask = $0 }
    let t0 = Date()
    let result = Compositor.composite(original: p.photo, edited: cleaned, scope: scope, instruction: edit.instruction)
    let took = Date().timeIntervalSince(t0)

    // Everything is judged at the size the compositor chose, against the photo at that size.
    let W = result.image.width, H = result.image.height
    let final = Bitmap(result.image)
    let photo = resizeLikeCompositor(p.photo, W, H)
    let truthEdit = resizeLikeCompositor(edit.image.cg, W, H)
    let aiFull = resizeLikeCompositor(cleaned, W, H)
    let long = max(W, H)

    let carM = car.resized(W, H).thresholded()
    let changed = edit.changed.resized(W, H).thresholded()
    let shadow = edit.shadow.resized(W, H).thresholded()
    let touched = carM.union(changed)

    // Far surroundings: must be the photo, exactly.
    let nearBand = touched.dilated(Int(Float(long) * 0.07))
    var farTotal = 0, farExact = 0, farClose = 0, rawClose = 0
    for i in nearBand.v.indices where nearBand.v[i] < 0.5 {
        farTotal += 1
        let d = maxDiff(final, photo, i)
        if d <= 1 { farExact += 1 }
        if d <= 4 { farClose += 1 }
        if maxDiff(aiFull, photo, i) <= 4 { rawClose += 1 }
    }

    // Ground beside the car: keeps the photo's texture.
    let touchedWide = touched.dilated(Int(Float(long) * 0.012))
    let band = touched.dilated(Int(Float(long) * 0.05)).minus(touchedWide)
    var bandTotal = 0, bandClose = 0
    for i in band.v.indices where band.v[i] > 0.5 {
        bandTotal += 1
        if maxDiff(final, photo, i) <= 4 { bandClose += 1 }
    }
    let bandTexture = textureMatch(final, photo, region: band)
    let bandTextureRaw = textureMatch(aiFull, photo, region: band)

    // The rest of the car, for edits to one part: should still be the photo.
    let changedWide = changed.dilated(Int(Float(long) * 0.012))
    let restOfCar = carM.eroded(Int(Float(long) * 0.006)).minus(changedWide)
    var restTotal = 0, restClose = 0
    for i in restOfCar.v.indices where restOfCar.v[i] > 0.5 {
        restTotal += 1
        if maxDiff(final, photo, i) <= 4 { restClose += 1 }
    }
    let restTexture = restTotal > 0 ? textureMatch(final, photo, region: restOfCar) : 1

    // The edit itself: did it make it into the final picture?
    let inner = changed.eroded(Int(Float(long) * 0.004))
    var editTotal = 0, editKept = 0
    let lumaEdit = boxBlur(luma(truthEdit), w: W, h: H, radius: 3)
    let lumaPhoto = boxBlur(luma(photo), w: W, h: H, radius: 3)
    let lumaFinal = boxBlur(luma(final), w: W, h: H, radius: 3)
    for i in inner.v.indices where inner.v[i] > 0.5 {
        let want = abs(lumaEdit[i] - lumaPhoto[i])
        guard want > 14 else { continue }
        editTotal += 1
        if abs(lumaFinal[i] - lumaEdit[i]) < want * 0.5 { editKept += 1 }
    }

    // New shadow: darker than the photo, same texture.
    var shadowDark: Double = 0
    if shadow.count() > 0 {
        var sum: Float = 0, cnt: Float = 0, want: Float = 0
        for i in shadow.v.indices where shadow.v[i] > 0.5 && touchedWide.v[i] < 0.5 {
            sum += lumaFinal[i] - lumaPhoto[i]
            want += lumaEdit[i] - lumaPhoto[i]
            cnt += 1
        }
        shadowDark = cnt > 0 && abs(want) > 0 ? Double(sum / want) : 0
    }

    saveResults(photo: p.photo, ai: cleaned, result: result.image, diff: diffImage(final, photo), mask: capturedMask, dir)
    writeSummary([
        "kind": kind, "severity": severity, "seconds": (took * 100).rounded() / 100,
        "size": "\(W)x\(H)", "aligned": result.aligned, "changedRead": (result.changed * 1000).rounded() / 1000,
        "farIdentical": (pct(farExact, farTotal) * 10).rounded() / 10,
        "farClose": (pct(farClose, farTotal) * 10).rounded() / 10,
        "farCloseRawAI": (pct(rawClose, farTotal) * 10).rounded() / 10,
        "groundClose": (pct(bandClose, bandTotal) * 10).rounded() / 10,
        "groundTexture": (bandTexture * 100).rounded() / 100,
        "groundTextureRawAI": (bandTextureRaw * 100).rounded() / 100,
        "restOfCarClose": (pct(restClose, restTotal) * 10).rounded() / 10,
        "restOfCarTexture": (restTexture * 100).rounded() / 100,
        "editKept": (pct(editKept, editTotal) * 10).rounded() / 10,
        "shadowKept": (shadowDark * 100).rounded() / 100,
    ], dir)
}

func runCompose(photoPath: String, editedPath: String, scope: EditScope, instruction: String, dir: String) {
    let original = loadPhoto(photoPath)
    // The edit was made from the photo as it is, so there is no padding to undo.
    let edited = RenderFraming.matchShape(loadPhoto(editedPath, maxLong: 5000), to: CGSize(width: original.width, height: original.height))
    var capturedMask: CIImage?
    Compositor.debugMask = { capturedMask = $0 }
    let result = Compositor.composite(original: original, edited: edited, scope: scope, instruction: instruction)

    let W = result.image.width, H = result.image.height
    let final = Bitmap(result.image)
    let photo = resizeLikeCompositor(original, W, H)
    let aiFull = resizeLikeCompositor(edited, W, H)
    var metrics: [String: Any] = [
        "request": instruction, "size": "\(W)x\(H)", "aligned": result.aligned,
        "changedRead": (result.changed * 1000).rounded() / 1000,
        "backgroundDrift": (result.backgroundDrift * 10).rounded() / 10,
    ]
    // Far surroundings, in the finished picture and in the AI's answer: identical means within 1 level of 255.
    if let car = targetCar(visionInstances(original), seed: notes(for: photoPath).seed) {
        let near = car.resized(W, H).thresholded().dilated(Int(Float(max(W, H)) * 0.07))
        var total = 0, exact = 0, close = 0, rawExact = 0, rawClose = 0
        for i in near.v.indices where near.v[i] < 0.5 {
            total += 1
            let d = maxDiff(final, photo, i), r = maxDiff(aiFull, photo, i)
            if d <= 1 { exact += 1 }
            if d <= 4 { close += 1 }
            if r <= 1 { rawExact += 1 }
            if r <= 4 { rawClose += 1 }
        }
        metrics["farIdentical"] = (pct(exact, total) * 10).rounded() / 10
        metrics["farClose"] = (pct(close, total) * 10).rounded() / 10
        metrics["farIdenticalRawAI"] = (pct(rawExact, total) * 10).rounded() / 10
        metrics["farCloseRawAI"] = (pct(rawClose, total) * 10).rounded() / 10
    }
    saveResults(photo: original, ai: edited, result: result.image, diff: diffImage(final, photo), mask: capturedMask, dir)
    writeSummary(metrics, dir)
}

// MARK: - Entry

func usage() -> Never {
    print("usage: compositor_bench prompts")
    print("       compositor_bench printprompt <car or \"\"> <car|scene> <request>")
    print("       compositor_bench instances <photo> <outdir>")
    print("       compositor_bench sim <photo> <kind> <severity> <outdir>")
    print("       compositor_bench compose <photo> <edited> <car|scene> <request> <outdir>")
    exit(2)
}

let args = CommandLine.arguments
let command = args.count > 1 ? args[1] : ""
switch (command, args.count) {
case ("prompts", 2):
    exit(runPromptTable() ? 0 : 1)
case ("printprompt", 5):
    print(EditPrompt.make(instruction: args[4], car: args[2].isEmpty ? nil : Car(fullName: args[2]), scope: EditScope(rawValue: args[3]) ?? .car))
case ("instances", 4):
    runInstances(photoPath: args[2], dir: args[3])
case ("sim", 6):
    runSim(photoPath: args[2], kind: args[3], severity: args[4], dir: args[5])
case ("compose", 7):
    runCompose(photoPath: args[2], editedPath: args[3], scope: EditScope(rawValue: args[4]) ?? .car, instruction: args[5], dir: args[6])
default:
    usage()
}
