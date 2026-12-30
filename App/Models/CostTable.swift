import Foundation

/// A shop-installed price range for one visual change, shown under each render.
struct CostEstimate: Codable, Hashable {
    var item: String
    var low: Double
    var high: Double
    var note: String?
}

enum ShopCategory: String, CaseIterable, Identifiable, Codable {
    case wrap = "Wraps"
    case paint = "Paint"
    case wheels = "Wheels"
    case tint = "Tint"
    case tuning = "Tuning"
    case exhaust = "Exhaust"
    case suspension = "Suspension"
    case body = "Body kits"
    case detail = "Detail & PPF"

    var id: String { rawValue }

    /// What gets searched on the map. Shops describe themselves in different ways.
    var searchQueries: [String] {
        switch self {
        case .wrap: return ["car wrap", "vehicle wraps", "vinyl wrap shop"]
        case .paint: return ["auto paint shop", "auto body paint", "collision and paint"]
        case .wheels: return ["custom wheels", "wheel and tire shop", "rim shop"]
        case .tint: return ["window tinting", "car window tint", "auto tint"]
        case .tuning: return ["performance shop", "car tuning shop", "dyno tuning", "european auto performance"]
        case .exhaust: return ["custom exhaust", "muffler shop", "performance exhaust"]
        case .suspension: return ["suspension shop", "lowering and lift kits", "alignment and suspension"]
        case .body: return ["auto body shop", "body kit installation", "custom car shop"]
        case .detail: return ["paint protection film", "ppf car", "auto detailing"]
        }
    }

    var symbol: String {
        switch self {
        case .wrap: return "paintbrush.pointed"
        case .paint: return "paintpalette"
        case .wheels: return "circle.circle"
        case .tint: return "sun.max"
        case .tuning: return "gauge.with.dots.needle.67percent"
        case .exhaust: return "wind"
        case .suspension: return "arrow.down.to.line"
        case .body: return "car.side"
        case .detail: return "sparkle"
        }
    }
}

/// Works out what a typed request means when the AI is not available, and prices it.
/// Prices are typical US installed ranges, scaled by car tier and size.
enum CostTable {
    struct Match {
        var estimate: CostEstimate
        var shop: ShopCategory
    }

    private struct Rule {
        let words: [String]
        let item: String
        let low: Double
        let high: Double
        let shop: ShopCategory
        var note: String? = nil
    }

