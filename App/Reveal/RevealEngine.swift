import SceneKit
import SwiftUI
import UIKit

/// What the 2D overlay needs to know each frame.
struct RevealHUD: Equatable {
    var phase: Phase = .swarm
    var rpm: Double = 0
    var titleIn = false
    var statsProgress: Double = 0
    var finished = false
    var vertices = 0

    enum Phase: Equatable { case swarm, mesh, skin, ignition, launch, reveal }
}

/// Times, in seconds, of every beat. Audio and haptics line up with the same numbers.
enum RevealClock {
    static let swarmEnd = 1.5
    static let scanStart = 1.3
    static let scanEnd = 2.7
    static let skinEnd = 3.75
    static let lightsOn = 3.8
    static let revStart = 4.05
    static let launch = 6.0
    static let settled = 7.5
    static let titleIn = 6.75
    static let statsIn = 7.0
    static let finished = 8.3
}

/// Runs the whole cinematic. All 3D updates happen in the render callback.
final class RevealEngine: NSObject, ObservableObject, SCNSceneRendererDelegate {
    @Published private(set) var hud = RevealHUD()

    let stage: CarStage
    private let redline: Double
    private let electric: Bool
    private var startTime: TimeInterval?
    private var lastTime: TimeInterval = 0
    private var frozen: Double?
    private var rearAngle: Float = 0
    private var frontAngle: Float = 0
    private var scroll: Float = 0
    private var skipped = false
    private var turntableAngle: Float = 0
    private var dragVelocity: Float = 0
    private var lastPublish: TimeInterval = 0
    private let scale: Float
    private var shakeSeed: Float = 0

    /// Called once when the cinematic starts playing.
    var onStart: (() -> Void)?
    private var started = false

    init(style: BodyStyle, redline: Double, electric: Bool = false, freezeAt: Double? = nil) {
        stage = CarStage(style: style, highQuality: DeviceTier.current != .low)
        self.redline = redline
        self.electric = electric
        frozen = freezeAt
        scale = stage.rig.bp.length / 4.6
        super.init()
        if electric { stage.rig.removeExhaust() }
        stage.rig.reveal = 0
        stage.rig.wireAmount = 0
        stage.rig.swarmAmount = 0
        stage.rig.swarmProgress = 0
        stage.rig.lightsOn = 0
        stage.rig.surfaceGrid = 0
        stage.gridGlow = 0
        stage.scrollFloor(0)
    }

    func skip() {
        skipped = true
    }

    /// Drag on the finished car rotates it.
    func drag(_ dx: CGFloat) {
        turntableAngle += Float(dx) * 0.009
        dragVelocity = Float(dx) * 0.009 * 60
    }

    // MARK: Camera path

    private struct Shot {
        var t: Double
        var az: Float      // degrees around the car; 0 = side, 90 = nose, 180 = other side
        var h: Float
        var r: Float
        var tx: Float
        var ty: Float
        var fov: Float
        var cut: Bool = false
    }

    private lazy var shots: [Shot] = [
        Shot(t: 0.0, az: 8, h: 3.0, r: 8.4, tx: 0, ty: 0.55, fov: 40),
        Shot(t: 1.5, az: 34, h: 1.4, r: 7.4, tx: 0, ty: 0.58, fov: 38),
        Shot(t: 2.7, az: 56, h: 0.70, r: 6.8, tx: 0.1, ty: 0.58, fov: 38),
        Shot(t: 3.75, az: 70, h: 0.50, r: 4.6, tx: 0.55, ty: 0.56, fov: 46),
        Shot(t: 4.0, az: 72, h: 0.50, r: 4.4, tx: 0.6, ty: 0.56, fov: 46),
        // Cut to behind the car: exhaust and rear wheel fill the frame for the revs.
        Shot(t: 4.0, az: -52, h: 0.40, r: 4.8, tx: -1.0, ty: 0.50, fov: 44, cut: true),
        Shot(t: 6.0, az: -36, h: 0.32, r: 3.9, tx: -1.3, ty: 0.46, fov: 52),
        // Launch: low tracking shot from the side, very wide.
        Shot(t: 6.0, az: 18, h: 0.30, r: 3.4, tx: 0.2, ty: 0.42, fov: 80, cut: true),
        Shot(t: 6.7, az: 36, h: 0.55, r: 5.6, tx: 0.08, ty: 0.52, fov: 52),
        Shot(t: 7.5, az: 50, h: 1.0, r: 8.6, tx: 0, ty: 0.54, fov: 34),
    ]

