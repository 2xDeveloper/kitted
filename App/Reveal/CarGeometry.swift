import SceneKit
import simd
import CoreGraphics
#if os(iOS)
import UIKit
typealias KColor = UIColor
#else
import AppKit
typealias KColor = NSColor
#endif

// MARK: - Curves

/// Monotone cubic interpolation through (x, y) points. Never overshoots, so body lines stay clean.
struct Curve {
    private let xs: [Float]
    private let ys: [Float]
    private let ms: [Float]

    init(_ points: [(Float, Float)]) {
        let sorted = points.sorted { $0.0 < $1.0 }
        xs = sorted.map { $0.0 }
        ys = sorted.map { $0.1 }
        let n = xs.count
        var d = [Float](repeating: 0, count: max(n - 1, 0))
        for i in 0..<max(n - 1, 0) { d[i] = (ys[i + 1] - ys[i]) / max(xs[i + 1] - xs[i], 1e-5) }
        var m = [Float](repeating: 0, count: n)
        if n > 1 {
            m[0] = d[0]
            m[n - 1] = d[n - 2]
            if n > 2 {
                for i in 1..<(n - 1) {
                    m[i] = d[i - 1] * d[i] <= 0 ? 0 : (d[i - 1] + d[i]) * 0.5
                }
            }
            for i in 0..<(n - 1) where abs(d[i]) > 1e-6 {
                let a = m[i] / d[i], b = m[i + 1] / d[i]
                let s = a * a + b * b
                if s > 9 {
                    let t = 3 / sqrt(s)
                    m[i] = t * a * d[i]
                    m[i + 1] = t * b * d[i]
                }
            }
        }
        ms = m
    }

    func callAsFunction(_ x: Float) -> Float {
        guard let first = xs.first, let last = xs.last else { return 0 }
        if x <= first { return ys[0] }
        if x >= last { return ys[ys.count - 1] }
        var lo = 0, hi = xs.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if xs[mid] <= x { lo = mid } else { hi = mid }
        }
        let h = xs[hi] - xs[lo]
        let t = (x - xs[lo]) / h
        let t2 = t * t, t3 = t2 * t
        return (2 * t3 - 3 * t2 + 1) * ys[lo] + (t3 - 2 * t2 + t) * h * ms[lo]
            + (-2 * t3 + 3 * t2) * ys[hi] + (t3 - t2) * h * ms[hi]
    }
}

@inline(__always) func smoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
    if a == b { return x < a ? 0 : 1 }
    let t = min(max((x - a) / (b - a), 0), 1)
    return t * t * (3 - 2 * t)
}

@inline(__always) func lerp(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }

// MARK: - Blueprint

/// All the numbers that make one silhouette. Meters. +x is the nose, y is up, z is across. Ground at y = 0.
struct CarBlueprint {
    var xFront: Float
    var xRear: Float
    var halfWidth: Float
    var frontAxle: Float
    var rearAxle: Float
    var wheelRadius: Float
    var wheelWidth: Float
    var rimRadius: Float
    var top: Curve
    var belt: Curve
    var plan: Curve
    var rocker: Curve
    var bottom: Curve
    var cowlX: Float
    var roofFrontX: Float
    var roofRearX: Float
    var deckX: Float
    var roofHalf: Float
    var flare: Float
    var endRound: Float
    var shoulderDrop: Float
    var hasSpoiler: Bool
    var isOpenBed: Bool

    var noseRound: Float { endRound * 1.5 }
    var length: Float { xFront - xRear }

    static func make(_ style: BodyStyle) -> CarBlueprint {
        switch style {
        case .coupe: return coupe
        case .sedan: return sedan
        case .suv: return suv
        case .truck: return truck
        case .hatch: return hatch
        case .wagon: return wagon
        case .supercar: return supercar
        case .muscle: return muscle
        case .roadster: return roadster
        case .van: return van
        }
    }

    static let coupe = CarBlueprint(
        xFront: 2.30, xRear: -2.30, halfWidth: 0.94,
        frontAxle: 1.38, rearAxle: -1.32, wheelRadius: 0.345, wheelWidth: 0.27, rimRadius: 0.255,
        top: Curve([(2.30, 0.54), (2.22, 0.63), (2.02, 0.70), (1.55, 0.80), (1.00, 0.91), (0.86, 0.95), (0.42, 1.19), (0.12, 1.30), (-0.25, 1.33), (-0.72, 1.27), (-1.20, 1.12), (-1.56, 1.00), (-2.04, 0.98), (-2.24, 0.93), (-2.30, 0.74)]),
        belt: Curve([(2.30, 0.60), (2.05, 0.66), (1.55, 0.76), (0.95, 0.86), (0.0, 0.88), (-1.0, 0.93), (-1.6, 0.955), (-2.1, 0.93), (-2.30, 0.78)]),
        plan: Curve([(2.30, 0.72), (2.16, 0.83), (1.85, 0.95), (1.38, 1.0), (0.60, 0.97), (-0.20, 0.96), (-1.0, 0.99), (-1.35, 1.0), (-1.90, 0.95), (-2.20, 0.83), (-2.30, 0.70)]),
        rocker: Curve([(2.30, 0.30), (1.9, 0.27), (1.0, 0.24), (-1.0, 0.24), (-1.9, 0.29), (-2.30, 0.36)]),
        bottom: Curve([(2.30, 0.20), (1.9, 0.15), (1.0, 0.135), (-1.0, 0.135), (-1.9, 0.18), (-2.30, 0.28)]),
        cowlX: 0.92, roofFrontX: 0.18, roofRearX: -0.80, deckX: -1.52,
        roofHalf: 0.60, flare: 0.030, endRound: 0.13, shoulderDrop: 0.05, hasSpoiler: true, isOpenBed: false)

