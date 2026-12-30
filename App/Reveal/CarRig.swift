import SceneKit
import simd
import CoreGraphics
import ImageIO
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// MARK: - Procedural textures

enum CarTextures {
    /// Draws into a fresh bitmap and returns a CGImage. Origin is top-left (v grows downward), same as SceneKit texture space.
    static func draw(width: Int, height: Int, opaque: Bool = true, _ body: (CGContext) -> Void) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let info = opaque ? CGImageAlphaInfo.noneSkipLast.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: info)!
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setAllowsAntialiasing(true)
        body(ctx)
        return ctx.makeImage()!
    }

    /// Dark studio: long softboxes for clean reflections, cold rim strips on the sides.
    static func studioEnvironment() -> CGImage {
        let w = 1024, h = 512
        return draw(width: w, height: h) { c in
            c.setFillColor(CGColor(srgbRed: 0.004, green: 0.005, blue: 0.008, alpha: 1))
            c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            // Floor bounce
            let cs = CGColorSpace(name: CGColorSpace.sRGB)!
            let floor = CGGradient(colorsSpace: cs, colors: [
                CGColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 1),
                CGColor(srgbRed: 0.008, green: 0.012, blue: 0.02, alpha: 1)
            ] as CFArray, locations: [0, 1])!
            c.drawLinearGradient(floor, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: h / 2), options: [])

            func softbox(_ rect: CGRect, _ color: CGColor, blur: CGFloat) {
                c.saveGState()
                c.setShadow(offset: .zero, blur: blur, color: color)
                c.setFillColor(color)
                c.fill(rect)
                c.restoreGState()
            }
            // Classic car studio: a big overhead scrim plus a long band low on the horizon.
            // The band becomes the long crisp highlight that runs down the shoulder and hood.
            softbox(CGRect(x: 0, y: 0, width: w, height: 64), CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), blur: 20)
            softbox(CGRect(x: 0, y: 178, width: w, height: 26), CGColor(srgbRed: 0.95, green: 0.98, blue: 1, alpha: 1), blur: 10)
            softbox(CGRect(x: 0, y: 232, width: w, height: 5), CGColor(srgbRed: 0.8, green: 0.88, blue: 1, alpha: 0.7), blur: 8)
            // Breaks in the band, so reflections read as real light panels, not a painted line.
            c.setFillColor(CGColor(srgbRed: 0.004, green: 0.005, blue: 0.008, alpha: 1))
            for fx in [0.0, 0.25, 0.5, 0.75] as [CGFloat] {
                c.fill(CGRect(x: fx * CGFloat(w) - 12, y: 170, width: 24, height: 44))
            }
        }
    }

    /// Paint mask in loft (u, v) space: white = paint, black = glass and trim, thin lines = panel gaps.
    static func bodyMap(loft: CarLoft, size: Int = 2048) -> (mask: CGImage, rough: CGImage, metal: CGImage) {
        let w = size, h = size / 2
        let bp = loft.bp
        func pt(_ x: Float, _ v: Float) -> CGPoint {
            CGPoint(x: CGFloat(loft.u(forX: x)) * CGFloat(w), y: CGFloat(v) * CGFloat(h))
        }
        // Glass and shut lines in loft space. Shared by all three maps.
        func paths() -> (glass: [CGPath], gaps: [CGPath], trim: [CGPath]) {
            var glass: [CGPath] = []
            var gaps: [CGPath] = []
            var trim: [CGPath] = []

            let railV: Float = 2.0 / 8
            let beltV: Float = 3.0 / 8

            // Windshield
            let ws = CGMutablePath()
            ws.move(to: pt(bp.cowlX - 0.02, 0))
            ws.addLine(to: pt(bp.cowlX - 0.05, railV * 0.86))
            ws.addLine(to: pt(bp.roofFrontX + 0.05, railV * 0.86))
            ws.addLine(to: pt(bp.roofFrontX, 0))
            ws.closeSubpath()
            glass.append(ws)

            // Rear glass (not on trucks with an open bed; they get a small cab window)
            if bp.isOpenBed {
                let rg = CGMutablePath()
                rg.move(to: pt(bp.roofRearX - 0.03, 0))
                rg.addLine(to: pt(bp.roofRearX - 0.03, railV * 0.86))
                rg.addLine(to: pt(bp.deckX + 0.03, railV * 0.86))
                rg.addLine(to: pt(bp.deckX + 0.03, 0))
                rg.closeSubpath()
                glass.append(rg)
            } else if bp.deckX < bp.roofRearX - 0.1 {
                let rg = CGMutablePath()
                rg.move(to: pt(bp.roofRearX - 0.06, 0))
                rg.addLine(to: pt(bp.roofRearX - 0.10, railV * 0.86))
                rg.addLine(to: pt(bp.deckX + 0.08, railV * 0.86))
                rg.addLine(to: pt(bp.deckX + 0.05, 0))
                rg.closeSubpath()
                glass.append(rg)
            }

            // Side glass between the roof rail and the belt.
            let sideFront = bp.cowlX - 0.10
            let sideRear = bp.isOpenBed ? bp.deckX + 0.05 : lerp(bp.roofRearX, bp.deckX, 0.62)
            let sg = CGMutablePath()
            sg.move(to: pt(sideFront, beltV - 0.006))
            sg.addLine(to: pt(sideFront - 0.02, railV + 0.018))
            sg.addLine(to: pt(sideRear + 0.25, railV + 0.018))
            sg.addLine(to: pt(sideRear, beltV - 0.006))
            sg.closeSubpath()
            glass.append(sg)

            // Door shuts and panel gaps.
            let doorFront = bp.cowlX - 0.06
            let doorRear = bp.isOpenBed ? bp.deckX + 0.02 : lerp(bp.roofFrontX, bp.roofRearX, 0.85)
            for dx in [doorFront, doorRear] {
                let p = CGMutablePath()
                p.move(to: pt(dx, beltV + 0.004))
                p.addLine(to: pt(dx - 0.02, 6.0 / 8))
                gaps.append(p)
            }
            let sill = CGMutablePath()
            sill.move(to: pt(doorFront - 0.02, 5.75 / 8))
            sill.addLine(to: pt(doorRear - 0.02, 5.75 / 8))
            gaps.append(sill)
            // Hood cut.
            let hood = CGMutablePath()
            hood.move(to: pt(bp.cowlX - 0.08, 0.205))
            hood.addLine(to: pt(bp.xFront - 0.28, 0.235))
            gaps.append(hood)
            let hoodEdge = CGMutablePath()
            hoodEdge.move(to: pt(bp.cowlX - 0.04, 0))
            hoodEdge.addLine(to: pt(bp.cowlX - 0.04, 0.205))
            gaps.append(hoodEdge)
            // Trunk cut.
            if !bp.isOpenBed {
                let trunk = CGMutablePath()
                trunk.move(to: pt(bp.deckX + 0.02, 0.2))
                trunk.addLine(to: pt(bp.xRear + 0.22, 0.25))
                gaps.append(trunk)
            }
            // Door handle
            let hx = lerp(doorFront, doorRear, 0.82)
            let hv: CGFloat = CGFloat(4.32 / 8)
            let hp = CGPath(roundedRect: CGRect(x: CGFloat(loft.u(forX: hx)) * CGFloat(w) - 16, y: hv * CGFloat(h), width: 32, height: 7), cornerWidth: 3, cornerHeight: 3, transform: nil)
            trim.append(hp)
            return (glass, gaps, trim)
        }
        let (glass, gaps, trim) = paths()

        let mask = draw(width: w, height: h) { c in
            c.setFillColor(CGColor(gray: 1, alpha: 1))
            c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            c.setFillColor(CGColor(gray: 0.008, alpha: 1))
            for p in glass { c.addPath(p); c.fillPath() }
            for p in trim { c.addPath(p); c.fillPath() }
            c.fill(CGRect(x: 0, y: CGFloat(5.86 / 8) * CGFloat(h), width: CGFloat(w), height: CGFloat(h)))
            c.setStrokeColor(CGColor(gray: 0.02, alpha: 1))
            c.setLineWidth(2.2)
            c.setLineCap(.round)
            for p in gaps { c.addPath(p); c.strokePath() }
        }
        let rough = draw(width: w, height: h) { c in
            c.setFillColor(CGColor(gray: 1, alpha: 1))
            c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            c.setFillColor(CGColor(gray: 0.12, alpha: 1))
            for p in glass { c.addPath(p); c.fillPath() }
            c.setFillColor(CGColor(gray: 1, alpha: 1))
            c.fill(CGRect(x: 0, y: CGFloat(5.86 / 8) * CGFloat(h), width: CGFloat(w), height: CGFloat(h)))
        }
        let metal = draw(width: w, height: h) { c in
            c.setFillColor(CGColor(gray: 1, alpha: 1))
            c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            c.setFillColor(CGColor(gray: 0, alpha: 1))
            for p in glass { c.addPath(p); c.fillPath() }
            for p in trim { c.addPath(p); c.fillPath() }
            c.fill(CGRect(x: 0, y: CGFloat(5.86 / 8) * CGFloat(h), width: CGFloat(w), height: CGFloat(h)))
        }
        return (mask, rough, metal)
    }

    static func softDot(size: Int = 64) -> CGImage {
        draw(width: size, height: size, opaque: false) { c in
            let cs = CGColorSpace(name: CGColorSpace.sRGB)!
            let g = CGGradient(colorsSpace: cs, colors: [
                CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
                CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.35),
                CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0)
            ] as CFArray, locations: [0, 0.35, 1])!
            let center = CGPoint(x: CGFloat(size) / 2, y: CGFloat(size) / 2)
            c.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: CGFloat(size) / 2, options: [])
        }
    }

    /// Glowing grid for the floor. Tiled.
    static func floorGrid(size: Int = 1024) -> CGImage {
        draw(width: size, height: size) { c in
            c.setFillColor(CGColor(gray: 0, alpha: 1))
            c.fill(CGRect(x: 0, y: 0, width: size, height: size))
            c.setStrokeColor(CarPalette.grid)
            c.setLineWidth(1.6)
            c.stroke(CGRect(x: 0, y: 0, width: size, height: size))
            c.setStrokeColor(CarPalette.gridFaint)
            c.setLineWidth(1)
            let step = size / 4
            for i in stride(from: step, to: size, by: step) {
                c.move(to: CGPoint(x: i, y: 0)); c.addLine(to: CGPoint(x: i, y: size))
                c.move(to: CGPoint(x: 0, y: i)); c.addLine(to: CGPoint(x: size, y: i))
            }
            c.strokePath()
        }
    }

    /// The glow of a hot brake disc: brightest in the swept band, dark hub and rim.
    static func rotorGlow(size: Int = 128) -> CGImage {
        draw(width: size, height: size) { c in
            c.setFillColor(CGColor(gray: 0, alpha: 1))
            c.fill(CGRect(x: 0, y: 0, width: size, height: size))
            let cs = CGColorSpace(name: CGColorSpace.sRGB)!
            let g = CGGradient(colorsSpace: cs, colors: [
                CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1),
                CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1),
                CGColor(srgbRed: 0.75, green: 0.1, blue: 0.0, alpha: 1),
                CGColor(srgbRed: 1, green: 0.34, blue: 0.04, alpha: 1),
                CGColor(srgbRed: 0.55, green: 0.05, blue: 0.0, alpha: 1),
                CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1),
            ] as CFArray, locations: [0, 0.42, 0.6, 0.76, 0.92, 1])!
            let center = CGPoint(x: CGFloat(size) / 2, y: CGFloat(size) / 2)
            c.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: CGFloat(size) / 2, options: [])
        }
    }

    static func tinyWhite() -> CGImage {
        draw(width: 2, height: 2) { c in
            c.setFillColor(CGColor(gray: 1, alpha: 1))
            c.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
    }
}

