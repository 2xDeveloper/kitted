import SwiftUI

/// The numbers and names the reveal shows on screen.
struct RevealSpec {
    var make: String
    var model: String
    var detail: String
    var engine: String
    var hp: Int
    var torque: Int
    var zeroToSixty: Double
    var body: BodyStyle
    var redline: Double
    var electric = false
    /// Which recorded rev sequence fits this engine.
    var sound = "reveal_turbo"
}

/// Full screen cinematic: particles become a mesh, the mesh becomes the car, it fires up, it launches.
struct RevealView: View {
    let spec: RevealSpec
    var ctaTitle = "Enter the garage"
    let onDone: () -> Void

    @StateObject private var engine: RevealEngine
    @State private var effects = RevealEffects()
    @State private var lastDragX: CGFloat = 0

    init(spec: RevealSpec, ctaTitle: String = "Enter the garage", freezeAt: Double? = nil, onDone: @escaping () -> Void) {
        self.spec = spec
        self.ctaTitle = ctaTitle
        self.onDone = onDone
        _engine = StateObject(wrappedValue: RevealEngine(style: spec.body, redline: spec.redline, electric: spec.electric, freezeAt: freezeAt))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            RevealSceneView(engine: engine)
                .ignoresSafeArea()

            // Once it's done, the car can be spun by hand.
            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { v in
                            guard engine.hud.finished else { return }
                            engine.drag(v.translation.width - lastDragX)
                            lastDragX = v.translation.width
                        }
                        .onEnded { _ in lastDragX = 0 }
                )

            // Status line while it builds
            VStack {
                HStack(alignment: .top) {
                    statusBlock
                    Spacer()
                    if !engine.hud.finished {
                        Button {
                            effects.stop()
                            engine.skip()
                        } label: {
                            Text("Skip")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(K.text2)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                        }
                        .accessibilityIdentifier("reveal.skip")
                    }
                }
                .padding(.horizontal, K.gutter)
                .padding(.top, 8)
                Spacer()
            }

            // Tach during the revs
            if engine.hud.phase == .ignition || engine.hud.phase == .launch {
                VStack {
                    Spacer()
                    TachView(rpm: engine.hud.rpm, redline: spec.redline)
                        .frame(width: 244, height: 150)
                        .padding(.bottom, 54)
                }
                .transition(.opacity)
            }

            // Name and numbers
            if engine.hud.titleIn {
                VStack(spacing: 0) {
                    titleBlock
                        .padding(.top, 34)
                    Spacer()
                    statsBlock
                        .padding(.horizontal, K.gutter)
                    Button(ctaTitle, action: onDone)
                        .buttonStyle(PrimaryButtonStyle())
                        .padding(.horizontal, K.gutter)
                        .padding(.top, 22)
                        .padding(.bottom, 12)
                        .opacity(engine.hud.finished ? 1 : 0)
                        .offset(y: engine.hud.finished ? 0 : 12)
                        .animation(.easeOut(duration: 0.35), value: engine.hud.finished)
                        .accessibilityIdentifier("reveal.done")
                }
            }
        }
        .animation(.easeOut(duration: 0.18), value: engine.hud.phase)
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .onAppear {
            engine.onStart = {
                effects.play(sound: spec.sound)
            }
        }
        .onDisappear { effects.stop() }
    }

    private var statusBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            if engine.hud.phase != .reveal {
                TechLabel(statusText, color: K.volt, size: 11)
                    .contentTransition(.opacity)
                if engine.hud.phase == .swarm || engine.hud.phase == .mesh {
                    TechLabel("\(engine.hud.vertices.formatted()) points", color: K.text2)
                }
                if engine.hud.phase != .launch {
                    TechLabel("\(spec.make) \(spec.model)", color: K.text2)
                }
            }
        }
        .padding(.top, 10)
    }

    private var statusText: String {
        switch engine.hud.phase {
        case .swarm: return "Reading geometry"
        case .mesh: return "Building mesh"
        case .skin: return "Applying skin"
        case .ignition: return spec.electric ? "Power on" : "Ignition"
        case .launch: return "Launch"
        case .reveal: return ""
        }
    }

    private var titleBlock: some View {
        VStack(spacing: 8) {
            Text(spec.make.uppercased())
                .font(.kLabel(13))
                .tracking(3.5)
                .foregroundStyle(K.text2)
            Text(spec.model)
                .font(.kBadge(fittedSize(spec.model)))
                .transformEffect(CGAffineTransform(a: 1, b: 0, c: -0.16, d: 1, tx: 6, ty: 0))
                .foregroundStyle(K.text)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(.horizontal, K.gutter)
            Text(spec.detail)
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(K.text2)
        }
        .transition(.asymmetric(insertion: .scale(scale: 1.35).combined(with: .opacity), removal: .opacity))
        .animation(.spring(response: 0.32, dampingFraction: 0.72), value: engine.hud.titleIn)
    }

    private func fittedSize(_ s: String) -> CGFloat {
        switch s.count {
        case ..<8: return 46
        case ..<14: return 36
        default: return 28
        }
    }

    private var statsBlock: some View {
        let p = engine.hud.statsProgress
        return VStack(alignment: .leading, spacing: 14) {
            TechLabel(spec.engine, color: K.text2)
                .frame(maxWidth: .infinity, alignment: .center)
            HStack(alignment: .top, spacing: 0) {
                revealStat(value: "\(Int(Double(spec.hp) * p))", label: "HP")
                revealStat(value: "\(Int(Double(spec.torque) * p))", label: "LB-FT")
                revealStat(value: String(format: "%.1f", max(spec.zeroToSixty, spec.zeroToSixty + (1 - p) * 6)), label: "0–60 S")
            }
        }
        .opacity(p > 0 ? 1 : 0)
    }

    private func revealStat(value: String, label: String) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.kGauge(30))
                .foregroundStyle(K.text)
            TechLabel(label)
        }
        .frame(maxWidth: .infinity)
    }
}