    static let sedan = CarBlueprint(
        xFront: 2.42, xRear: -2.42, halfWidth: 0.95,
        frontAxle: 1.50, rearAxle: -1.42, wheelRadius: 0.345, wheelWidth: 0.26, rimRadius: 0.25,
        top: Curve([(2.42, 0.56), (2.34, 0.66), (2.12, 0.75), (1.65, 0.85), (1.10, 0.97), (0.98, 1.00), (0.52, 1.28), (0.20, 1.41), (-0.35, 1.43), (-0.85, 1.38), (-1.30, 1.20), (-1.58, 1.09), (-2.12, 1.06), (-2.36, 1.00), (-2.42, 0.78)]),
        belt: Curve([(2.42, 0.62), (2.1, 0.70), (1.6, 0.81), (1.0, 0.92), (0.0, 0.94), (-1.0, 0.99), (-1.65, 1.03), (-2.2, 1.00), (-2.42, 0.82)]),
        plan: Curve([(2.42, 0.72), (2.28, 0.84), (1.95, 0.96), (1.5, 1.0), (0.6, 0.98), (-0.3, 0.98), (-1.1, 0.995), (-1.45, 1.0), (-2.0, 0.95), (-2.32, 0.84), (-2.42, 0.70)]),
        rocker: Curve([(2.42, 0.31), (2.0, 0.28), (1.1, 0.25), (-1.1, 0.25), (-2.0, 0.30), (-2.42, 0.38)]),
        bottom: Curve([(2.42, 0.21), (2.0, 0.16), (1.1, 0.14), (-1.1, 0.14), (-2.0, 0.19), (-2.42, 0.30)]),
        cowlX: 1.02, roofFrontX: 0.24, roofRearX: -0.92, deckX: -1.56,
        roofHalf: 0.62, flare: 0.022, endRound: 0.13, shoulderDrop: 0.05, hasSpoiler: false, isOpenBed: false)

    static let suv = CarBlueprint(
        xFront: 2.42, xRear: -2.42, halfWidth: 0.99,
        frontAxle: 1.50, rearAxle: -1.46, wheelRadius: 0.40, wheelWidth: 0.28, rimRadius: 0.265,
        top: Curve([(2.42, 0.78), (2.34, 0.92), (2.12, 1.04), (1.65, 1.14), (1.20, 1.22), (1.08, 1.25), (0.68, 1.62), (0.35, 1.76), (-0.5, 1.79), (-1.5, 1.76), (-2.05, 1.68), (-2.32, 1.52), (-2.42, 1.10)]),
        belt: Curve([(2.42, 0.88), (2.1, 0.99), (1.6, 1.09), (1.1, 1.17), (0.0, 1.20), (-1.2, 1.24), (-2.2, 1.26), (-2.42, 1.10)]),
        plan: Curve([(2.42, 0.78), (2.28, 0.88), (1.95, 0.97), (1.5, 1.0), (0.6, 0.98), (-0.3, 0.98), (-1.1, 0.995), (-1.5, 1.0), (-2.05, 0.97), (-2.34, 0.88), (-2.42, 0.76)]),
        rocker: Curve([(2.42, 0.46), (2.0, 0.42), (1.1, 0.36), (-1.1, 0.36), (-2.0, 0.42), (-2.42, 0.50)]),
        bottom: Curve([(2.42, 0.38), (2.0, 0.28), (1.1, 0.22), (-1.1, 0.22), (-2.0, 0.28), (-2.42, 0.40)]),
        cowlX: 1.14, roofFrontX: 0.42, roofRearX: -1.60, deckX: -2.36,
        roofHalf: 0.70, flare: 0.030, endRound: 0.12, shoulderDrop: 0.06, hasSpoiler: false, isOpenBed: false)

    static let truck = CarBlueprint(
        xFront: 2.82, xRear: -2.82, halfWidth: 1.00,
        frontAxle: 1.82, rearAxle: -1.72, wheelRadius: 0.42, wheelWidth: 0.29, rimRadius: 0.27,
        top: Curve([(2.82, 0.92), (2.74, 1.08), (2.5, 1.20), (1.95, 1.28), (1.42, 1.34), (1.30, 1.38), (0.92, 1.76), (0.62, 1.90), (-0.2, 1.92), (-0.62, 1.88), (-0.72, 1.40), (-0.86, 1.33), (-2.6, 1.33), (-2.78, 1.30), (-2.82, 1.05)]),
        belt: Curve([(2.82, 1.0), (2.45, 1.13), (1.9, 1.22), (1.35, 1.30), (0.0, 1.33), (-0.7, 1.33), (-2.7, 1.32), (-2.82, 1.14)]),
        plan: Curve([(2.82, 0.80), (2.66, 0.90), (2.3, 0.98), (1.82, 1.0), (0.6, 0.98), (-0.6, 0.98), (-1.3, 1.0), (-2.0, 1.0), (-2.6, 0.98), (-2.82, 0.92)]),
        rocker: Curve([(2.82, 0.56), (2.3, 0.50), (1.3, 0.42), (-1.3, 0.42), (-2.3, 0.52), (-2.82, 0.60)]),
        bottom: Curve([(2.82, 0.46), (2.3, 0.34), (1.3, 0.28), (-1.3, 0.28), (-2.3, 0.40), (-2.82, 0.50)]),
        cowlX: 1.36, roofFrontX: 0.68, roofRearX: -0.45, deckX: -0.72,
        roofHalf: 0.72, flare: 0.035, endRound: 0.10, shoulderDrop: 0.06, hasSpoiler: false, isOpenBed: true)