// MARK: - Palette

/// Colors of the 3D scene. Keep in step with Theme.
enum CarPalette {
    static let wire = SCNVector3(0.72, 0.80, 0.86)       // cool white lines
    static let hot = SCNVector3(0.78, 1.0, 0.16)         // volt scan plane
    static let edge = SCNVector3(0.62, 0.72, 0.82)       // silhouette edge
    static let caliper = KColor(red: 0.72, green: 0.95, blue: 0.10, alpha: 1)
    static let grid = CGColor(srgbRed: 0.62, green: 0.70, blue: 0.76, alpha: 1)
    static let gridFaint = CGColor(srgbRed: 0.62, green: 0.70, blue: 0.76, alpha: 0.2)
    static let underglow = KColor(red: 0.62, green: 0.85, blue: 0.16, alpha: 1)
}

// MARK: - Rig

/// A complete 3D car: painted skin, wire shell, particle swarm, wheels, lights, flames.
/// Everything is driven by plain properties so one timeline can animate it.
final class CarRig {
    let root = SCNNode()
    let chassis = SCNNode()          // everything that pitches and shakes
    let bp: CarBlueprint
    let loft: CarLoft
    let style: BodyStyle

    private let skinNode = SCNNode()
    private let wireNode = SCNNode()
    private let swarmNode = SCNNode()
    private let lightsNode = SCNNode()
    private var wheelSpinners: [SCNNode] = []
    private var rotorMaterials: [SCNMaterial] = []
    private let paint = SCNMaterial()
    private let wire = SCNMaterial()
    private let swarm = SCNMaterial()
    private let headlight = SCNMaterial()
    private let taillight = SCNMaterial()
    private var exhaustTips: [SCNNode] = []
    private var flames: [SCNParticleSystem] = []
    private var smokes: [SCNParticleSystem] = []
    private var flameNodes: [SCNNode] = []
    private var smokeNodes: [SCNNode] = []

