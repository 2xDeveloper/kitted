import SwiftUI

/// Waves of light rolling across the photo while the render runs. Drawn on top of the image.
struct RenderWave: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: reduceMotion)) { timeline in
            Canvas { ctx, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(0.34)))
                // Two fronts half a cycle apart, so the picture is never without a wave.
                draw(in: &ctx, size: size, time: t, phase: 0, strength: 1)
                draw(in: &ctx, size: size, time: t, phase: 0.5, strength: 0.55)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw(in ctx: inout GraphicsContext, size: CGSize, time t: Double, phase: Double, strength: Double) {
        let w = size.width, h = size.height
        let period = 3.4
        let p = (t / period + phase).truncatingRemainder(dividingBy: 1)
        let base = -0.3 * w + CGFloat(p) * 1.6 * w

        func front(_ offset: CGFloat, _ wobble: CGFloat = 1) -> Path {
            var path = Path()
            var y: CGFloat = -4
            var first = true
            while y <= h + 4 {
                let a = sin(Double(y) * 0.016 + t * 2.1 + phase * 6) * Double(w) * 0.055
                let b = sin(Double(y) * 0.037 - t * 3.2 + phase * 9) * Double(w) * 0.022
                let x = base + offset + CGFloat(a + b) * wobble
                if first {
                    path.move(to: CGPoint(x: x, y: y))
                    first = false
                } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                }
                y += 6
            }
            return path
        }

        // The lit band behind the front.
        var band = front(0)
        band.addLine(to: CGPoint(x: base - w * 0.34, y: h + 4))
        band.addLine(to: CGPoint(x: base - w * 0.34, y: -4))
        band.closeSubpath()
        ctx.fill(band, with: .linearGradient(
            Gradient(colors: [K.volt.opacity(0), K.volt.opacity(0.2 * strength)]),
            startPoint: CGPoint(x: base - w * 0.34, y: 0),
            endPoint: CGPoint(x: base + w * 0.04, y: 0)))

        // Soft glow, then the crest and the ripples trailing it.
        ctx.drawLayer { layer in
            layer.addFilter(.blur(radius: 12))
            layer.stroke(front(0), with: .color(K.volt.opacity(0.75 * strength)), lineWidth: 9)
        }
        for i in 1...4 {
            let f = CGFloat(i)
            ctx.stroke(front(-w * 0.045 * f, 1 - 0.12 * f),
                       with: .color(K.volt.opacity((0.34 - 0.07 * Double(i)) * strength)),
                       lineWidth: 1)
        }
        ctx.stroke(front(0), with: .color(Color.white.opacity(0.9 * strength)), lineWidth: 1.6)
    }
}

/// A small live sine line. Stands in for the old three dots.
struct MiniWave: View {
    var color: Color = K.volt
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            Canvas { ctx, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                var path = Path()
                var x: CGFloat = 0
                while x <= size.width {
                    let n = Double(x / size.width)
                    // Pinched at both ends, so it reads as a pulse.
                    let envelope = sin(n * .pi)
                    let y = size.height / 2 + CGFloat(sin(n * 9 - t * 6) * envelope) * size.height * 0.42
                    if x == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                    x += 1
                }
                ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            }
        }
        .accessibilityHidden(true)
    }
}