    static let hatch = CarBlueprint(
        xFront: 2.14, xRear: -2.14, halfWidth: 0.91,
        frontAxle: 1.32, rearAxle: -1.30, wheelRadius: 0.33, wheelWidth: 0.25, rimRadius: 0.24,
        top: Curve([(2.14, 0.58), (2.06, 0.68), (1.86, 0.78), (1.42, 0.90), (0.98, 1.02), (0.86, 1.05), (0.42, 1.34), (0.12, 1.45), (-0.5, 1.46), (-1.15, 1.40), (-1.62, 1.28), (-1.95, 1.12), (-2.08, 1.00), (-2.14, 0.78)]),
        belt: Curve([(2.14, 0.64), (1.86, 0.74), (1.4, 0.86), (0.92, 0.96), (0.0, 0.98), (-1.0, 1.02), (-1.8, 1.05), (-2.14, 0.84)]),
        plan: Curve([(2.14, 0.72), (2.0, 0.84), (1.7, 0.96), (1.32, 1.0), (0.6, 0.98), (-0.3, 0.98), (-1.0, 0.995), (-1.35, 1.0), (-1.85, 0.96), (-2.08, 0.86), (-2.14, 0.74)]),
        rocker: Curve([(2.14, 0.32), (1.75, 0.29), (1.0, 0.25), (-1.0, 0.25), (-1.75, 0.30), (-2.14, 0.38)]),
        bottom: Curve([(2.14, 0.22), (1.75, 0.17), (1.0, 0.14), (-1.0, 0.14), (-1.75, 0.18), (-2.14, 0.30)]),
        cowlX: 0.90, roofFrontX: 0.18, roofRearX: -1.20, deckX: -2.00,
        roofHalf: 0.60, flare: 0.022, endRound: 0.12, shoulderDrop: 0.05, hasSpoiler: true, isOpenBed: false)

    static let wagon = CarBlueprint(
        xFront: 2.42, xRear: -2.42, halfWidth: 0.95,
        frontAxle: 1.50, rearAxle: -1.44, wheelRadius: 0.345, wheelWidth: 0.27, rimRadius: 0.25,
        top: Curve([(2.42, 0.56), (2.34, 0.66), (2.12, 0.75), (1.65, 0.85), (1.10, 0.97), (0.98, 1.00), (0.52, 1.28), (0.20, 1.40), (-0.6, 1.42), (-1.5, 1.38), (-2.05, 1.26), (-2.32, 1.08), (-2.42, 0.80)]),
        belt: Curve([(2.42, 0.62), (2.1, 0.70), (1.6, 0.81), (1.0, 0.92), (0.0, 0.94), (-1.0, 0.98), (-2.1, 1.02), (-2.42, 0.86)]),
        plan: Curve([(2.42, 0.72), (2.28, 0.84), (1.95, 0.96), (1.5, 1.0), (0.6, 0.98), (-0.3, 0.98), (-1.1, 0.995), (-1.45, 1.0), (-2.0, 0.96), (-2.34, 0.86), (-2.42, 0.74)]),
        rocker: Curve([(2.42, 0.31), (2.0, 0.28), (1.1, 0.25), (-1.1, 0.25), (-2.0, 0.30), (-2.42, 0.38)]),
        bottom: Curve([(2.42, 0.21), (2.0, 0.16), (1.1, 0.14), (-1.1, 0.14), (-2.0, 0.19), (-2.42, 0.30)]),
        cowlX: 1.02, roofFrontX: 0.24, roofRearX: -1.55, deckX: -2.28,
        roofHalf: 0.62, flare: 0.024, endRound: 0.12, shoulderDrop: 0.05, hasSpoiler: false, isOpenBed: false)

    static let supercar = CarBlueprint(
        xFront: 2.28, xRear: -2.28, halfWidth: 1.00,
        frontAxle: 1.34, rearAxle: -1.36, wheelRadius: 0.335, wheelWidth: 0.31, rimRadius: 0.255,
        top: Curve([(2.28, 0.46), (2.20, 0.55), (1.95, 0.66), (1.45, 0.79), (1.05, 0.84), (0.92, 0.86), (0.42, 1.10), (0.05, 1.19), (-0.35, 1.20), (-0.85, 1.12), (-1.40, 1.01), (-1.85, 0.95), (-2.20, 0.93), (-2.28, 0.74)]),
        belt: Curve([(2.28, 0.52), (1.95, 0.63), (1.45, 0.76), (0.95, 0.81), (0.2, 0.80), (-0.6, 0.87), (-1.4, 0.95), (-2.1, 0.91), (-2.28, 0.74)]),
        plan: Curve([(2.28, 0.68), (2.12, 0.82), (1.75, 0.95), (1.34, 0.99), (0.6, 0.93), (-0.2, 0.91), (-1.0, 0.98), (-1.40, 1.0), (-1.95, 0.97), (-2.22, 0.88), (-2.28, 0.76)]),
        rocker: Curve([(2.28, 0.24), (1.9, 0.22), (1.0, 0.20), (-1.0, 0.20), (-1.9, 0.26), (-2.28, 0.34)]),
        bottom: Curve([(2.28, 0.16), (1.9, 0.12), (1.0, 0.11), (-1.0, 0.11), (-1.9, 0.16), (-2.28, 0.28)]),
        cowlX: 0.95, roofFrontX: 0.10, roofRearX: -0.72, deckX: -1.70,
        roofHalf: 0.56, flare: 0.045, endRound: 0.12, shoulderDrop: 0.03, hasSpoiler: true, isOpenBed: false)

