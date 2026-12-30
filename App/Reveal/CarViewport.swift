import SceneKit
import SwiftUI

/// The 3D car on a slow turntable, for the welcome and garage screens.
final class TurntableEngine: NSObject, ObservableObject, SCNSceneRendererDelegate {
    let stage: CarStage
    private var angle: Float = 0.25
    private var velocity: Float = 0
    private var last: TimeInterval = 0
    private let scale: Float
    private let spinSpeed: Float

    init(style: BodyStyle, showGrid: Bool, spinSpeed: Float = 0.12, lift: Float = 0.54) {
        stage = CarStage(style: style, highQuality: DeviceTier.current != .low)
        scale = stage.rig.bp.length / 4.6
        self.spinSpeed = spinSpeed
        super.init()
        stage.rig.reveal = 1
        stage.rig.wireAmount = 0
        stage.rig.swarmAmount = 0
        stage.rig.lightsOn = 1
        stage.rig.surfaceGrid = 0.14
        stage.gridGlow = showGrid ? 0.2 : 0
        stage.scrollFloor(0)
        let az: Float = 50 * .pi / 180
        let r = 8.6 * scale
        stage.setCamera(position: SIMD3(sin(az) * r, 1.0, cos(az) * r), target: SIMD3(0, lift, 0), fov: 34)
        stage.turntable.simdEulerAngles = SIMD3(0, angle, 0)
    }

    func drag(dx: CGFloat) {
        angle += Float(dx) * 0.012
        velocity = Float(dx) * 0.012 * 60
    }

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let dt = last == 0 ? 0 : Float(min(time - last, 0.05))
        last = time
        if abs(velocity) > 0.01 {
            velocity *= 0.94
            angle += velocity * dt
        } else {
            velocity = 0
            angle += spinSpeed * dt
        }
        stage.turntable.simdEulerAngles = SIMD3(0, angle, 0)
    }
}

struct CarViewport: View {
    let style: BodyStyle
    var interactive = true
    var showGrid = true
    /// True while something covers it, like another tab or a full screen view.
    var paused = false
    var body: some View {
        CarViewportInner(style: style, interactive: interactive, showGrid: showGrid, paused: paused)
            .id(style)
    }
}

private struct CarViewportInner: View {
    let interactive: Bool
    let paused: Bool
    @StateObject private var engine: TurntableEngine
    @State private var lastX: CGFloat = 0
    @State private var onScreen = true

    init(style: BodyStyle, interactive: Bool, showGrid: Bool, paused: Bool) {
        self.interactive = interactive
        self.paused = paused
        _engine = StateObject(wrappedValue: TurntableEngine(style: style, showGrid: showGrid))
    }

    var body: some View {
        ZStack {
            TurntableSceneView(engine: engine, active: onScreen && !paused)
            if interactive {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 2)
                            .onChanged { v in
                                engine.drag(dx: v.translation.width - lastX)
                                lastX = v.translation.width
                            }
                            .onEnded { _ in lastX = 0 }
                    )
                    .accessibilityIdentifier("car.viewport")
            }
        }
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
    }
}

private struct TurntableSceneView: UIViewRepresentable {
    let engine: TurntableEngine
    let active: Bool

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

    func updateUIView(_ uiView: SCNView, context: Context) {
        // Off screen means no GPU and no battery.
        uiView.rendersContinuously = active
        uiView.isPlaying = active
    }
}

/// A single wireframe still of the car. Made once, cheap to show.
struct GhostCar: View {
    let style: BodyStyle
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .transition(.opacity)
            } else {
                Color.clear
            }
        }
        .task(id: style) {
            let s = style
            let made = await Task.detached(priority: .userInitiated) { GhostCarRenderer.make(style: s) }.value
            withAnimation(.easeOut(duration: 0.4)) { image = made }
        }
    }
}

enum GhostCarRenderer {
    static func make(style: BodyStyle) -> UIImage? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let stage = CarStage(style: style, highQuality: false)
        stage.rig.reveal = 0
        stage.rig.wireAmount = 0.62
        stage.rig.scan = 2
        stage.rig.swarmAmount = 0
        stage.rig.lightsOn = 0
        stage.gridGlow = 0
        stage.hideFloor()
        stage.scene.background.contents = UIColor.clear
        stage.camera.bloomIntensity = 0
        stage.camera.vignettingIntensity = 0
        let k = stage.rig.bp.length / 4.6
        let az: Float = 52 * .pi / 180
        let r = 8.0 * k
        stage.setCamera(position: SIMD3(sin(az) * r, 1.0, cos(az) * r), target: SIMD3(0, 0.62, 0), fov: 34)
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = stage.scene
        renderer.pointOfView = stage.cameraNode
        return renderer.snapshot(atTime: 0.1, with: CGSize(width: 1100, height: 720), antialiasingMode: .multisampling4X)
    }
}
