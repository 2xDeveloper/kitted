import UIKit

/// What the assistant decided to do with a message.
struct BrainReply {
    var reply: String
    var edit: PlannedEdit?
    var estimate: CostEstimate?
    var shop: ShopCategory?
    var suggestions: [String]
}

struct PlannedEdit {
    var instruction: String
    var title: String
    var scope: EditScope
}

/// Turns what someone typed into a plan. Uses a very cheap text model, and works without it too.
enum ChatBrain {
    private static func systemPrompt(car: Car?) -> String {
        let carLine = car.map { "Their car: \($0.fullName), \($0.spec.engine), \($0.spec.hp) hp, \($0.spec.drive.rawValue)." } ?? "They have not told you their car yet."
        return """
        You are the build advisor inside Kitted, an AI with the know-how of a high-end custom car shop. You know wraps, paint, wheel fitment, stance, aero and tuning, and you talk like a car person: short, specific, no hype, no emoji, no filler, no exclamation marks. \(carLine)

        They attached a photo of the car when one is available. Decide what they want and answer with JSON only:

        {
          "reply": "1-2 short sentences. If you are about to render something, say what you're doing in plain words. If they asked a question, answer it straight.",
          "edit": null or {
            "instruction": "One precise instruction for a photo retoucher. Name the exact color, finish, wheel style, part, or height. Say what stays the same if it matters. Example: 'Wrap all painted body panels in satin midnight purple.' Do not mention the camera.",
            "title": "2-4 word label, e.g. Satin midnight purple",
            "scope": "car" or "scene"
          },
          "estimate": null or {"item": "what they would buy, e.g. Full vinyl wrap", "low": number, "high": number, "note": "optional one short caveat"},
          "shop": null or one of ["Wraps","Paint","Wheels","Tint","Tuning","Exhaust","Suspension","Body kits","Detail & PPF"],
          "suggestions": ["up to 3 very short next ideas that would suit this car, as commands, e.g. Bronze mesh wheels"]
        }

        Rules:
        - Use "edit" whenever they want to see a change on the car, including "what would it look like in matte". Use null for pure questions.
        - "scope" is "scene" only if they asked to change the background or location. Otherwise "car".
        - "estimate" is typical US shop-installed cost in dollars for this specific car. Give it whenever they are asking about or rendering a real mod. Be realistic.
        - If they ask about power mods, answer briefly and tell them the Dyno tab can model it.
        """
    }

    static func think(text: String, history: [ChatMessage], car: Car?, photo: UIImage?) async -> BrainReply {
        #if DEBUG
        if MockAI.enabled { return localReply(text: text, car: car, hasPhoto: photo != nil) }
        #endif
        var convo = ""
        for m in history.suffix(8) {
            guard let t = m.text, !t.isEmpty else { continue }
            convo += (m.role == .user ? "Customer: " : "You: ") + t + "\n"
        }
        convo += "Customer: \(text)"
        let small = photo.map { RenderPipeline.normalize($0, maxLong: 768) }
        do {
            let json = try await GeminiClient().jsonReply(system: systemPrompt(car: car), user: convo, imageJPEG: small?.jpegData(compressionQuality: 0.7))
            return parse(json, fallbackText: text, car: car, hasPhoto: photo != nil)
        } catch {
            // The render can still go ahead without the chat model.
            return localReply(text: text, car: car, hasPhoto: photo != nil)
        }
    }

    private static func parse(_ json: [String: Any], fallbackText: String, car: Car?, hasPhoto: Bool) -> BrainReply {
        let local = localReply(text: fallbackText, car: car, hasPhoto: hasPhoto)
        var out = BrainReply(reply: (json["reply"] as? String) ?? local.reply, edit: nil, estimate: nil, shop: nil, suggestions: [])
        if let e = json["edit"] as? [String: Any], let inst = e["instruction"] as? String, !inst.isEmpty {
            let scope = EditScope(rawValue: (e["scope"] as? String) ?? "car") ?? .car
            out.edit = PlannedEdit(instruction: inst, title: (e["title"] as? String) ?? String(fallbackText.prefix(32)), scope: scope)
        }
        if let c = json["estimate"] as? [String: Any], let item = c["item"] as? String,
           let low = (c["low"] as? NSNumber)?.doubleValue, let high = (c["high"] as? NSNumber)?.doubleValue {
            out.estimate = CostEstimate(item: item, low: low, high: high, note: c["note"] as? String)
        } else {
            out.estimate = local.estimate
        }
        if let s = json["shop"] as? String, let cat = ShopCategory(rawValue: s) {
            out.shop = cat
        } else {
            out.shop = local.shop
        }
        out.suggestions = ((json["suggestions"] as? [String]) ?? []).prefix(3).map { $0 }
        return out
    }