    static let muscle = CarBlueprint(
        xFront: 2.46, xRear: -2.46, halfWidth: 0.97,
        frontAxle: 1.56, rearAxle: -1.36, wheelRadius: 0.355, wheelWidth: 0.30, rimRadius: 0.26,
        top: Curve([(2.46, 0.66), (2.40, 0.78), (2.20, 0.84), (1.65, 0.91), (0.98, 0.98), (0.84, 1.01), (0.40, 1.24), (0.10, 1.34), (-0.30, 1.36), (-0.75, 1.30), (-1.20, 1.14), (-1.60, 1.06), (-2.20, 1.04), (-2.40, 1.00), (-2.46, 0.80)]),
        belt: Curve([(2.46, 0.72), (2.2, 0.80), (1.6, 0.87), (0.95, 0.92), (0.0, 0.93), (-1.0, 0.98), (-1.7, 1.01), (-2.3, 0.98), (-2.46, 0.82)]),
        plan: Curve([(2.46, 0.86), (2.34, 0.92), (2.0, 0.97), (1.56, 1.0), (0.6, 0.96), (-0.3, 0.96), (-1.0, 0.99), (-1.4, 1.0), (-2.0, 0.97), (-2.38, 0.90), (-2.46, 0.82)]),
        rocker: Curve([(2.46, 0.34), (2.0, 0.28), (1.0, 0.25), (-1.0, 0.25), (-2.0, 0.30), (-2.46, 0.38)]),
        bottom: Curve([(2.46, 0.24), (2.0, 0.16), (1.0, 0.14), (-1.0, 0.14), (-2.0, 0.19), (-2.46, 0.30)]),
        cowlX: 0.92, roofFrontX: 0.16, roofRearX: -0.78, deckX: -1.56,
        roofHalf: 0.62, flare: 0.04, endRound: 0.09, shoulderDrop: 0.05, hasSpoiler: true, isOpenBed: false)

    static let roadster = CarBlueprint(
        xFront: 2.20, xRear: -2.20, halfWidth: 0.92,
        frontAxle: 1.28, rearAxle: -1.24, wheelRadius: 0.33, wheelWidth: 0.26, rimRadius: 0.245,
        top: Curve([(2.20, 0.50), (2.12, 0.58), (1.92, 0.65), (1.45, 0.75), (0.95, 0.84), (0.72, 0.88), (0.48, 1.06), (0.30, 1.14), (0.18, 1.14), (0.05, 0.90), (-0.4, 0.92), (-0.72, 1.06), (-1.05, 1.02), (-1.45, 0.93), (-2.0, 0.92), (-2.16, 0.88), (-2.20, 0.70)]),
        belt: Curve([(2.20, 0.56), (1.92, 0.62), (1.45, 0.72), (0.9, 0.80), (0.0, 0.83), (-1.0, 0.88), (-1.6, 0.90), (-2.05, 0.88), (-2.20, 0.74)]),
        plan: Curve([(2.20, 0.72), (2.06, 0.83), (1.78, 0.95), (1.28, 1.0), (0.6, 0.97), (-0.2, 0.96), (-0.9, 0.99), (-1.28, 1.0), (-1.82, 0.96), (-2.12, 0.85), (-2.20, 0.72)]),
        rocker: Curve([(2.20, 0.28), (1.8, 0.26), (1.0, 0.23), (-1.0, 0.23), (-1.8, 0.28), (-2.20, 0.34)]),
        bottom: Curve([(2.20, 0.19), (1.8, 0.14), (1.0, 0.125), (-1.0, 0.125), (-1.8, 0.17), (-2.20, 0.26)]),
        cowlX: 0.76, roofFrontX: 0.34, roofRearX: 0.20, deckX: 0.0,
        roofHalf: 0.58, flare: 0.03, endRound: 0.12, shoulderDrop: 0.05, hasSpoiler: false, isOpenBed: false)

    static let van = CarBlueprint(
        xFront: 2.52, xRear: -2.52, halfWidth: 0.99,
        frontAxle: 1.62, rearAxle: -1.58, wheelRadius: 0.36, wheelWidth: 0.25, rimRadius: 0.24,
        top: Curve([(2.52, 0.80), (2.44, 0.96), (2.2, 1.10), (1.85, 1.20), (1.62, 1.28), (1.50, 1.32), (1.0, 1.68), (0.55, 1.80), (-0.8, 1.84), (-2.0, 1.82), (-2.42, 1.70), (-2.52, 1.10)]),
        belt: Curve([(2.52, 0.92), (2.2, 1.04), (1.8, 1.15), (1.5, 1.22), (0.0, 1.24), (-2.2, 1.28), (-2.52, 1.10)]),
        plan: Curve([(2.52, 0.80), (2.38, 0.90), (2.05, 0.98), (1.62, 1.0), (0.6, 0.99), (-1.2, 0.99), (-2.2, 0.98), (-2.46, 0.92), (-2.52, 0.86)]),
        rocker: Curve([(2.52, 0.44), (2.1, 0.40), (1.2, 0.34), (-1.2, 0.34), (-2.1, 0.40), (-2.52, 0.46)]),
        bottom: Curve([(2.52, 0.34), (2.1, 0.26), (1.2, 0.20), (-1.2, 0.20), (-2.1, 0.26), (-2.52, 0.36)]),
        cowlX: 1.56, roofFrontX: 0.70, roofRearX: -2.0, deckX: -2.48,
        roofHalf: 0.74, flare: 0.02, endRound: 0.10, shoulderDrop: 0.06, hasSpoiler: false, isOpenBed: false)
}

// MARK: - Loft

/// Builds the body surface by lofting cross sections along the car.
/// Section parameter v: 0 = top center, 1 = bottom center, with control points every 1/8.
struct CarLoft {
    static let samplesPerSegment = [7, 4, 7, 7, 5, 4, 3, 3]

    let bp: CarBlueprint
    let stations: [Float]
    let sectionCount: Int
    let vParams: [Float]
    /// positions[station][sample] on the +z side, before mirroring.
    private(set) var grid: [[SIMD3<Float>]] = []
    /// 0 = normal skin, 1 = hidden inside a wheel well (rendered black).
    private(set) var well: [[Float]] = []