    private(set) var wheelAngle: Float = 0

    init(style: BodyStyle, wheelSegments: Int = 72) {
        self.style = style
        bp = CarBlueprint.make(style)
        loft = CarLoft(bp)
        root.addChildNode(chassis)
        buildSkin()
        buildWire()
        buildSwarm()
        buildLights()
        buildWheels(segments: wheelSegments)
        buildEmitters()
        setPaint(KColor(red: 0.16, green: 0.17, blue: 0.2, alpha: 1))
        reveal = 1
        wireAmount = 0
        swarmProgress = 1
        swarmAmount = 0
        lightsOn = 1
    }

    // MARK: Build

    private func buildSkin() {
        let geo = loft.makeBodyGeometry()
        let maps = CarTextures.bodyMap(loft: loft)
        paint.lightingModel = .physicallyBased
        paint.diffuse.contents = maps.mask
        paint.metalness.contents = maps.metal
        paint.metalness.intensity = 0.8
        paint.roughness.contents = maps.rough
        paint.roughness.intensity = 0.15
        paint.clearCoat.contents = NSNumber(value: 1.0)
        paint.clearCoatRoughness.contents = NSNumber(value: 0.04)
        paint.isDoubleSided = true
        paint.shaderModifiers = [.fragment: Self.skinFragment]
        paint.setValue(NSNumber(value: Float(100)), forKey: "revealX")
        paint.setValue(NSNumber(value: Float(0.36)), forKey: "rimAmount")
        paint.setValue(NSNumber(value: Float(0)), forKey: "gridAmount")
        paint.setValue(NSNumber(value: Float(loft.stations.count)), forKey: "gridU")
        paint.setValue(NSNumber(value: Float(40)), forKey: "gridV")
        paint.setValue(NSValue(scnVector3: CarPalette.edge), forKey: "edgeColor")
        paint.setValue(NSValue(scnVector3: CarPalette.hot), forKey: "hotColor")
        geo.materials = [paint]
        skinNode.geometry = geo
        chassis.addChildNode(skinNode)
    }

    private func buildWire() {
        let geo = loft.makeBodyGeometry()
        wire.lightingModel = .constant
        wire.diffuse.contents = CarTextures.tinyWhite()
        wire.blendMode = .add
        wire.isDoubleSided = true
        wire.writesToDepthBuffer = false
        wire.readsFromDepthBuffer = false
        wire.shaderModifiers = [.fragment: Self.wireFragment]
        wire.setValue(NSNumber(value: Float(0)), forKey: "wireAmount")
        wire.setValue(NSNumber(value: Float(100)), forKey: "scanX")
        wire.setValue(NSNumber(value: Float(loft.stations.count)), forKey: "gridU")
        wire.setValue(NSNumber(value: Float(40)), forKey: "gridV")
        wire.setValue(NSValue(scnVector3: CarPalette.wire), forKey: "wireColor")
        wire.setValue(NSValue(scnVector3: CarPalette.hot), forKey: "hotColor")
        wire.setValue(NSNumber(value: Float(-100)), forKey: "maskX")
        geo.materials = [wire]
        wireNode.geometry = geo
        wireNode.renderingOrder = 10
        chassis.addChildNode(wireNode)
    }

    private func buildSwarm() {
        let geo = loft.surfaceSamples(count: 26000)
        if let el = geo.elements.first {
            el.pointSize = 3
            el.minimumPointScreenSpaceRadius = 1
            el.maximumPointScreenSpaceRadius = 5
        }
        swarm.lightingModel = .constant
        swarm.diffuse.contents = CarTextures.tinyWhite()
        swarm.blendMode = .add
        swarm.writesToDepthBuffer = false
        swarm.readsFromDepthBuffer = false
        swarm.shaderModifiers = [
            .geometry: Self.swarmGeometry,
            .fragment: Self.swarmFragment,
        ]
        swarm.setValue(NSNumber(value: Float(0)), forKey: "progress")
        swarm.setValue(NSNumber(value: Float(0)), forKey: "swarmAlpha")
        swarm.setValue(NSValue(scnVector3: CarPalette.wire), forKey: "wireColor")
        geo.materials = [swarm]
        swarmNode.geometry = geo
        swarmNode.renderingOrder = 11
        chassis.addChildNode(swarmNode)
    }

    private func ribbon(path: [SIMD3<Float>], width: Float, up: SIMD3<Float>, material: SCNMaterial) -> SCNNode {
        var pos: [SIMD3<Float>] = []
        var nor: [SIMD3<Float>] = []
        var uv: [SIMD2<Float>] = []
        var idx: [UInt32] = []
        for (i, p) in path.enumerated() {
            let n = simd_normalize(simd_cross(up, path[min(i + 1, path.count - 1)] - path[max(i - 1, 0)]) + SIMD3(1e-4, 0, 0))
            let f = Float(i) / Float(max(path.count - 1, 1))
            let taper = 1 - pow(f, 6) * 0.65
            let w = width * 0.5 * taper
            pos.append(p + up * w)
            pos.append(p - up * w)
            nor.append(n); nor.append(n)
            uv.append(SIMD2(f, 0)); uv.append(SIMD2(f, 1))
        }
        for i in 0..<(path.count - 1) {
            let a = UInt32(i * 2)
            idx.append(contentsOf: [a, a + 2, a + 1, a + 1, a + 2, a + 3])
        }
        let g = CarLoft.geometry(positions: pos, normals: nor, uvs: uv, indices: idx)
        g.materials = [material]
        material.isDoubleSided = true
        return SCNNode(geometry: g)
    }