    private func camera(at t: Double) -> (SIMD3<Float>, SIMD3<Float>, Float) {
        var a = shots[0], b = shots[0]
        for i in 0..<(shots.count - 1) {
            if t >= shots[i].t && t < shots[i + 1].t {
                a = shots[i]
                b = shots[i + 1]
                break
            }
            if t >= shots[i + 1].t { a = shots[i + 1]; b = shots[i + 1] }
        }
        let span = b.t - a.t
        var f = span > 0 ? Float((t - a.t) / span) : 1
        f = f * f * (3 - 2 * f)
        let az = lerp(a.az, b.az, f) * .pi / 180
        let h = lerp(a.h, b.h, f)
        let r = lerp(a.r, b.r, f) * scale
        let tx = lerp(a.tx, b.tx, f) * scale
        let ty = lerp(a.ty, b.ty, f)
        let fov = lerp(a.fov, b.fov, f)
        return (SIMD3(sin(az) * r, h, cos(az) * r), SIMD3(tx, ty, 0), fov)
    }

    // MARK: Engine curve

    /// RPM through the rev sequence. Blip, blip, then wind it out to the limiter.
    private func rpm(at t: Double) -> Double {
        if t < RevealClock.lightsOn { return 0 }
        let top = redline
        func pulse(_ t0: Double, _ peak: Double, rise: Double, fall: Double, base: Double) -> Double? {
            if t >= t0 && t < t0 + rise { return base + (peak - base) * ((t - t0) / rise) }
            if t >= t0 + rise && t < t0 + rise + fall {
                let d = (t - t0 - rise) / fall
                return peak + (base - peak) * (1 - pow(1 - d, 2))
            }
            return nil
        }
        let idle = 950.0
        if t < RevealClock.revStart {
            // Cranking and catching.
            let d = (t - RevealClock.lightsOn) / (RevealClock.revStart - RevealClock.lightsOn)
            return idle * 1.6 * sin(min(d, 1) * .pi / 2)
        }
        if let v = pulse(4.15, top * 0.55, rise: 0.16, fall: 0.40, base: idle) { return v }
        if let v = pulse(4.78, top * 0.72, rise: 0.18, fall: 0.34, base: idle) { return v }
        if t >= 5.32 && t < RevealClock.launch {
            // Long pull, then bouncing on the limiter.
            let d = (t - 5.32) / 0.5
            if d < 1 { return idle + (top - idle) * pow(d, 0.7) }
            return top - 180 * (0.5 + 0.5 * sin((t - 5.82) * 60))
        }
        if t >= RevealClock.launch {
            let d = min((t - RevealClock.launch) / 1.3, 1)
            return top * (1 - d) + idle * d
        }
        return idle + 25 * sin(t * 30)
    }

    private func smooth(_ a: Double, _ b: Double, _ t: Double) -> Float {
        Float(max(0, min(1, (t - a) / (b - a))).sstep)
    }

    // MARK: Frame

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        if startTime == nil {
            startTime = time
            lastTime = time
        }
        if !started {
            started = true
            let cb = onStart
            DispatchQueue.main.async { cb?() }
        }
        let dt = Float(min(time - lastTime, 0.05))
        lastTime = time
        if skipped, let s = startTime, time - s < RevealClock.settled {
            startTime = time - RevealClock.settled
        }
        var t = time - (startTime ?? time)
        if let frozen { t = frozen }
        update(t: t, dt: dt)

