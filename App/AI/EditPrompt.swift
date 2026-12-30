import Foundation

/// The retoucher's brief. The wording matters more than anything else for keeping the car 1:1.
enum EditPrompt {
    static func make(instruction: String, car: Car?, scope: EditScope) -> String {
        let carLine = car.map { "The car in this photo is a \($0.fullName)." } ?? ""
        let specifics = guidance(for: instruction)
        let surroundings: String
        switch scope {
        case .car:
            surroundings = "Do not change anything that is not part of the requested change: same background, ground, buildings, sky, other vehicles, people, shadows on the ground (except where the change itself moves them), weather and time of day."
        case .scene:
            surroundings = "The surroundings may change as requested, but the car itself stays exactly the same car, in exactly the same position, angle and size in the frame."
        }

        return """
        You are a senior automotive retoucher editing a real photograph of a real car. Make this one change and nothing else:

        \(instruction)

        \(carLine)

        Hard rules:
        - Return the same photograph with only that change applied. Same camera position, lens, framing and crop. Every part of the car the change does not touch stays where it is, down to the pixel.
        - Keep the exact body shape, panel gaps, badges, license plate, headlights, taillights, mirrors, trim, glass and interior, unless the change is specifically about them.
        - \(surroundings)
        - The result must be indistinguishable from a real unedited photo taken with the same camera: same light direction, same color temperature, same grain and sharpness. No illustration look, no CGI look, no extra saturation, no added text or watermarks.
        \(specifics)
        """
    }

    // MARK: Reading the request

    /// Whole phrases, because "lower profile tire" is a wheel request, not a ride height one.
    private static let rideHeightPhrases = [
        "lower the", "lower it", "lowered", "lowering", "slam", "drop the", "drop it", "dropped", "lift the", "lift it", "lifted", "lift kit",
        "raise the", "raise it", "ride height", "stance", "coilover", "air suspension", "bagged", "flush fitment",
    ]
    private static let wideBodyPhrases = ["widebody", "wide body", "wide-body", "over-fender", "overfender"]
    private static let wheelWords = ["wheel", "spoke", "monoblock", "deep dish", "forged", "turbine", "beadlock"]
    private static let finishWords = ["matte", "satin", "gloss", "chrome", "pearl", "metallic", "wrap", "paint", "color", "colour", "respray"]

    private static func has(_ text: String, _ phrases: [String]) -> Bool {
        phrases.contains { text.contains($0) }
    }

    /// Whole word, because "trim" holds "rim" and "clip" holds "lip".
    private static func hasWord(_ text: String, _ words: [String]) -> Bool {
        let parts = text.split { !$0.isLetter }
        return parts.contains { words.contains(String($0)) }
    }

    private static func mentionsWheels(_ t: String) -> Bool {
        has(t, wheelWords) || hasWord(t, ["rim", "rims"])
    }

    /// How much of the car this request is meant to change.
    static func kind(of instruction: String) -> EditKind {
        let t = instruction.lowercased()
        if has(t, rideHeightPhrases) || has(t, wideBodyPhrases) { return .reshape }
        if changesWholeBody(t) { return .wholeCar }
        if namesOnePart(t) || has(t, ["chrome", "carbon"]) { return .part }
        return .unknown
    }

    /// True when the request is about a specific part of the car rather than all of it.
    private static func namesOnePart(_ t: String) -> Bool {
        let parts = ["only", "chrome delete", "black out", "blackout", "de-chrome", "add to the car", "caliper", "tire", "tint", "window", "glass",
                     "taillight", "tail light", "headlight", "head light", "fog", "splitter", "skirt", "diffuser", "spoiler", "ducktail", "hood",
                     "fender", "roof", "mirror", "badge", "emblem", "trim", "stripe", "exhaust", "vent", "grille", "decal", "sticker", "plate"]
        return mentionsWheels(t) || has(t, parts) || hasWord(t, ["lip", "lips", "wing", "wings"])
    }

    /// True when the request changes the finish of the whole car, not one part of it.
    static func changesWholeBody(_ instruction: String) -> Bool {
        let t = instruction.lowercased()
        let everything = ["every painted", "all painted", "all the painted", "whole car", "entire car", "whole body", "entire body", "full wrap", "full respray",
                          "paint the car", "repaint the car", "wrap the car", "respray the car", "paint it", "repaint it", "wrap it", "respray it"]
        if has(t, everything) { return true }
        if namesOnePart(t) { return false }
        return has(t, finishWords)
    }

    // MARK: Guidance

    /// Extra direction for the things car people look hardest at. Only what applies to this request:
    /// telling the model to keep the wheels as they are while asking for new gloss black wheels gets neither.
    static func guidance(for instruction: String) -> String {
        let t = instruction.lowercased()
        var lines: [String] = []

        let wholeBody = changesWholeBody(t)
        let paintedPanel = has(t, finishWords) && has(t, ["roof", "hood", "mirror", "stripe"])
        if wholeBody || paintedPanel {
            lines.append("- Paint is about reflections. Keep every reflection the bodywork already has in the same place, but render it the way the new finish would: gloss keeps sharp mirror reflections, satin turns them into soft broad highlights, matte has almost no reflections and only a gentle sheen on curved panels, chrome and metallic flakes behave like real metal.")
        }
        // Wheels only count as new when the request is about replacing them.
        let sameWheels = has(t, ["keep the wheels", "keep wheels", "same wheels", "stock wheels", "keep the rims", "keep the stock",
                                 "push the wheels", "wheels pushed", "wheels out"])
        let newWheels = mentionsWheels(t) && !sameWheels
        if wholeBody {
            lines.append(newWheels
                ? "- Change only painted panels and the wheels. Keep glass, tires, brake calipers, lights, rubber seals, grilles, badges and plastic trim exactly as they are."
                : "- Change only painted panels. Keep glass, tires, wheels, brake calipers, lights, rubber seals, grilles, badges and plastic trim exactly as they are.")
        }
        if newWheels {
            lines.append("- New wheels must sit exactly on the existing hubs, same center and same perspective as the current wheels, with correct ellipse shape for this camera angle. Keep the same tires unless told otherwise, and keep the brake rotors and calipers visible behind the spokes where they would really show. All visible wheels must match each other. The center caps show this car's real badge, sharp and correct.")
        }
        if has(t, rideHeightPhrases) {
            lines.append("- Ride height changes move the body relative to the wheels and ground. Keep the wheels and tires in the same place on the ground and move the body, closing or opening the gap in the arches evenly. The change must be easy to see side by side with the original: the gap between each tire and its fender arch visibly changes. Update the shadow under the car to match. The car's proportions stay true.")
        }
        // Not "fender" or "lip" alone: "fender arches" and "fender lips" are how ride height gets described.
        let bodyParts = ["body kit", "skirt", "diffuser", "spoiler", "ducktail", "splitter", "flare", "carbon", "vented", "scoop", "extractor"]
        let lipOrWing = hasWord(t, ["wing", "wings"]) || (hasWord(t, ["lip", "lips"]) && !t.contains("fender lip"))
        if has(t, bodyParts) || has(t, wideBodyPhrases) || lipOrWing {
            lines.append("- New body parts must look fitted to this exact car: real panel gaps, mounting that makes sense, matching the car's paint unless told otherwise. Carbon fiber shows a fine visible weave with a clear-coat sheen. Keep the car's original shape everywhere else.")
        }
        if has(t, ["tint", "limo", "smoke"]) {
            lines.append("- Tinted glass stays physically correct: darker, keeping the reflections already on the glass.")
        }
        return lines.joined(separator: "\n")
    }
}