    /// A patch laid onto the nose or tail. Trapezoid in (z, y); drawn for both sides.
    private func fasciaDecal(front: Bool, yTop: Float, yBot: Float, zTop: (Float, Float), zBot: (Float, Float), material: SCNMaterial) {
        let nx = 14, ny = 6
        for sign: Float in [1, -1] {
            var pos: [SIMD3<Float>] = []
            var nor: [SIMD3<Float>] = []
            var uv: [SIMD2<Float>] = []
            var idx: [UInt32] = []
            let n = SIMD3<Float>(front ? 1 : -1, 0, 0)
            for j in 0...ny {
                let fy = Float(j) / Float(ny)
                let y = lerp(yTop, yBot, fy)
                let z0 = lerp(zTop.0, zBot.0, fy), z1 = lerp(zTop.1, zBot.1, fy)
                for i in 0...nx {
                    let fx = Float(i) / Float(nx)
                    let z = lerp(z0, z1, fx)
                    let x = loft.fasciaX(z: z, y: y, front: front) ?? (front ? bp.xFront : bp.xRear)
                    pos.append(SIMD3(x + (front ? 0.006 : -0.006), y, z * sign))
                    nor.append(n)
                    uv.append(SIMD2(fx, fy))
                }
            }
            for j in 0..<ny {
                for i in 0..<nx {
                    let a = UInt32(j * (nx + 1) + i), b = a + 1, c = a + UInt32(nx + 1), d = c + 1
                    idx.append(contentsOf: [a, b, d, a, d, c])
                }
            }
            let g = CarLoft.geometry(positions: pos, normals: nor, uvs: uv, indices: idx)
            g.materials = [material]
            lightsNode.addChildNode(SCNNode(geometry: g))
        }
    }

    private func buildLights() {
        headlight.lightingModel = .constant
        headlight.diffuse.contents = KColor.black
        headlight.emission.contents = KColor(red: 0.72, green: 0.93, blue: 1, alpha: 1)
        headlight.emission.intensity = 4
        taillight.lightingModel = .constant
        taillight.diffuse.contents = KColor.black
        taillight.emission.contents = KColor(red: 1, green: 0.06, blue: 0.09, alpha: 1)
        taillight.emission.intensity = 4

        let dark = SCNMaterial()
        dark.lightingModel = .physicallyBased
        dark.diffuse.contents = KColor(white: 0.012, alpha: 1)
        dark.roughness.contents = NSNumber(value: 0.45)
        dark.metalness.contents = NSNumber(value: 0.2)
        dark.isDoubleSided = true

        chassis.addChildNode(lightsNode)
        let w = bp.halfWidth
        let top = bp.top(bp.xFront - 0.05)
        let bot = bp.bottom(bp.xFront - 0.05)
        let span = top - bot
        let lightY = bot + span * 0.74

        // Headlight signature: a thin hooked blade on each front corner.
        for sign: Float in [1, -1] {
            var path: [SIMD3<Float>] = []
            let zOuter = w * 0.82, zInner = w * 0.40
            for i in 0...28 {
                let f = Float(i) / 28
                let z = lerp(zInner, zOuter, f)
                let y = lightY + (f * f) * 0.075 - 0.01
                if let p = loft.fasciaPoint(z: z, y: y, front: true, lift: 0.012) {
                    path.append(SIMD3(p.x, p.y, z * sign))
                }
            }
            if path.count > 3 { lightsNode.addChildNode(ribbon(path: path, width: 0.022, up: SIMD3(0, 1, 0), material: headlight)) }
        }

        // Lower intake: three dark blades that give the nose a face.
        func fasciaBand(front: Bool, y: Float, halfZ: Float, height: Float, material: SCNMaterial) {
            for sign: Float in [1, -1] {
                var path: [SIMD3<Float>] = []
                for i in 0...20 {
                    let z = halfZ * Float(i) / 20
                    if let p = loft.fasciaPoint(z: z, y: y, front: front, lift: 0.004) {
                        path.append(SIMD3(p.x, p.y, z * sign))
                    }
                }
                if path.count > 3 { lightsNode.addChildNode(ribbon(path: path, width: height, up: SIMD3(0, 1, 0), material: material)) }
            }
        }
        // Lower intake, wider at the bottom, plus two brake ducts outboard.
        fasciaDecal(front: true, yTop: bot + span * 0.46, yBot: bot + span * 0.20, zTop: (0, w * 0.46), zBot: (0, w * 0.56), material: dark)
        fasciaDecal(front: true, yTop: bot + span * 0.44, yBot: bot + span * 0.22, zTop: (w * 0.60, w * 0.78), zBot: (w * 0.66, w * 0.82), material: dark)
        // Upper grille slot between the lights.
        fasciaDecal(front: true, yTop: bot + span * 0.70, yBot: bot + span * 0.60, zTop: (0, w * 0.30), zBot: (0, w * 0.24), material: dark)

        // Tail: full-width light bar plus a dark diffuser.
        let tTop = bp.top(bp.xRear + 0.05)
        let tBot = bp.bottom(bp.xRear + 0.05)
        let tSpan = tTop - tBot
        fasciaBand(front: false, y: tBot + tSpan * 0.70, halfZ: w * 0.72, height: 0.030, material: taillight)
        fasciaDecal(front: false, yTop: tBot + tSpan * 0.34, yBot: tBot + tSpan * 0.06, zTop: (0, w * 0.70), zBot: (0, w * 0.62), material: dark)

        // Exhaust tips
        let tipMat = SCNMaterial()
        tipMat.lightingModel = .physicallyBased
        tipMat.diffuse.contents = KColor(white: 0.7, alpha: 1)
        tipMat.roughness.contents = NSNumber(value: 0.22)
        tipMat.metalness.contents = NSNumber(value: 1)
        tipMat.isDoubleSided = true
        for sign: Float in [1, -1] {
            let tip = SCNTube(innerRadius: 0.042, outerRadius: 0.05, height: 0.16)
            tip.radialSegmentCount = 36
            tip.materials = [tipMat]
            let n = SCNNode(geometry: tip)
            exhaustTips.append(n)
            n.eulerAngles = SCNVector3(0, 0, Float.pi / 2)
            let ty = tBot + 0.09
            let tx = loft.fasciaX(z: 0.42, y: ty, front: false) ?? bp.xRear
            n.position = SCNVector3(tx - 0.03, ty, 0.42 * sign)
            lightsNode.addChildNode(n)
        }

        // Spoiler
        if bp.hasSpoiler {
            let lip = SCNMaterial()
            lip.lightingModel = .physicallyBased
            lip.diffuse.contents = KColor(white: 0.03, alpha: 1)
            lip.roughness.contents = NSNumber(value: 0.32)
            lip.metalness.contents = NSNumber(value: 0.6)
            let x0 = bp.xRear + bp.endRound + 0.06
            let y0 = bp.top(x0)
            if style == .supercar {
                let wing = SCNBox(width: 0.30, height: 0.016, length: CGFloat(w * 1.9), chamferRadius: 0.006)
                wing.materials = [lip]
                let n = SCNNode(geometry: wing)
                n.position = SCNVector3(x0 + 0.02, y0 + 0.20, 0)
                n.eulerAngles = SCNVector3(0, 0, 0.10)
                lightsNode.addChildNode(n)
                for sign: Float in [1, -1] {
                    let up = SCNBox(width: 0.10, height: 0.20, length: 0.012, chamferRadius: 0.003)
                    up.materials = [lip]
                    let un = SCNNode(geometry: up)
                    un.position = SCNVector3(x0 + 0.02, y0 + 0.10, w * 0.55 * sign)
                    lightsNode.addChildNode(un)
                }
            } else {
                let box = SCNBox(width: 0.10, height: 0.010, length: CGFloat(w * 1.22), chamferRadius: 0.004)
                box.materials = [lip]
                let n = SCNNode(geometry: box)
                n.position = SCNVector3(x0, y0 + 0.012, 0)
                n.eulerAngles = SCNVector3(0, 0, 0.16)
                lightsNode.addChildNode(n)
            }
        }
    }