        if time - lastPublish > 1.0 / 30.0 || frozen != nil {
            lastPublish = time
            let next = makeHUD(t: t)
            if next != hud {
                DispatchQueue.main.async { [weak self] in self?.hud = next }
            }
        }
    }

    private func makeHUD(t: Double) -> RevealHUD {
        var h = RevealHUD()
        switch t {
        case ..<RevealClock.scanStart: h.phase = .swarm
        case ..<RevealClock.scanEnd: h.phase = .mesh
        case ..<RevealClock.lightsOn: h.phase = .skin
        case ..<RevealClock.launch: h.phase = .ignition
        case ..<RevealClock.titleIn: h.phase = .launch
        default: h.phase = .reveal
        }
        h.rpm = rpm(at: t)
        h.titleIn = t >= RevealClock.titleIn
        h.statsProgress = max(0, min(1, (t - RevealClock.statsIn) / 0.9))
        h.finished = t >= RevealClock.finished
        h.vertices = Int(min(1, t / RevealClock.scanEnd) * 26000)
        return h
    }

    private func update(t: Double, dt: Float) {
        let rig = stage.rig

        // Swarm -> wire -> skin
        rig.swarmAmount = smooth(0, 0.3, t) * (1 - smooth(1.5, 2.1, t))
        rig.swarmProgress = Float(min(1, t / RevealClock.swarmEnd))
        rig.wireAmount = smooth(1.1, 1.55, t) * (1 - smooth(3.2, 3.75, t))
        if t < RevealClock.scanEnd {
            rig.scan = Float((t - RevealClock.scanStart) / (RevealClock.scanEnd - RevealClock.scanStart))
            if t < RevealClock.scanStart { rig.scan = -0.05 }
        } else if t < RevealClock.skinEnd {
            rig.scan = 2
        }
        if t >= RevealClock.scanEnd {
            rig.reveal = Float(min(1, (t - RevealClock.scanEnd) / (RevealClock.skinEnd - RevealClock.scanEnd)))
        } else {
            rig.reveal = 0
        }
        rig.surfaceGrid = 0.14 * smooth(3.0, 3.8, t)

        // Lights: a hard flash, a flicker, then steady.
        if t < RevealClock.lightsOn {
            rig.lightsOn = 0
        } else {
            let d = t - RevealClock.lightsOn
            let flicker: Float = d < 0.09 ? 1.5 : (d < 0.15 ? 0.25 : (d < 0.22 ? 1.8 : 1))
            rig.lightsOn = flicker
        }

        // Stage
        stage.gridGlow = 0.22 * smooth(0.6, 1.8, t)
        stage.camera.bloomIntensity = CGFloat(1.0 + 1.4 * Double(1 - smooth(RevealClock.lightsOn, RevealClock.lightsOn + 0.5, t)) * (t >= RevealClock.lightsOn ? 1 : 0))

        // Engine
        let r = rpm(at: t)
        let load = Float(r / redline)
        var pos: SIMD3<Float>
        var target: SIMD3<Float>
        var fov: Float
        if t >= RevealClock.settled {
            // Idle on the turntable: car turns, camera holds.
            (pos, target, fov) = camera(at: RevealClock.settled)
            if dragVelocity != 0 {
                dragVelocity *= 0.92
                if abs(dragVelocity) < 0.001 { dragVelocity = 0 }
                turntableAngle += dragVelocity * dt
            } else {
                turntableAngle += 0.10 * dt
            }
        } else {
            (pos, target, fov) = camera(at: t)
        }
        stage.turntable.simdEulerAngles = SIMD3(0, turntableAngle, 0)

        // Vibration scales with revs and only exists while the engine is working.
        shakeSeed += dt * 61
        let shaking = t >= RevealClock.lightsOn && t < RevealClock.settled
        let chassisJitter = shaking ? load * load * 0.006 : 0
        let launchBoost: Float = t >= RevealClock.launch ? 1 - smooth(RevealClock.launch, RevealClock.launch + 0.9, t) : 0
        // Torque lean while revving, squat at launch.
        let lean = shaking && t < RevealClock.launch ? load * 0.012 : 0
        let squat = launchBoost * 0.032
        rig.chassis.simdEulerAngles = SIMD3(lean + sin(shakeSeed * 1.7) * chassisJitter * 0.6, 0, squat + sin(shakeSeed * 2.3) * chassisJitter)
        rig.chassis.simdPosition = SIMD3(0, sin(shakeSeed * 3.1) * chassisJitter * 1.2, 0)

        if shaking {
            let amp = (load * load * 0.012) + launchBoost * 0.05
            pos += SIMD3(sin(shakeSeed * 1.31), sin(shakeSeed * 1.77), sin(shakeSeed * 1.13)) * amp
            target += SIMD3(sin(shakeSeed * 0.91), sin(shakeSeed * 1.21), 0) * amp * 0.5
        }
        stage.setCamera(position: pos, target: target, fov: fov)

        // Wheels: rears break loose before launch, everything spins at launch.
        var rearSpeed: Float = 0, frontSpeed: Float = 0
        if t >= 5.5 && t < RevealClock.launch {
            rearSpeed = 55 * smooth(5.5, 5.9, t)
        } else if t >= RevealClock.launch && t < RevealClock.settled {
            let decay = 1 - smooth(RevealClock.launch, RevealClock.settled, t)
            rearSpeed = 95 * decay
            frontSpeed = 95 * decay
        }
        rearAngle += rearSpeed * dt
        frontAngle += frontSpeed * dt
        rig.spinWheels(toAngle: frontAngle, rearOnly: rearAngle)

        // Heat: rotors glow during the launch, then cool.
        rig.rotorHeat = smooth(5.6, 6.1, t) * (1 - smooth(6.4, 8.0, t))

        // Flames pop on the overrun, roar on the limiter.
        var flame: CGFloat = 0
        if (t > 4.34 && t < 4.46) || (t > 4.98 && t < 5.1) { flame = 420 }
        if t > 5.7 && t < RevealClock.launch { flame = 620 }
        if t > RevealClock.launch && t < RevealClock.launch + 0.22 { flame = 700 }
        // No tailpipes on an EV. It just goes.
        rig.flameRate = electric ? 0 : flame
        rig.smokeRate = (t > 5.5 && t < RevealClock.launch + 0.1) ? 70 : 0

        // Launch: ground rushes past, streaks fly.
        var speed: Float = 0
        if t >= RevealClock.launch && t < RevealClock.settled {
            speed = 46 * (1 - smooth(RevealClock.launch, RevealClock.settled, t))
        }
        scroll += speed * dt
        stage.scrollFloor(scroll)
        stage.streakRate = (t > RevealClock.launch && t < RevealClock.launch + 0.7) ? 800 : 0
        stage.gridGlow = 0.22 * smooth(0.6, 1.8, t) + speed * 0.012
        stage.camera.motionBlurIntensity = t > RevealClock.launch && t < RevealClock.settled ? CGFloat(0.6 * (1 - smooth(RevealClock.launch, RevealClock.settled, t))) : 0
    }
}

private extension Double {
    var sstep: Double { self * self * (3 - 2 * self) }
}

enum DeviceTier {
    case low, high

    static let current: DeviceTier = {
        guard let device = MTLCreateSystemDefaultDevice() else { return .low }
        #if targetEnvironment(simulator)
        return .high
        #else
        // A13 and newer get the reflective floor and shadows.
        return device.supportsFamily(.apple6) ? .high : .low
        #endif
    }()
}

// MARK: - View wrapper

struct RevealSceneView: UIViewRepresentable {
    let engine: RevealEngine

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero, options: [SCNView.Option.preferredRenderingAPI.rawValue: SCNRenderingAPI.metal.rawValue])
        view.scene = engine.stage.scene
        view.pointOfView = engine.stage.cameraNode
        view.delegate = engine
        view.backgroundColor = .black
        view.rendersContinuously = true
        view.isPlaying = true
        view.preferredFramesPerSecond = 60
        view.antialiasingMode = DeviceTier.current == .high ? .multisampling4X : .multisampling2X
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {}
}