    init(_ bp: CarBlueprint) {
        self.bp = bp
        var st: [Float] = []
        // Rounded nose
        let capSteps = 18
        let noseRound = bp.noseRound, tailRound = bp.endRound
        for i in 0..<capSteps {
            let a = Float(i) / Float(capSteps) * .pi / 2
            st.append(bp.xFront - noseRound * (1 - sin(.pi / 2 - a)))
        }
        // Body, denser around the arches so they come out round
        var x = bp.xFront - noseRound
        let xEnd = bp.xRear + tailRound
        while x > xEnd {
            st.append(x)
            let nearArch = abs(x - bp.frontAxle) < bp.wheelRadius + 0.18 || abs(x - bp.rearAxle) < bp.wheelRadius + 0.18
            x -= nearArch ? 0.016 : 0.034
        }
        // Rounded tail
        for i in 0...capSteps {
            let a = Float(capSteps - i) / Float(capSteps) * .pi / 2
            st.append(bp.xRear + tailRound * (1 - sin(.pi / 2 - a)))
        }
        stations = st

        var vs: [Float] = []
        for (seg, n) in Self.samplesPerSegment.enumerated() {
            for k in 0..<n { vs.append((Float(seg) + Float(k) / Float(n)) / 8) }
        }
        vs.append(1)
        vParams = vs
        sectionCount = vs.count

        grid.reserveCapacity(st.count)
        well.reserveCapacity(st.count)
        for sx in st {
            let raw = Self.section(bp: bp, x: sx, vs: vs)
            var row: [SIMD3<Float>] = []
            var w: [Float] = []
            row.reserveCapacity(raw.count)
            for p in raw {
                let (q, hidden) = Self.applyArches(bp: bp, p: SIMD3(sx, p.y, p.x))
                row.append(q)
                w.append(hidden)
            }
            grid.append(row)
            well.append(w)
        }
    }

    /// The nine control points of a section at x, as (z, y) on the positive side.
    static func controlPoints(bp: CarBlueprint, x: Float) -> [SIMD2<Float>] {
        let w = bp.halfWidth * bp.plan(x)
        let top = bp.top(x)
        let cabinIn = smoothstep(bp.cowlX, bp.roofFrontX, x)
        let cabinOut = 1 - smoothstep(bp.roofRearX, bp.deckX, x)
        let cabin = min(cabinIn, cabinOut)

        let crown = lerp(0.045, 0.030, cabin)
        let railY = top - crown
        let hoodRail = w * 0.76
        let railZ = lerp(hoodRail, min(bp.roofHalf, w * 0.72), cabin)
        var beltY = bp.belt(x)
        beltY = min(beltY, railY - 0.012)
        let beltZ = w - lerp(0.030, 0.085, cabin)
        let shoulderY = beltY - bp.shoulderDrop
        let rockerY = bp.rocker(x)
        let bottomY = min(bp.bottom(x), rockerY - 0.02)
        let bellyY = lerp(shoulderY, rockerY, 0.52)

        return [
            SIMD2(0, top),
            SIMD2(railZ * 0.55, top - crown * 0.22),
            SIMD2(railZ, railY),
            SIMD2(beltZ, beltY),
            SIMD2(w, shoulderY),
            SIMD2(w - 0.018, bellyY),
            SIMD2(w - 0.040, rockerY),
            SIMD2(w - 0.20, bottomY + 0.012),
            SIMD2(0, bottomY),
        ]
    }