    private static let rules: [Rule] = [
        Rule(words: ["chrome wrap", "color shift", "colour shift", "chameleon", "holographic"], item: "Specialty film wrap", low: 5500, high: 9500, shop: .wrap, note: "Specialty films cost more and are harder to install."),
        Rule(words: ["respray", "repaint", "paint job", "paint it", "candy paint"], item: "Quality respray", low: 5000, high: 14000, shop: .paint, note: "Prep work drives the price."),
        Rule(words: ["two tone", "two-tone", "roof wrap", "black roof", "carbon roof"], item: "Roof wrap", low: 300, high: 800, shop: .wrap),
        Rule(words: ["ppf", "paint protection"], item: "Full PPF", low: 5000, high: 9000, shop: .detail),
        Rule(words: ["forged wheel", "forged rim", "forged"], item: "Forged wheels, mounted", low: 5500, high: 12000, shop: .wheels),
        Rule(words: ["powder coat", "refinish the wheel", "black out the wheel", "paint the wheel", "paint the rim"], item: "Wheel refinish", low: 600, high: 1200, shop: .wheels),
        Rule(words: ["rim", "wheel", "mesh", "monoblock", "deep dish", "bbs", "te37", "turbine"], item: "Wheels, mounted & balanced", low: 2200, high: 6000, shop: .wheels),
        Rule(words: ["air suspension", "bagged", "bags", "air ride"], item: "Air suspension, installed", low: 4000, high: 8000, shop: .suspension),
        Rule(words: ["lift", "lifted", "leveling"], item: "Lift kit, installed", low: 1200, high: 4500, shop: .suspension),
        Rule(words: ["coilover", "slam", "lower", "stance", "drop it"], item: "Coilovers, installed & aligned", low: 1900, high: 5500, shop: .suspension),
        Rule(words: ["wide body", "widebody", "wide-body", "over fender", "overfender"], item: "Widebody kit, fitted & painted", low: 9000, high: 30000, shop: .body, note: "Bolt-on kits sit at the low end. Molded kits cost far more."),
        Rule(words: ["front lip", "lip", "splitter"], item: "Front lip, fitted", low: 300, high: 1400, shop: .body),
        Rule(words: ["side skirt", "skirts"], item: "Side skirts, fitted", low: 450, high: 1800, shop: .body),
        Rule(words: ["diffuser"], item: "Rear diffuser, fitted", low: 450, high: 1800, shop: .body),
        Rule(words: ["wing", "spoiler", "ducktail", "duck tail"], item: "Rear aero, fitted", low: 500, high: 3500, shop: .body),
        Rule(words: ["carbon hood", "vented hood", "hood"], item: "Hood, fitted", low: 1400, high: 4500, shop: .body),
        Rule(words: ["body kit", "bodykit", "kit"], item: "Body kit, fitted & painted", low: 2500, high: 9000, shop: .body),
        Rule(words: ["limo", "tint", "smoked window", "dark window"], item: "Ceramic window tint", low: 350, high: 900, shop: .tint, note: "Check your state's legal limit."),
        Rule(words: ["smoke", "headlight", "taillight", "tail light"], item: "Light tint", low: 150, high: 500, shop: .tint),
        Rule(words: ["chrome delete", "blackout", "black out", "de-chrome", "dechrome"], item: "Chrome delete", low: 350, high: 950, shop: .wrap),
        Rule(words: ["caliper"], item: "Painted calipers", low: 300, high: 800, shop: .wheels),
        Rule(words: ["badge", "emblem", "debadge"], item: "Badge work", low: 80, high: 300, shop: .detail),
        Rule(words: ["exhaust", "quad tip", "exhaust tip"], item: "Exhaust, installed", low: 1000, high: 3500, shop: .exhaust),
        Rule(words: ["stripe", "livery", "graphic", "decal", "racing stripes"], item: "Stripes or livery", low: 400, high: 2500, shop: .wrap),
        Rule(words: ["wrap", "matte", "satin", "gloss", "color", "colour", "paint", "purple", "red", "blue", "green", "black", "white", "grey", "gray", "yellow", "orange", "pink", "silver", "gold", "bronze"], item: "Full vinyl wrap", low: 3000, high: 6000, shop: .wrap, note: "A respray to match runs $5k and up."),
    ]

    static func match(_ text: String, car: Car?) -> Match? {
        let t = text.lowercased()
        guard let rule = rules.first(where: { r in r.words.contains { t.contains($0) } }) else { return nil }
        var k = car?.tier.labor ?? 1
        if let body = car?.spec.body, [.suv, .truck, .van].contains(body), rule.shop == .wrap || rule.shop == .paint { k *= 1.2 }
        return Match(
            estimate: CostEstimate(item: rule.item, low: round(rule.low * k / 50) * 50, high: round(rule.high * k / 50) * 50, note: rule.note),
            shop: rule.shop)
    }

    /// True when the words sound like a request to change the picture.
    static func looksLikeEdit(_ text: String) -> Bool {
        let t = text.lowercased()
        if t.hasSuffix("?") {
            let asking = ["how much", "what ", "which ", "why ", "should ", "is it", "does ", "do ", "can you explain", "worth"]
            if asking.contains(where: { t.hasPrefix($0) }) { return false }
        }
        let verbs = ["make ", "change", "put ", "add ", "give ", "wrap", "paint", "swap", "lower", "lift", "slam", "tint", "black out", "remove", "delete", "turn it", "try ", "show me", "what would", "how would", "i want", "let's", "lets "]
        if verbs.contains(where: { t.contains($0) }) { return true }
        return rules.contains { r in r.words.contains { t.contains($0) } }
    }
}