    private func buildWheels(segments: Int) {
        let r = bp.wheelRadius
        let hw = bp.wheelWidth * 0.5
        let rr = bp.rimRadius

        let tireMat = SCNMaterial()
        tireMat.lightingModel = .physicallyBased
        tireMat.diffuse.contents = KColor(white: 0.028, alpha: 1)
        tireMat.roughness.contents = NSNumber(value: 0.72)
        tireMat.metalness.contents = NSNumber(value: 0)
        tireMat.isDoubleSided = true

        let rimMat = SCNMaterial()
        rimMat.lightingModel = .physicallyBased
        rimMat.diffuse.contents = KColor(white: 0.55, alpha: 1)
        rimMat.roughness.contents = NSNumber(value: 0.26)
        rimMat.metalness.contents = NSNumber(value: 1)
        rimMat.isDoubleSided = true

        let barrelMat = SCNMaterial()
        barrelMat.lightingModel = .physicallyBased
        barrelMat.diffuse.contents = KColor(white: 0.1, alpha: 1)
        barrelMat.roughness.contents = NSNumber(value: 0.5)
        barrelMat.metalness.contents = NSNumber(value: 1)
        barrelMat.isDoubleSided = true

        let tireProfile: [SIMD2<Float>] = [
            SIMD2(rr, hw - 0.012), SIMD2(rr + 0.012, hw), SIMD2(r - 0.05, hw + 0.002),
            SIMD2(r - 0.018, hw - 0.012), SIMD2(r - 0.004, hw - 0.04), SIMD2(r, hw * 0.5),
            SIMD2(r, -hw * 0.5), SIMD2(r - 0.004, -hw + 0.04), SIMD2(r - 0.018, -hw + 0.012),
            SIMD2(r - 0.05, -hw - 0.002), SIMD2(rr + 0.012, -hw), SIMD2(rr, -hw + 0.012),
        ]
        let tire = Lathe.make(profile: tireProfile, segments: segments)
        tire.materials = [tireMat]

        let lipProfile: [SIMD2<Float>] = [
            SIMD2(rr + 0.012, hw - 0.002), SIMD2(rr + 0.002, hw + 0.002), SIMD2(rr - 0.012, hw - 0.006),
            SIMD2(rr - 0.016, hw - 0.03),
        ]
        let lip = Lathe.make(profile: lipProfile, segments: segments)
        lip.materials = [rimMat]

        let barrelProfile: [SIMD2<Float>] = [
            SIMD2(rr - 0.016, hw - 0.03), SIMD2(rr - 0.02, 0), SIMD2(rr - 0.016, -hw + 0.02),
        ]
        let barrel = Lathe.make(profile: barrelProfile, segments: segments)
        barrel.materials = [barrelMat]

        let backProfile: [SIMD2<Float>] = [SIMD2(0.001, -hw + 0.02), SIMD2(rr, -hw + 0.02)]
        let back = Lathe.make(profile: backProfile, segments: 24)
        back.materials = [tireMat]

        let spokes = Lathe.spokes(count: 5, hub: 0.045, rim: rr - 0.012, depth: 0.035, face: hw - 0.012, doubled: true)
        spokes.materials = [rimMat]

        let hubProfile: [SIMD2<Float>] = [
            SIMD2(0.001, hw + 0.004), SIMD2(0.030, hw + 0.004), SIMD2(0.052, hw - 0.012), SIMD2(0.058, hw - 0.05),
        ]
        let hub = Lathe.make(profile: hubProfile, segments: 28)
        hub.materials = [rimMat]

        for (ax, sign) in [(bp.frontAxle, Float(1)), (bp.frontAxle, Float(-1)), (bp.rearAxle, Float(1)), (bp.rearAxle, Float(-1))] {
            let mount = SCNNode()
            let width = bp.halfWidth + bp.flare * 0.4
            mount.position = SCNVector3(ax, r, (width - hw) * sign)
            if sign < 0 { mount.eulerAngles = SCNVector3(0, Float.pi, 0) }
            chassis.addChildNode(mount)

            // Brake rotor and caliper do not spin with the rim.
            let rotorMat = SCNMaterial()
            rotorMat.lightingModel = .physicallyBased
            rotorMat.diffuse.contents = KColor(white: 0.32, alpha: 1)
            rotorMat.roughness.contents = NSNumber(value: 0.35)
            rotorMat.metalness.contents = NSNumber(value: 1)
            rotorMat.emission.contents = CarTextures.rotorGlow()
            rotorMat.emission.intensity = 0
            rotorMaterials.append(rotorMat)
            let rotor = SCNCylinder(radius: CGFloat(rr * 0.74), height: 0.024)
            rotor.radialSegmentCount = 48
            rotor.materials = [rotorMat]
            let rotorNode = SCNNode(geometry: rotor)
            rotorNode.eulerAngles = SCNVector3(Float.pi / 2, 0, 0)
            rotorNode.position = SCNVector3(0, 0, -0.03)
            mount.addChildNode(rotorNode)

            let calMat = SCNMaterial()
            calMat.lightingModel = .physicallyBased
            calMat.diffuse.contents = CarPalette.caliper
            calMat.roughness.contents = NSNumber(value: 0.3)
            calMat.metalness.contents = NSNumber(value: 0.1)
            let cal = Lathe.arcBlock(inner: rr * 0.50, outer: rr * 0.78, from: 0.55, to: 1.45, front: 0.010, back: -0.055)
            cal.materials = [calMat]
            let calNode = SCNNode(geometry: cal)
            // Calipers sit toward the back of the rotor at about 10 o'clock, mirrored per side.
            calNode.eulerAngles = SCNVector3(0, 0, (ax > 0) == (sign > 0) ? 0.55 : -0.55)
            mount.addChildNode(calNode)

            let spinner = SCNNode()
            for g in [tire, lip, barrel, back, spokes, hub] { spinner.addChildNode(SCNNode(geometry: g)) }
            mount.addChildNode(spinner)
            wheelSpinners.append(spinner)
        }
    }