    /// Without the text model: treat it as an edit if it sounds like one, price it from the table.
    static func localReply(text: String, car: Car?, hasPhoto: Bool) -> BrainReply {
        let match = CostTable.match(text, car: car)
        let wantsEdit = looksLikeEdit(text)
        if wantsEdit {
            let scene = ["background", "location", "sunset", "in the desert", "on the beach", "in the mountains", "at night", "in tokyo", "on a track"].contains { text.lowercased().contains($0) }
            return BrainReply(
                reply: hasPhoto ? "On it." : "Add a photo of your car and I'll render that on it.",
                edit: PlannedEdit(instruction: cleanInstruction(text), title: titleFor(text), scope: scene ? .scene : .car),
                estimate: match?.estimate,
                shop: match?.shop,
                suggestions: [])
        }
        var answer = "Couldn't reach the AI for that one. Try again in a minute."
        if let m = match {
            answer = "\(m.estimate.item) usually runs \(Money.range(m.estimate.low, m.estimate.high)) installed."
        }
        return BrainReply(reply: answer, edit: nil, estimate: match?.estimate, shop: match?.shop, suggestions: [])
    }

    static func looksLikeEdit(_ text: String) -> Bool {
        let t = text.lowercased()
        if ["what would", "how would", "show me", "what if", "picture it"].contains(where: { t.contains($0) }) { return true }
        return CostTable.looksLikeEdit(text)
    }

    private static func cleanInstruction(_ text: String) -> String {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasSuffix("?") { t.removeLast() }
        return t
    }

    private static func titleFor(_ text: String) -> String {
        let words = text.split(separator: " ").prefix(4).joined(separator: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

/// Facts about a specific car from the text model.
enum CarIntel {
    /// Looks up stock numbers for a car that is not in the built-in table.
    static func lookup(year: Int, make: String, model: String) async -> Car? {
        #if DEBUG
        if MockAI.enabled { return nil }
        #endif
        let system = "You are an automotive spec database. Reply with JSON only. Use factory figures in US units. If the car does not exist, reply {\"unknown\":true}."
        let styles = BodyStyle.allCases.map(\.rawValue).joined(separator: ", ")
        let user = """
        Car: \(year) \(make) \(model)
        JSON fields: "make" (properly capitalized), "model", "trim" (or null), "hp" (int), "torque" (int lb-ft), "zeroToSixty" (seconds), "weight" (int lb), "drive" (RWD, AWD, FWD or 4WD), "engine" (e.g. "3.0L twin-turbo I6"), "induction" (na, turbo, supercharged or electric), "redline" (int rpm), "body" (one of: \(styles)), "tier" (economy, sport, premium or exotic, by how expensive its parts and labor are).
        """
        guard let json = try? await GeminiClient().jsonReply(system: system, user: user) else { return nil }
        if json["unknown"] != nil { return nil }
        guard let hp = (json["hp"] as? NSNumber)?.intValue, hp > 20, hp < 3000,
              let tq = (json["torque"] as? NSNumber)?.intValue,
              let s = (json["zeroToSixty"] as? NSNumber)?.doubleValue,
              let lb = (json["weight"] as? NSNumber)?.intValue else { return nil }
        let spec = CarSpec(
            hp: hp, torque: tq, zeroToSixty: s, weight: lb,
            drive: Drivetrain(rawValue: (json["drive"] as? String) ?? "") ?? .rwd,
            engine: (json["engine"] as? String) ?? "Engine",
            induction: Induction(rawValue: (json["induction"] as? String) ?? "") ?? .na,
            redline: (json["redline"] as? NSNumber)?.intValue ?? 6500,
            body: BodyStyle(rawValue: (json["body"] as? String) ?? "") ?? .sedan)
        return Car(year: year, make: (json["make"] as? String) ?? make, model: (json["model"] as? String) ?? model,
                   trim: json["trim"] as? String, spec: spec, source: .ai,
                   tier: PriceTier(rawValue: (json["tier"] as? String) ?? "") ?? .sport)
    }

    /// Replaces the generic gains and prices with what tuners actually see on this car.
    static func tailorMods(car: Car) async -> [String: ModOverride]? {
        #if DEBUG
        if MockAI.enabled { return nil }
        #endif
        let mods = ModCatalog.available(for: car.spec).filter { !$0.support }
        let list = mods.map { "\($0.id): \($0.name)" }.joined(separator: "\n")
        let system = "You are a veteran tuner who has dynoed thousands of cars. Reply with JSON only. Be conservative and realistic. Numbers are crank gains from stock for that mod alone, in US units and US dollars for parts only."
        let user = """
        Car: \(car.fullName), \(car.spec.engine), stock \(car.spec.hp) hp / \(car.spec.torque) lb-ft.
        For each mod below return an object keyed by id with: "hp" (number), "torque" (number), "partsLow" (number), "partsHigh" (number), "note" (one short sentence specific to this car, what owners actually see or what to watch out for, no brand names unless you are certain).
        Mods:
        \(list)
        """
        guard let json = try? await GeminiClient().jsonReply(system: system, user: user) else { return nil }
        var out: [String: ModOverride] = [:]
        for m in mods {
            guard let o = json[m.id] as? [String: Any] else { continue }
            let hp = (o["hp"] as? NSNumber)?.doubleValue
            // Anything wild is ignored and the generic number stays.
            if let hp, hp < 0 || hp > Double(car.spec.hp) * 1.6 { continue }
            out[m.id] = ModOverride(
                hp: hp, torque: (o["torque"] as? NSNumber)?.doubleValue,
                partsLow: (o["partsLow"] as? NSNumber)?.doubleValue,
                partsHigh: (o["partsHigh"] as? NSNumber)?.doubleValue,
                note: o["note"] as? String)
        }
        return out.isEmpty ? nil : out
    }
}