/// A clean instrument: ticks, redline zone, needle, digital read.
struct TachView: View {
    let rpm: Double
    let redline: Double

    private var step: Double { redline > 10000 ? 4000 : 1000 }
    private var maxRPM: Double { (redline / step).rounded(.up) * step + step }
    private let start = Angle.degrees(150)
    private let sweep = 240.0

    var body: some View {
        ZStack {
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height * 0.72)
                let r = min(size.width / 2, size.height * 0.72) - 4
                let major = Int(maxRPM / step)
                for i in 0...(major * 2) {
                    let v = Double(i) * step / 2
                    let a = angle(v)
                    let isMajor = i % 2 == 0
                    let len: CGFloat = isMajor ? 12 : 6
                    let p1 = point(c, r, a)
                    let p2 = point(c, r - len, a)
                    var path = Path()
                    path.move(to: p1)
                    path.addLine(to: p2)
                    let hot = v >= redline
                    let lit = v <= rpm
                    let color: Color = hot ? K.redline : (lit ? K.text : Color.white.opacity(0.32))
                    ctx.stroke(path, with: .color(color), lineWidth: isMajor ? 2 : 1)
                }
                // Lit arc
                var arc = Path()
                arc.addArc(center: c, radius: r + 5, startAngle: .degrees(150), endAngle: .degrees(angle(min(rpm, maxRPM))), clockwise: false)
                let hot = rpm >= redline * 0.97
                ctx.stroke(arc, with: .color(hot ? K.redline : K.volt), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                // Needle
                let a = angle(min(rpm, maxRPM))
                var needle = Path()
                needle.move(to: point(c, r * 0.52, a))
                needle.addLine(to: point(c, r - 16, a))
                ctx.stroke(needle, with: .color(hot ? K.redline : K.text), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
            VStack(spacing: 2) {
                Spacer()
                Text("\(Int(rpm / 10) * 10)")
                    .font(.kGauge(26))
                    .foregroundStyle(rpm >= redline * 0.97 ? K.redline : K.text)
                TechLabel("RPM")
            }
            .padding(.bottom, 2)
        }
    }

    private func angle(_ v: Double) -> Double { 150 + (v / maxRPM) * sweep }

    private func point(_ c: CGPoint, _ r: CGFloat, _ degrees: Double) -> CGPoint {
        let a = degrees * .pi / 180
        return CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
    }
}