    private func buildEmitters() {
        let dot = CarTextures.softDot()
        let tBot = bp.bottom(bp.xRear + 0.05)
        let exhaustY = tBot + 0.09
        let xTail = (loft.fasciaX(z: 0.42, y: exhaustY, front: false) ?? bp.xRear) - 0.10
        for sign: Float in [1, -1] {
            let n = SCNNode()
            n.position = SCNVector3(xTail, exhaustY, 0.42 * sign)
            let p = SCNParticleSystem()
            p.particleImage = dot
            p.birthRate = 0
            p.particleLifeSpan = 0.14
            p.particleLifeSpanVariation = 0.05
            p.particleSize = 0.09
            p.particleSizeVariation = 0.04
            p.emitterShape = SCNSphere(radius: 0.02)
            p.birthDirection = .constant
            p.emittingDirection = SCNVector3(-1, 0.02, 0)
            p.spreadingAngle = 7
            p.particleVelocity = 6.5
            p.particleVelocityVariation = 2
            p.isAffectedByGravity = false
            p.blendMode = .additive
            p.isLightingEnabled = false
            p.particleColor = KColor(red: 1, green: 0.62, blue: 0.2, alpha: 1)
            let colorAnim = CAKeyframeAnimation()
            colorAnim.values = [
                KColor(red: 0.6, green: 0.8, blue: 1, alpha: 1),
                KColor(red: 1, green: 0.75, blue: 0.25, alpha: 1),
                KColor(red: 1, green: 0.25, blue: 0.03, alpha: 0.7),
                KColor(red: 0.6, green: 0.06, blue: 0, alpha: 0),
            ]
            colorAnim.keyTimes = [0, 0.25, 0.65, 1]
            colorAnim.duration = 1
            p.propertyControllers = [.color: SCNParticlePropertyController(animation: colorAnim)]
            n.addParticleSystem(p)
            chassis.addChildNode(n)
            flames.append(p)
            flameNodes.append(n)

            let wheelNode = SCNNode()
            wheelNode.position = SCNVector3(bp.rearAxle - 0.2, 0.03, (bp.halfWidth - bp.wheelWidth * 0.5) * sign)
            let s = SCNParticleSystem()
            s.particleImage = dot
            s.birthRate = 0
            s.particleLifeSpan = 0.9
            s.particleLifeSpanVariation = 0.5
            s.particleSize = 0.26
            s.particleSizeVariation = 0.2
            s.emitterShape = SCNBox(width: 0.3, height: 0.02, length: 0.2, chamferRadius: 0)
            s.birthDirection = .constant
            s.emittingDirection = SCNVector3(-1, 0.28, 0)
            s.spreadingAngle = 22
            s.particleVelocity = 2.6
            s.particleVelocityVariation = 1.1
            s.dampingFactor = 1.2
            s.blendMode = .alpha
            s.isLightingEnabled = false
            s.particleColor = KColor(white: 0.34, alpha: 0.05)
            let grow = CABasicAnimation()
            grow.fromValue = NSNumber(value: 0.4)
            grow.toValue = NSNumber(value: 2.6)
            grow.duration = 1
            s.propertyControllers = [.size: SCNParticlePropertyController(animation: grow)]
            wheelNode.addParticleSystem(s)
            chassis.addChildNode(wheelNode)
            smokes.append(s)
            smokeNodes.append(wheelNode)
        }
    }

    // MARK: Controls

    func setPaint(_ color: KColor) {
        paint.multiply.contents = color
    }

    /// Solid skin shown behind this x (world of the car). 100 = everything, -100 = nothing.
    var reveal: Float = 1 {
        didSet {
            let x = lerp(bp.xFront + 0.3, bp.xRear - 0.3, reveal)
            let fullX = reveal >= 1 ? -100 : x
            let noneX = reveal <= 0 ? 100 : fullX
            paint.setValue(NSNumber(value: noneX), forKey: "revealX")
            wire.setValue(NSNumber(value: noneX), forKey: "maskX")
            skinNode.isHidden = reveal <= 0
            lightsNode.isHidden = reveal < 0.92
            updateWheelVisibility()
        }
    }

    /// Fine grid drawn on the painted surface (the digital-twin look).
    var surfaceGrid: Float = 0 {
        didSet { paint.setValue(NSNumber(value: surfaceGrid), forKey: "gridAmount") }
    }

    var wireAmount: Float = 0 {
        didSet {
            wire.setValue(NSNumber(value: wireAmount), forKey: "wireAmount")
            wireNode.isHidden = wireAmount <= 0.001
            updateWheelVisibility()
        }
    }

    /// Bright scan plane position along the car: 0 = nose, 1 = tail.
    var scan: Float = 2 {
        didSet {
            let x = scan > 1.5 ? Float(100) : lerp(bp.xFront + 0.3, bp.xRear - 0.3, scan)
            wire.setValue(NSNumber(value: x), forKey: "scanX")
        }
    }

    var swarmProgress: Float = 1 {
        didSet { swarm.setValue(NSNumber(value: swarmProgress), forKey: "progress") }
    }

