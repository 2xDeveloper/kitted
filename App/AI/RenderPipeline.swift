import UIKit
import CoreImage

enum RenderStage: Equatable {
    case masking, rendering, matching

    var label: String {
        switch self {
        case .masking: return "Reading your photo"
        case .rendering: return "Rendering the change"
        case .matching: return "Locking it to the original"
        }
    }
}

struct RenderResult {
    let image: UIImage
    let locked: Bool
    let changed: Double
    let model: String
    var usage: Usage?
}

enum RenderQuality: String, CaseIterable, Identifiable {
    case standard = "1K", high = "2K", ultra = "4K"
    var id: String { rawValue }

    static var current: RenderQuality {
        get { RenderQuality(rawValue: UserDefaults.standard.string(forKey: "renderQuality") ?? "") ?? .high }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "renderQuality") }
    }

    /// 4K is part of Pro. The server enforces this too.
    static func available(isPro: Bool) -> RenderQuality {
        !isPro && current == .ultra ? .high : current
    }
}

/// Photo in, finished render out. Holds the steps between the API and the screen.
enum RenderPipeline {
    /// Upright, sRGB, a sensible size. HDR and P3 photos come out consistent.
    static func normalize(_ image: UIImage, maxLong: CGFloat = 2600) -> UIImage {
        let long = max(image.size.width, image.size.height)
        let k = min(1, maxLong / max(long, 1))
        let size = CGSize(width: (image.size.width * k).rounded(), height: (image.size.height * k).rounded())
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        fmt.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    static func run(source: UIImage, instruction: String, car: Car?, scope: EditScope, quality: RenderQuality, progress: @escaping @Sendable (RenderStage) async -> Void) async throws -> RenderResult {
        #if DEBUG
        if MockAI.enabled {
            return try await MockAI.render(source: source, instruction: instruction, scope: scope, progress: progress)
        }
        #endif

        await progress(.masking)
        let prepared = normalize(source, maxLong: quality == .ultra ? 4096 : 2600)
        guard let photo = prepared.cgImage else { throw AIError.noImage(nil) }
        let aspect = RenderFraming.nearestAspect(prepared.size)
        let pad = RenderFraming.padded(photo, ratio: aspect.ratio)
        guard let jpeg = UIImage(cgImage: pad.image).jpegData(compressionQuality: 0.92) else { throw AIError.noImage(nil) }

        await progress(.rendering)
        let prompt = EditPrompt.make(instruction: instruction, car: car, scope: scope)
        let reply = try await GeminiClient().editImage(jpeg: jpeg, prompt: prompt, aspect: aspect.name, size: quality.rawValue)
        guard let raw = UIImage(data: reply.data) else { throw AIError.noImage(nil) }

        await progress(.matching)
        guard let rawCG = normalize(raw, maxLong: 5000).cgImage else { throw AIError.noImage(nil) }
        let edited = RenderFraming.matchShape(RenderFraming.cropBack(rawCG, to: pad.crop), to: prepared.size)
        let outcome = await Task.detached(priority: .userInitiated) {
            Compositor.composite(original: photo, edited: edited, scope: scope, instruction: instruction)
        }.value
        // Models sometimes redraw the whole picture from another angle. Locking that to the photo makes a mess.
        var redrawn = scope == .car && outcome.backgroundDrift > Compositor.Tuning.redrawnDrift
        #if DEBUG
        // Vision can't run in the simulator, so the real check can't fire there. This lets the tests reach what follows.
        if MockGeminiProtocol.scenario == "redrawn" { redrawn = true }
        #endif
        if redrawn {
            throw AIError.redrawn(await GeminiClient().giveBack(credits: reply.credits))
        }
        return RenderResult(image: UIImage(cgImage: outcome.image), locked: outcome.locked, changed: outcome.changed, model: reply.model, usage: reply.usage)
    }
}

#if DEBUG
/// Fake AI for simulator runs and UI tests. Never compiled into release builds.
enum MockAI {
    static var enabled: Bool { ProcessInfo.processInfo.arguments.contains("-mockAI") }

    static func render(source: UIImage, instruction: String, scope: EditScope, progress: @escaping @Sendable (RenderStage) async -> Void) async throws -> RenderResult {
        await progress(.masking)
        try await Task.sleep(nanoseconds: 500_000_000)
        await progress(.rendering)
        try await Task.sleep(nanoseconds: 1_400_000_000)
        await progress(.matching)
        let prepared = RenderPipeline.normalize(source)
        guard let cg = prepared.cgImage else { throw AIError.noImage(nil) }
        let ci = CIImage(cgImage: cg)
        let hue = ci.applyingFilter("CIHueAdjust", parameters: ["inputAngle": 1.1])
            .applyingFilter("CIColorControls", parameters: ["inputSaturation": 1.5])
        guard let fake = Compositor.context.createCGImage(hue, from: ci.extent) else { throw AIError.noImage(nil) }
        let out = Compositor.composite(original: cg, edited: fake, scope: scope, instruction: instruction)
        return RenderResult(image: UIImage(cgImage: out.image), locked: out.locked, changed: out.changed, model: "mock")
    }
}
#endif