    private static func catmull(_ p0: SIMD2<Float>, _ p1: SIMD2<Float>, _ p2: SIMD2<Float>, _ p3: SIMD2<Float>, _ t: Float) -> SIMD2<Float> {
        // Centripetal Catmull-Rom: no loops or overshoot when spacing varies.
        func tj(_ ti: Float, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { ti + max(pow(simd_length(b - a), 0.5), 1e-4) }
        let t0: Float = 0
        let t1 = tj(t0, p0, p1), t2 = tj(t1, p1, p2), t3 = tj(t2, p2, p3)
        let u = t1 + (t2 - t1) * t
        let a1 = (t1 - u) / (t1 - t0) * p0 + (u - t0) / (t1 - t0) * p1
        let a2 = (t2 - u) / (t2 - t1) * p1 + (u - t1) / (t2 - t1) * p2
        let a3 = (t3 - u) / (t3 - t2) * p2 + (u - t2) / (t3 - t2) * p3
        let b1 = (t2 - u) / (t2 - t0) * a1 + (u - t0) / (t2 - t0) * a2
        let b2 = (t3 - u) / (t3 - t1) * a2 + (u - t1) / (t3 - t1) * a3
        return (t2 - u) / (t2 - t1) * b1 + (u - t1) / (t2 - t1) * b2
    }

    /// One section as (z, y) samples, with the rounded nose and tail applied.
    static func section(bp: CarBlueprint, x: Float, vs: [Float]) -> [SIMD2<Float>] {
        let cp = controlPoints(bp: bp, x: x)
        var pts: [SIMD2<Float>] = []
        pts.reserveCapacity(vs.count)
        for v in vs {
            let seg = min(Int(v * 8), 7)
            let t = v * 8 - Float(seg)
            let p0 = seg > 0 ? cp[seg - 1] : SIMD2(-cp[1].x, cp[1].y)
            let p1 = cp[seg], p2 = cp[seg + 1]
            let p3 = seg < 7 ? cp[seg + 2] : SIMD2(-cp[7].x, cp[7].y)
            var q = catmull(p0, p1, p2, p3, t)
            q.x = max(q.x, 0)
            pts.append(q)
        }
        // Rounded ends: the section closes onto a horizontal bar, so the fascia is a clean wide face
        // instead of everything pinching into one point.
        let capF = bp.xFront - bp.noseRound
        let capR = bp.xRear + bp.endRound
        var d: Float = 0
        var kzEnd: Float = 1
        var noseHeight: Float = 0.55
        if x > capF {
            d = min((x - capF) / bp.noseRound, 1)
            kzEnd = 0.70
            noseHeight = 0.52
        } else if x < capR {
            d = min((capR - x) / bp.endRound, 1)
            kzEnd = 0.80
            noseHeight = 0.62
        }
        if d > 0 {
            let k = sqrt(max(1 - d * d, 0))
            let kz = kzEnd + (1 - kzEnd) * k
            let yc = cp[8].y + (cp[0].y - cp[8].y) * noseHeight
            for i in pts.indices {
                pts[i] = SIMD2(pts[i].x * kz, yc + (pts[i].y - yc) * k)
            }
        }
        return pts
    }

    /// Cuts the wheel arches and adds the fender flare.
    private static func applyArches(bp: CarBlueprint, p: SIMD3<Float>) -> (SIMD3<Float>, Float) {
        var q = p
        var hidden: Float = 0
        let cy = bp.wheelRadius
        let R = bp.wheelRadius + 0.052
        let outer = smoothstep(0.42, 0.62, abs(p.z) / bp.halfWidth)
        for ax in [bp.frontAxle, bp.rearAxle] {
            let dx = p.x - ax
            if abs(dx) < R && abs(p.z) > 0.38 * bp.halfWidth {
                let arcY = cy + sqrt(max(R * R - dx * dx, 0))
                if p.y < arcY {
                    q.y = arcY
                    hidden = 1
                }
            }
            let d = sqrt(dx * dx + (q.y - cy) * (q.y - cy))
            if d >= R - 0.001 {
                let f = 1 - smoothstep(0, 0.30, d - R)
                q.z += bp.flare * f * outer * (q.z >= 0 ? 1 : -1)
            }
        }
        return (q, hidden)
    }

    /// Where the body surface sits along x for a point (z, y) seen from the front or back.
    /// Used to lay lights and vents onto the fascia. Bisects between sections so it is smooth, not stepped.
    func fasciaX(z: Float, y: Float, front: Bool) -> Float? {
        let az = abs(z)
        let order = front ? Array(stations.indices) : Array(stations.indices.reversed())
        var prev: Int? = nil
        for i in order {
            if inside(row: grid[i], z: az, y: y) {
                guard let p = prev else { return stations[i] }
                var outsideX = stations[p], insideX = stations[i]
                for _ in 0..<7 {
                    let mid = (outsideX + insideX) * 0.5
                    let raw = Self.section(bp: bp, x: mid, vs: vParams)
                    let row = raw.map { SIMD3<Float>(mid, $0.y, $0.x) }
                    if inside(row: row, z: az, y: y) { insideX = mid } else { outsideX = mid }
                }
                return insideX
            }
            prev = i
        }
        return nil
    }

    private func inside(row: [SIMD3<Float>], z: Float, y: Float) -> Bool {
        var hit = false
        var j = row.count - 1
        // The section plus its mirror closes across the centerline.
        for k in 0..<row.count {
            let a = row[k], b = row[j]
            if (a.y > y) != (b.y > y) {
                let zCross = a.z + (y - a.y) / (b.y - a.y + 1e-6) * (b.z - a.z)
                if z < zCross { hit.toggle() }
            }
            j = k
        }
        return hit
    }

    func fasciaPoint(z: Float, y: Float, front: Bool, lift: Float = 0.004) -> SIMD3<Float>? {
        guard let x = fasciaX(z: z, y: y, front: front) else { return nil }
        return SIMD3(x + (front ? lift : -lift), y, z)
    }

    // MARK: Geometry out

    /// u = station fraction, v = section parameter. Same mapping used by the paint map.
    func u(forX x: Float) -> Float {
        var lo = 0, hi = stations.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if stations[mid] >= x { lo = mid } else { hi = mid }
        }
        let span = stations[lo] - stations[hi]
        let f = span > 1e-5 ? (stations[lo] - x) / span : 0
        return (Float(lo) + f) / Float(stations.count - 1)
    }