    var swarmAmount: Float = 0 {
        didSet {
            swarm.setValue(NSNumber(value: swarmAmount), forKey: "swarmAlpha")
            swarmNode.isHidden = swarmAmount <= 0.001
        }
    }

    var lightsOn: Float = 1 {
        didSet {
            headlight.emission.intensity = CGFloat(lightsOn * 2.6)
            taillight.emission.intensity = CGFloat(lightsOn * 7)
        }
    }

    var rotorHeat: Float = 0 {
        didSet { for m in rotorMaterials { m.emission.intensity = CGFloat(rotorHeat) * 1.5 } }
    }

    /// EVs have nothing back there.
    func removeExhaust() {
        for n in exhaustTips { n.isHidden = true }
    }

    private func updateWheelVisibility() {
        let hide = reveal <= 0 && wireAmount <= 0.001
        for s in wheelSpinners { s.parent?.isHidden = hide }
    }

    func spinWheels(toAngle a: Float, rearOnly: Float? = nil) {
        wheelAngle = a
        for (i, s) in wheelSpinners.enumerated() {
            let angle = (i >= 2 ? (rearOnly ?? a) : a)
            // Left and right mounts are mirrored by a 180 degree turn, so spin opposite ways.
            s.eulerAngles = SCNVector3(0, 0, i % 2 == 0 ? -angle : angle)
        }
    }

    var flameRate: CGFloat = 0 {
        didSet { for f in flames { f.birthRate = flameRate } }
    }

    var smokeRate: CGFloat = 0 {
        didSet { for s in smokes { s.birthRate = smokeRate } }
    }

    // MARK: Shaders

    /// Clips the painted skin behind a moving plane, adds the neon edge and the fine surface grid.
    private static let skinFragment = """
    #pragma arguments
    float revealX;
    float rimAmount;
    float gridAmount;
    float gridU;
    float gridV;
    float3 edgeColor;
    float3 hotColor;
    #pragma body
    float4 mp = scn_node.inverseModelViewTransform * float4(_surface.position, 1.0);
    if (mp.x < revealX) {
        discard_fragment();
    }
    float facing = 1.0 - clamp(dot(_surface.normal, _surface.view), 0.0, 1.0);
    float rim = facing * facing * facing * facing * facing;
    float skin = smoothstep(0.0, 0.03, _surface.diffuse.r + _surface.diffuse.g + _surface.diffuse.b);
    _output.color.rgb += edgeColor * rim * rimAmount * skin;
    float2 uv = _surface.diffuseTexcoord;
    float2 g = float2(uv.x * (gridU / 3.0), uv.y * gridV);
    float2 fw = fwidth(g) + 1e-4;
    float2 a = abs(fract(g - 0.5) - 0.5) / fw;
    float line = 1.0 - min(min(a.x, a.y), 1.0);
    _output.color.rgb += edgeColor * line * gridAmount * skin;
    if (revealX > -50.0 && revealX < 50.0) {
        float edge = clamp(1.0 - (mp.x - revealX) / 0.10, 0.0, 1.0);
        _output.color.rgb += hotColor * edge * edge * 3.0;
    }
    """

    /// Grid lines drawn from the UVs. fwidth keeps the line width constant on screen.
    private static let wireFragment = """
    #pragma arguments
    float wireAmount;
    float scanX;
    float gridU;
    float gridV;
    float3 wireColor;
    float3 hotColor;
    float maskX;
    #pragma transparent
    #pragma body
    float2 uv = _surface.diffuseTexcoord;
    float2 g = float2(uv.x * (gridU / 3.0), uv.y * gridV);
    float2 fw = fwidth(g) + 1e-4;
    float2 a = abs(fract(g - 0.5) - 0.5) / fw;
    float line = 1.0 - min(min(a.x, a.y), 1.0);
    float4 mp = scn_node.inverseModelViewTransform * float4(_surface.position, 1.0);
    float d = mp.x - scanX;
    float front = (scanX > 50.0) ? 1.0 : smoothstep(-0.02, 0.02, d);
    float hot = (scanX > 50.0) ? 0.0 : exp(-abs(d) * 7.0);
    float skinMask = _surface.diffuse.r;
    float wiped = (maskX > -50.0 && maskX < 50.0 && mp.x >= maskX) ? 0.0 : 1.0;
    float3 col = wireColor * line * front * wiped + hotColor * hot * (line * 2.2 + 0.05);
    _output.color = float4(col * wireAmount * skinMask, 0.0);
    """

    /// Particles fly from a random ring (stored in the normal) into the car.
    private static let swarmGeometry = """
    #pragma arguments
    float progress;
    #pragma body
    float delay = _geometry.texcoords[0].x * 0.55;
    float p = clamp((progress - delay) / 0.45, 0.0, 1.0);
    p = p * p * (3.0 - 2.0 * p);
    float3 start = _geometry.normal;
    float swirl = (1.0 - p) * 2.6;
    float cs = cos(swirl), sn = sin(swirl);
    float3 s2 = float3(start.x * cs - start.z * sn, start.y, start.x * sn + start.z * cs);
    _geometry.position.xyz = mix(s2, _geometry.position.xyz, p);
    _geometry.normal = float3(0.0, 1.0, 0.0);
    """

    private static let swarmFragment = """
    #pragma arguments
    float swarmAlpha;
    float3 wireColor;
    #pragma transparent
    #pragma body
    _output.color = float4(wireColor * 1.1 * swarmAlpha, 0.0);
    """
}

// MARK: - Stage

/// Scene, floor, lighting and camera shared by the reveal and the garage turntable.
final class CarStage {
    static let gridSpan: Float = 60
    let scene = SCNScene()
    let camera = SCNCamera()
    let cameraNode = SCNNode()
    let cameraTarget = SCNNode()
    let turntable = SCNNode()
    let rig: CarRig
    let floorMat = SCNMaterial()
    private let floor = SCNFloor()
    private let underglow = SCNMaterial()
    private var streaks: SCNParticleSystem?
    private let streakNode = SCNNode()
    private var floorNode: SCNNode?
    private var gridNode: SCNNode?
    private var glowNode: SCNNode?

