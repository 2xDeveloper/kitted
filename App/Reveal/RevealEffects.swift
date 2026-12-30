import AVFoundation
import CoreHaptics
import UIKit

/// Haptics and sound for the reveal. Same beat sheet as RevealClock.
final class RevealEffects {
    private var engine: CHHapticEngine?
    private var player: CHHapticPatternPlayer?
    private var audio: AVAudioPlayer?

    func play(sound: String) {
        playHaptics()
        playSound(sound)
    }

    func stop() {
        try? player?.cancel()
        player = nil
        engine?.stop(completionHandler: nil)
        engine = nil
        audio?.setVolume(0, fadeDuration: 0.15)
        let a = audio
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { a?.stop() }
        audio = nil
    }

    private func playSound(_ name: String) {
        guard UserDefaults.standard.object(forKey: "revealSound") as? Bool ?? true else { return }
        guard let url = Bundle.main.url(forResource: name, withExtension: "m4a") else { return }
        // Ambient: follows the mute switch and mixes with whatever is already playing.
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        audio = try? AVAudioPlayer(contentsOf: url)
        audio?.volume = 0.9
        audio?.play()
    }

    private func playHaptics() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            let e = try CHHapticEngine()
            e.isAutoShutdownEnabled = true
            try e.start()
            engine = e
            let pattern = try CHHapticPattern(events: Self.events(), parameterCurves: Self.curves())
            player = try e.makePlayer(with: pattern)
            try player?.start(atTime: CHHapticTimeImmediate)
        } catch {
            engine = nil
        }
    }

    private static func tick(_ t: Double, _ intensity: Float, _ sharp: Float) -> CHHapticEvent {
        CHHapticEvent(eventType: .hapticTransient, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: sharp),
        ], relativeTime: t)
    }

    private static func events() -> [CHHapticEvent] {
        var out: [CHHapticEvent] = []
        // Scan: a fine, quick ticking as the plane crosses the car.
        var t = RevealClock.scanStart
        while t < RevealClock.scanEnd {
            out.append(tick(t, 0.28, 0.85))
            t += 0.08
        }
        // Lights on: one solid hit.
        out.append(tick(RevealClock.lightsOn, 1, 0.45))
        out.append(tick(RevealClock.lightsOn + 0.18, 0.7, 0.3))

        // Engine rumble from ignition to launch. Intensity is shaped by the curve below.
        out.append(CHHapticEvent(eventType: .hapticContinuous, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.18),
        ], relativeTime: RevealClock.revStart, duration: RevealClock.launch - RevealClock.revStart))

        // Launch: heavy double hit, then settle.
        out.append(tick(RevealClock.launch, 1, 0.75))
        out.append(tick(RevealClock.launch + 0.05, 1, 0.2))
        out.append(CHHapticEvent(eventType: .hapticContinuous, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.8),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.4),
        ], relativeTime: RevealClock.launch + 0.06, duration: 0.5))

        // Title slam and each stat landing.
        out.append(tick(RevealClock.titleIn, 1, 0.6))
        out.append(tick(RevealClock.statsIn + 0.3, 0.4, 0.8))
        out.append(tick(RevealClock.statsIn + 0.6, 0.4, 0.8))
        out.append(tick(RevealClock.statsIn + 0.9, 0.5, 0.8))
        return out
    }

    private static func curves() -> [CHHapticParameterCurve] {
        let start = RevealClock.revStart
        func p(_ t: Double, _ v: Float) -> CHHapticParameterCurve.ControlPoint {
            .init(relativeTime: t - start, value: v)
        }
        let points = [
            p(4.05, 0.25), p(4.15, 0.25), p(4.31, 0.7), p(4.7, 0.25), p(4.78, 0.3), p(4.96, 0.85),
            p(5.3, 0.3), p(5.82, 1.0), p(6.0, 1.0),
        ]
        return [CHHapticParameterCurve(parameterID: .hapticIntensityControl, controlPoints: points, relativeTime: start)]
    }
}