    func makeBodyGeometry() -> SCNGeometry {
        let nS = stations.count, nV = sectionCount
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var colors: [SIMD3<Float>] = []
        positions.reserveCapacity(nS * nV * 2)
        normals.reserveCapacity(nS * nV * 2)
        uvs.reserveCapacity(nS * nV * 2)
        colors.reserveCapacity(nS * nV * 2)

        // Grid normals on the +z side.
        var gridN = [[SIMD3<Float>]](repeating: [SIMD3<Float>](repeating: .zero, count: nV), count: nS)
        for i in 0..<nS {
            for j in 0..<nV {
                let a = grid[min(i + 1, nS - 1)][j] - grid[max(i - 1, 0)][j]
                let b = grid[i][min(j + 1, nV - 1)] - grid[i][max(j - 1, 0)]
                var n = simd_cross(b, a)
                let len = simd_length(n)
                n = len > 1e-7 ? n / len : SIMD3(0, 1, 0)
                // Outward check: on the +z side the skin faces away from the section center.
                let c = SIMD3<Float>(grid[i][j].x, (bp.top(grid[i][j].x) + bp.bottom(grid[i][j].x)) * 0.5, 0)
                if simd_dot(n, grid[i][j] - c) < 0 { n = -n }
                gridN[i][j] = n
            }
        }

        // Light smoothing along the car hides the small steps between stations in reflections.
        for _ in 0..<3 {
            var next = gridN
            for i in 1..<(nS - 1) {
                for j in 0..<nV where well[i][j] < 0.5 && well[i - 1][j] < 0.5 && well[i + 1][j] < 0.5 {
                    next[i][j] = simd_normalize(gridN[i - 1][j] + gridN[i][j] * 2 + gridN[i + 1][j])
                }
            }
            gridN = next
        }

        for side in 0..<2 {
            let sign: Float = side == 0 ? 1 : -1
            for i in 0..<nS {
                for j in 0..<nV {
                    let p = grid[i][j]
                    let n = gridN[i][j]
                    positions.append(SIMD3(p.x, p.y, p.z * sign))
                    normals.append(SIMD3(n.x, n.y, n.z * sign))
                    uvs.append(SIMD2(Float(i) / Float(nS - 1), vParams[j]))
                    let dark: Float = well[i][j] > 0.5 ? 0 : 1
                    colors.append(SIMD3(dark, dark, dark))
                }
            }
        }

        var indices: [UInt32] = []
        indices.reserveCapacity((nS - 1) * (nV - 1) * 12)
        for side in 0..<2 {
            let base = UInt32(side * nS * nV)
            for i in 0..<(nS - 1) {
                for j in 0..<(nV - 1) {
                    let a = base + UInt32(i * nV + j)
                    let b = base + UInt32((i + 1) * nV + j)
                    let c = base + UInt32((i + 1) * nV + j + 1)
                    let d = base + UInt32(i * nV + j + 1)
                    if side == 0 {
                        indices.append(contentsOf: [a, b, c, a, c, d])
                    } else {
                        indices.append(contentsOf: [a, c, b, a, d, c])
                    }
                }
            }
        }
        return Self.geometry(positions: positions, normals: normals, uvs: uvs, colors: colors, indices: indices)
    }

    static func geometry(positions: [SIMD3<Float>], normals: [SIMD3<Float>], uvs: [SIMD2<Float>], colors: [SIMD3<Float>]? = nil, indices: [UInt32], primitive: SCNGeometryPrimitiveType = .triangles) -> SCNGeometry {
        var flatP = [Float](); flatP.reserveCapacity(positions.count * 3)
        for p in positions { flatP.append(contentsOf: [p.x, p.y, p.z]) }
        var flatN = [Float](); flatN.reserveCapacity(normals.count * 3)
        for p in normals { flatN.append(contentsOf: [p.x, p.y, p.z]) }
        var flatUV = [Float](); flatUV.reserveCapacity(uvs.count * 2)
        for p in uvs { flatUV.append(contentsOf: [p.x, p.y]) }

        func source(_ data: [Float], _ semantic: SCNGeometrySource.Semantic, _ comps: Int) -> SCNGeometrySource {
            let d = data.withUnsafeBufferPointer { Data(buffer: $0) }
            return SCNGeometrySource(data: d, semantic: semantic, vectorCount: data.count / comps, usesFloatComponents: true, componentsPerVector: comps, bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0, dataStride: MemoryLayout<Float>.size * comps)
        }
        var sources = [source(flatP, .vertex, 3), source(flatN, .normal, 3), source(flatUV, .texcoord, 2)]
        if let colors {
            var flatC = [Float](); flatC.reserveCapacity(colors.count * 3)
            for p in colors { flatC.append(contentsOf: [p.x, p.y, p.z]) }
            sources.append(source(flatC, .color, 3))
        }
        let idx = indices.withUnsafeBufferPointer { Data(buffer: $0) }
        let primitiveCount: Int
        switch primitive {
        case .triangles: primitiveCount = indices.count / 3
        case .line: primitiveCount = indices.count / 2
        case .point: primitiveCount = indices.count
        default: primitiveCount = indices.count / 3
        }
        let element = SCNGeometryElement(data: idx, primitiveType: primitive, primitiveCount: primitiveCount, bytesPerIndex: MemoryLayout<UInt32>.size)
        return SCNGeometry(sources: sources, elements: [element])
    }

    /// Dense surface samples used by the particle swarm. Returns target position and a random start.
    func surfaceSamples(count: Int, seed: UInt64 = 7) -> SCNGeometry {
        var rng = SplitMix(seed: seed)
        let nS = stations.count, nV = sectionCount
        var positions: [SIMD3<Float>] = []
        var starts: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        positions.reserveCapacity(count); starts.reserveCapacity(count); uvs.reserveCapacity(count)
        for _ in 0..<count {
            let i = Int(rng.next01() * Float(nS - 2))
            let j = Int(rng.next01() * Float(nV - 2))
            let a = rng.next01(), b = rng.next01()
            let p0 = grid[i][j], p1 = grid[i + 1][j], p2 = grid[i][j + 1], p3 = grid[i + 1][j + 1]
            var p = (p0 * (1 - a) + p1 * a) * (1 - b) + (p2 * (1 - a) + p3 * a) * b
            if rng.next01() > 0.5 { p.z = -p.z }
            positions.append(p)
            // Starts in a wide swirling ring around the car.
            let ang = rng.next01() * .pi * 2
            let r = 2.4 + rng.next01() * 3.4
            starts.append(SIMD3(cos(ang) * r, rng.next01() * 3.0 - 0.2, sin(ang) * r))
            uvs.append(SIMD2(rng.next01(), rng.next01()))
        }
        return Self.geometry(positions: positions, normals: starts, uvs: uvs, indices: (0..<UInt32(count)).map { $0 }, primitive: .point)
    }
}

struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func next01() -> Float { Float(next() >> 40) / Float(1 << 24) }
}

// MARK: - Lathe (wheels)