    init(style: BodyStyle, highQuality: Bool = true) {
        rig = CarRig(style: style)
        let env = CarTextures.studioEnvironment()
        scene.lightingEnvironment.contents = env
        scene.lightingEnvironment.intensity = 8.5
        scene.background.contents = KColor.black
        scene.fogColor = KColor.black
        scene.fogStartDistance = 7
        scene.fogEndDistance = 22
        scene.fogDensityExponent = 1.2

        camera.projectionDirection = .horizontal
        camera.fieldOfView = 44
        camera.zNear = 0.05
        camera.zFar = 80
        camera.wantsHDR = true
        camera.wantsExposureAdaptation = false
        camera.exposureOffset = 0
        camera.minimumExposure = -2
        camera.maximumExposure = 2
        camera.bloomIntensity = 1.0
        camera.bloomThreshold = 1.0
        camera.bloomBlurRadius = highQuality ? 18 : 10
        camera.vignettingIntensity = 0.7
        camera.vignettingPower = 1.2
        camera.colorFringeStrength = 0.25
        camera.colorFringeIntensity = 0.3
        camera.saturation = 1.05
        camera.contrast = 0.1
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)
        scene.rootNode.addChildNode(cameraTarget)
        cameraTarget.position = SCNVector3(0, 0.6, 0)
        let look = SCNLookAtConstraint(target: cameraTarget)
        look.isGimbalLockEnabled = true
        cameraNode.constraints = [look]

        scene.rootNode.addChildNode(turntable)
        turntable.addChildNode(rig.root)

        // Floor
        let dullFloor = SCNMaterial()
        dullFloor.lightingModel = .lambert
        dullFloor.diffuse.contents = KColor(white: 0.02, alpha: 1)
        floor.reflectivity = highQuality ? 0.2 : 0.0
        floor.reflectionFalloffEnd = 1.8
        floor.reflectionResolutionScaleFactor = 0.8
        floor.firstMaterial = dullFloor
        let floorN = SCNNode(geometry: floor)
        scene.rootNode.addChildNode(floorN)
        floorNode = floorN

        // Glowing grid on its own big plane: predictable tiling, and it can scroll.
        floorMat.lightingModel = .constant
        floorMat.diffuse.contents = KColor.black
        floorMat.emission.contents = CarTextures.floorGrid()
        floorMat.emission.intensity = 0.0
        floorMat.emission.wrapS = .repeat
        floorMat.emission.wrapT = .repeat
        floorMat.emission.mipFilter = .linear
        floorMat.emission.maxAnisotropy = 16
        floorMat.blendMode = .add
        floorMat.writesToDepthBuffer = false
        let gridPlane = SCNPlane(width: CGFloat(Self.gridSpan), height: CGFloat(Self.gridSpan))
        gridPlane.materials = [floorMat]
        let gridN = SCNNode(geometry: gridPlane)
        gridN.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        gridN.position = SCNVector3(0, 0.003, 0)
        gridN.castsShadow = false
        scene.rootNode.addChildNode(gridN)
        gridNode = gridN

        // Key light for form, with shadow on the floor
        let key = SCNLight()
        key.type = .directional
        key.intensity = 280
        key.color = KColor(red: 0.85, green: 0.92, blue: 1, alpha: 1)
        key.castsShadow = highQuality
        key.shadowMode = .deferred
        key.shadowSampleCount = 8
        key.shadowRadius = 8
        key.shadowColor = KColor(white: 0, alpha: 0.85)
        key.orthographicScale = 4.5
        key.zFar = 20
        let keyNode = SCNNode()
        keyNode.light = key
        keyNode.eulerAngles = SCNVector3(-1.25, 0.4, 0)
        keyNode.position = SCNVector3(0, 8, 0)
        scene.rootNode.addChildNode(keyNode)

        // Underglow disc
        underglow.lightingModel = .constant
        underglow.diffuse.contents = KColor.black
        underglow.emission.contents = CarTextures.softDot(size: 128)
        underglow.emission.intensity = 0
        underglow.multiply.contents = KColor.white
        underglow.transparency = 1
        underglow.blendMode = .add
        underglow.writesToDepthBuffer = false
        let plane = SCNPlane(width: CGFloat(rig.bp.length) * 1.5, height: CGFloat(rig.bp.halfWidth) * 3.8)
        plane.materials = [underglow]
        let glow = SCNNode(geometry: plane)
        glow.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        glow.position = SCNVector3(0, 0.006, 0)
        rig.root.addChildNode(glow)
        glowNode = glow

        // Streak particles for the launch.
        let s = SCNParticleSystem()
        s.particleImage = CarTextures.softDot()
        s.birthRate = 0
        s.particleLifeSpan = 0.5
        s.particleSize = 0.007
        s.stretchFactor = 0.11
        s.emitterShape = SCNBox(width: 0.2, height: 4, length: 9, chamferRadius: 0)
        s.birthDirection = .constant
        s.emittingDirection = SCNVector3(-1, 0, 0)
        s.particleVelocity = 34
        s.particleVelocityVariation = 10
        s.blendMode = .additive
        s.isLightingEnabled = false
        s.particleColor = KColor(red: 0.85, green: 0.92, blue: 1, alpha: 1)
        streakNode.position = SCNVector3(10, 1.6, 0)
        streakNode.addParticleSystem(s)
        scene.rootNode.addChildNode(streakNode)
        streaks = s
    }

    func setCamera(position: SIMD3<Float>, target: SIMD3<Float>, fov: Float) {
        cameraNode.simdPosition = position
        cameraTarget.simdPosition = target
        camera.fieldOfView = CGFloat(fov)
    }

    var gridGlow: Float = 0 { didSet { floorMat.emission.intensity = CGFloat(gridGlow) } }

    /// Moves the floor grid under the car to fake speed. Offset in meters.
    func scrollFloor(_ meters: Float) {
        let tile: Float = 2.0
        let repeats = Self.gridSpan / tile
        let offset = (meters / tile).truncatingRemainder(dividingBy: 1)
        var t = SCNMatrix4MakeTranslation(SCNFloat(offset), 0, 0)
        t = SCNMatrix4Scale(t, SCNFloat(repeats), SCNFloat(repeats), 1)
        floorMat.emission.contentsTransform = t
    }

    /// For stills: no floor, grid or reflections.
    func hideFloor() {
        floorNode?.isHidden = true
        gridNode?.isHidden = true
        glowNode?.isHidden = true
    }

    var underglowLevel: Float = 0 { didSet { underglow.emission.intensity = CGFloat(underglowLevel) } }

    func setUnderglow(_ color: KColor) { underglow.multiply.contents = color }

    var streakRate: CGFloat = 0 { didSet { streaks?.birthRate = streakRate } }
}