enum Lathe {
    /// Revolves (radius, axial) points around the z axis.
    static func make(profile: [SIMD2<Float>], segments: Int = 72) -> SCNGeometry {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        // Duplicate points per segment for hard edges where profile turns sharply.
        for s in 0...segments {
            let a = Float(s) / Float(segments) * .pi * 2
            let ca = cos(a), sa = sin(a)
            for k in 0..<profile.count {
                let p = profile[k]
                let prev = profile[max(k - 1, 0)]
                let next = profile[min(k + 1, profile.count - 1)]
                let t = simd_normalize(next - prev + SIMD2(1e-5, 0))
                // Normal in the (r, z) plane, facing away from the axis along the profile direction.
                let n2 = SIMD2<Float>(t.y, -t.x)
                positions.append(SIMD3(p.x * ca, p.x * sa, p.y))
                normals.append(simd_normalize(SIMD3(n2.x * ca, n2.x * sa, n2.y)))
                uvs.append(SIMD2(Float(s) / Float(segments), Float(k) / Float(max(profile.count - 1, 1))))
            }
        }
        let n = profile.count
        for s in 0..<segments {
            for k in 0..<(n - 1) {
                let a = UInt32(s * n + k)
                let b = UInt32((s + 1) * n + k)
                let c = UInt32((s + 1) * n + k + 1)
                let d = UInt32(s * n + k + 1)
                indices.append(contentsOf: [a, b, c, a, c, d])
            }
        }
        return CarLoft.geometry(positions: positions, normals: normals, uvs: uvs, indices: indices)
    }

    /// A thick curved block around the z axis (brake caliper).
    static func arcBlock(inner: Float, outer: Float, from a0: Float, to a1: Float, front: Float, back: Float, steps: Int = 14) -> SCNGeometry {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        func quad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>) {
            let base = UInt32(positions.count)
            let n = simd_normalize(simd_cross(b - a, d - a))
            positions.append(contentsOf: [a, b, c, d])
            normals.append(contentsOf: [n, n, n, n])
            uvs.append(contentsOf: [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)])
            indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
        }
        for i in 0..<steps {
            let t0 = a0 + (a1 - a0) * Float(i) / Float(steps)
            let t1 = a0 + (a1 - a0) * Float(i + 1) / Float(steps)
            let c0 = SIMD2<Float>(cos(t0), sin(t0)), c1 = SIMD2<Float>(cos(t1), sin(t1))
            func p(_ c: SIMD2<Float>, _ r: Float, _ z: Float) -> SIMD3<Float> { SIMD3(c.x * r, c.y * r, z) }
            quad(p(c0, inner, front), p(c0, outer, front), p(c1, outer, front), p(c1, inner, front))
            quad(p(c0, outer, front), p(c0, outer, back), p(c1, outer, back), p(c1, outer, front))
            quad(p(c1, inner, front), p(c1, inner, back), p(c0, inner, back), p(c0, inner, front))
        }
        let c0 = SIMD2<Float>(cos(a0), sin(a0)), c1 = SIMD2<Float>(cos(a1), sin(a1))
        func p(_ c: SIMD2<Float>, _ r: Float, _ z: Float) -> SIMD3<Float> { SIMD3(c.x * r, c.y * r, z) }
        quad(p(c0, inner, back), p(c0, outer, back), p(c0, outer, front), p(c0, inner, front))
        quad(p(c1, inner, front), p(c1, outer, front), p(c1, outer, back), p(c1, inner, back))
        return CarLoft.geometry(positions: positions, normals: normals, uvs: uvs, indices: indices)
    }

    /// Spokes for a rim. Axis is z, outer face at +z.
    static func spokes(count: Int, hub: Float, rim: Float, depth: Float, face: Float, doubled: Bool) -> SCNGeometry {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt32] = []

        func addQuad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>) {
            let base = UInt32(positions.count)
            let n = simd_normalize(simd_cross(b - a, d - a))
            positions.append(contentsOf: [a, b, c, d])
            normals.append(contentsOf: [n, n, n, n])
            uvs.append(contentsOf: [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)])
            indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
        }

        func spoke(angle: Float, splay: Float) {
            let dirIn = SIMD2<Float>(cos(angle), sin(angle))
            let dirOut = SIMD2<Float>(cos(angle + splay), sin(angle + splay))
            let wi: Float = 0.0105, wo: Float = 0.0075
            let perpI = SIMD2<Float>(-dirIn.y, dirIn.x)
            let perpO = SIMD2<Float>(-dirOut.y, dirOut.x)
            let i = dirIn * hub, o = dirOut * rim
            let zOutHub = face, zOutRim = face - 0.012
            let zInHub = face - depth, zInRim = face - depth * 0.8
            func v(_ c: SIMD2<Float>, _ perp: SIMD2<Float>, _ w: Float, _ z: Float) -> SIMD3<Float> {
                let q = c + perp * w
                return SIMD3(q.x, q.y, z)
            }
            let a = v(i, perpI, -wi, zOutHub), b = v(o, perpO, -wo, zOutRim), c = v(o, perpO, wo, zOutRim), d = v(i, perpI, wi, zOutHub)
            let e = v(i, perpI, -wi, zInHub), f = v(o, perpO, -wo, zInRim), g = v(o, perpO, wo, zInRim), h = v(i, perpI, wi, zInHub)
            addQuad(a, b, c, d) // face
            addQuad(e, f, b, a) // side
            addQuad(d, c, g, h) // side
        }
        for k in 0..<count {
            let ang = Float(k) / Float(count) * .pi * 2
            if doubled {
                spoke(angle: ang - 0.10, splay: -0.20)
                spoke(angle: ang + 0.10, splay: 0.20)
            } else {
                spoke(angle: ang, splay: 0)
            }
        }
        return CarLoft.geometry(positions: positions, normals: normals, uvs: uvs, indices: indices)
    }
}
