import Foundation

/// Sections on the Dyno screen.
enum ModSection: String, CaseIterable, Identifiable, Codable {
    case boltOns = "Bolt-ons"
    case tune = "Tune & fuel"
    case power = "Power adders"
    case driveline = "Driveline"
    case chassis = "Chassis"
    case grip = "Wheels & tires"
    case weight = "Weight"

    var id: String { rawValue }
}

/// One thing you can do to the car.
struct PerfMod: Identifiable, Hashable {
    let id: String
    let name: String
    let section: ModSection
    let note: String
    /// Percent crank power by induction type. nil = does not apply.
    let hpGain: [Induction: Double]
    let tqGain: [Induction: Double]
    /// Flat power gain, on top of the percent. Used for nitrous.
    var hpFlat: Double = 0
    var tqFlat: Double = 0
    let parts: ClosedRange<Double>
    let laborHours: Double
    var weightLb: Double = 0
    /// Multiplier on launch traction. Above 1 means better launches.
    var launchGrip: Double = 1
    var requires: [String] = []
    var excludes: [String] = []
    /// May fail a smog check or be off-road only in some states.
    var emissions = false
    /// Adds no power, included for handling or reliability.
    var support = false

    func applies(to induction: Induction) -> Bool {
        hpGain[induction] != nil
    }
}

enum ModCatalog {
    private static func gains(_ na: Double?, _ turbo: Double?, _ sc: Double?, ev: Double? = nil) -> [Induction: Double] {
        var out: [Induction: Double] = [:]
        if let na { out[.na] = na }
        if let turbo { out[.turbo] = turbo }
        if let sc { out[.supercharged] = sc }
        if let ev { out[.electric] = ev }
        return out
    }

    static let all: [PerfMod] = [
        // Bolt-ons
        PerfMod(id: "intake", name: "Cold air intake", section: .boltOns,
                note: "Mostly sound and throttle feel. Real gains show up once it's tuned.",
                hpGain: gains(1.5, 2, 1.5), tqGain: gains(1, 2, 1.5), parts: 250...700, laborHours: 1),
        PerfMod(id: "catback", name: "Cat-back exhaust", section: .boltOns,
                note: "Sound and a little weight. Power gain is modest on its own.",
                hpGain: gains(2, 1.5, 2), tqGain: gains(1.5, 1.5, 2), parts: 800...2800, laborHours: 2.5, weightLb: -20),
        PerfMod(id: "headers", name: "Long-tube headers", section: .boltOns,
                note: "The biggest bolt-on for an NA or blown engine. Needs a tune.",
                hpGain: gains(6, nil, 6), tqGain: gains(5, nil, 5), parts: 900...2600, laborHours: 7, requires: ["tune1"], emissions: true),
        PerfMod(id: "downpipe", name: "Catted downpipe", section: .boltOns,
                note: "Frees the turbo up. Usually paired with a Stage 2 tune.",
                hpGain: gains(nil, 6, nil), tqGain: gains(nil, 7, nil), parts: 500...1800, laborHours: 3.5, requires: ["tune1"], emissions: true),
        PerfMod(id: "intercooler", name: "Front-mount intercooler", section: .boltOns,
                note: "Holds power on back-to-back pulls and in the heat.",
                hpGain: gains(nil, 3, 2), tqGain: gains(nil, 3, 2), parts: 600...1800, laborHours: 3.5),

        // Tune & fuel
        PerfMod(id: "tune1", name: "Stage 1 tune", section: .tune,
                note: "Best power per dollar on a turbo car. Software only, no parts.",
                hpGain: gains(4, 18, 9), tqGain: gains(4, 22, 9), parts: 400...1200, laborHours: 0.5, excludes: ["tune2"]),
        PerfMod(id: "tune2", name: "Stage 2 tune", section: .tune,
                note: "More boost and timing. Expects an intake and downpipe or headers.",
                hpGain: gains(nil, 30, 16), tqGain: gains(nil, 34, 16), parts: 600...1500, laborHours: 0.5, requires: ["intake"], excludes: ["tune1"], emissions: true),
        PerfMod(id: "e85", name: "E85 flex fuel kit", section: .tune,
                note: "Cheap octane. Big gains on boost if you can get the fuel.",
                hpGain: gains(5, 12, 10), tqGain: gains(5, 13, 10), parts: 600...1500, laborHours: 3, emissions: true),
        PerfMod(id: "fuel", name: "Fuel system upgrade", section: .tune,
                note: "Pumps and injectors. Needed before serious power, adds none itself.",
                hpGain: gains(0, 0, 0), tqGain: gains(0, 0, 0), parts: 800...2800, laborHours: 6, support: true),

        // Power adders
        PerfMod(id: "turbos", name: "Upgraded turbos", section: .power,
                note: "The big step. Plan on fuel, cooling and a custom tune with it.",
                hpGain: gains(nil, 40, nil), tqGain: gains(nil, 36, nil), parts: 3500...9000, laborHours: 16, requires: ["fuel", "intercooler"], emissions: true),
        PerfMod(id: "pulley", name: "Smaller pulley & tune", section: .power,
                note: "Spins the supercharger harder. Easy power, more heat.",
                hpGain: gains(nil, nil, 12), tqGain: gains(nil, nil, 10), parts: 500...1600, laborHours: 3, requires: ["tune1"], emissions: true),
        PerfMod(id: "supercharger", name: "Supercharger kit", section: .power,
                note: "Instant low-end torque and a whine you'll hear from down the block.",
                hpGain: gains(45, nil, nil), tqGain: gains(38, nil, nil), parts: 6000...11000, laborHours: 22, excludes: ["turbokit"], emissions: true),
        PerfMod(id: "turbokit", name: "Turbo kit", section: .power,
                note: "The most power an NA build can make, and the most supporting work.",
                hpGain: gains(60, nil, nil), tqGain: gains(52, nil, nil), parts: 6500...14000, laborHours: 28, requires: ["fuel"], excludes: ["supercharger"], emissions: true),
        PerfMod(id: "nitrous", name: "75-shot nitrous", section: .power,
                note: "Cheap power on a button. Bottle refills are the running cost.",
                hpGain: gains(0, 0, 0), tqGain: gains(0, 0, 0), hpFlat: 75, tqFlat: 85, parts: 700...1500, laborHours: 4, weightLb: 25, emissions: true),

        // Driveline
        PerfMod(id: "tcu", name: "Launch & TCU tune", section: .driveline,
                note: "Faster shifts and a harder launch from the same power.",
                hpGain: gains(0, 0, 0), tqGain: gains(0, 0, 0), parts: 300...900, laborHours: 0.5, launchGrip: 1.03, support: true),
        PerfMod(id: "lsd", name: "Limited-slip diff", section: .driveline,
                note: "Puts power down out of corners instead of spinning one wheel.",
                hpGain: gains(0, 0, 0, ev: 0), tqGain: gains(0, 0, 0, ev: 0), parts: 900...2000, laborHours: 6, launchGrip: 1.05, support: true),
        PerfMod(id: "clutch", name: "Clutch & flywheel", section: .driveline,
                note: "Manual cars only. Holds the extra torque and revs quicker.",
                hpGain: gains(0, 0, 0), tqGain: gains(0, 0, 0), parts: 900...2500, laborHours: 8, weightLb: -8, launchGrip: 1.01, support: true),

        // Chassis
        PerfMod(id: "coilovers", name: "Coilovers", section: .chassis,
                note: "Sets ride height and damping. The first real handling mod.",
                hpGain: gains(0, 0, 0, ev: 0), tqGain: gains(0, 0, 0, ev: 0), parts: 1200...4500, laborHours: 5, launchGrip: 1.01, support: true),
        PerfMod(id: "swaybars", name: "Sway bars", section: .chassis,
                note: "Flatter cornering for the money. Pairs well with coilovers.",
                hpGain: gains(0, 0, 0, ev: 0), tqGain: gains(0, 0, 0, ev: 0), parts: 400...1100, laborHours: 3, support: true),
        PerfMod(id: "bbk", name: "Big brake kit", section: .chassis,
                note: "Fade-free stopping. Check your wheels clear the calipers.",
                hpGain: gains(0, 0, 0, ev: 0), tqGain: gains(0, 0, 0, ev: 0), parts: 2500...6500, laborHours: 3, weightLb: 6, support: true),

        // Grip
        PerfMod(id: "tires", name: "200-treadwear tires", section: .grip,
                note: "The cheapest way to shave 0-60. Wear out quicker, hate the cold.",
                hpGain: gains(0, 0, 0, ev: 0), tqGain: gains(0, 0, 0, ev: 0), parts: 1000...2400, laborHours: 1, launchGrip: 1.12, support: true),
        PerfMod(id: "wheels", name: "Forged wheels", section: .grip,
                note: "Lighter unsprung weight sharpens everything. Costs real money.",
                hpGain: gains(0, 0, 0, ev: 0), tqGain: gains(0, 0, 0, ev: 0), parts: 3000...8000, laborHours: 1, weightLb: -40, launchGrip: 1.01, support: true),

        // Weight
        PerfMod(id: "carbon", name: "Carbon hood & trunk", section: .weight,
                note: "Light up high where it counts. Fit and finish varies by brand.",
                hpGain: gains(0, 0, 0, ev: 0), tqGain: gains(0, 0, 0, ev: 0), parts: 1800...5000, laborHours: 4, weightLb: -35, support: true),
        PerfMod(id: "battery", name: "Lithium battery", section: .weight,
                note: "Easy 25 pounds gone for a few hundred bucks.",
                hpGain: gains(0, 0, 0), tqGain: gains(0, 0, 0), parts: 500...1100, laborHours: 0.5, weightLb: -25, support: true),
        PerfMod(id: "seats", name: "Bucket seats", section: .weight,
                note: "Holds you in and drops weight. Check your airbag sensors.",
                hpGain: gains(0, 0, 0, ev: 0), tqGain: gains(0, 0, 0, ev: 0), parts: 1200...4500, laborHours: 2, weightLb: -50, support: true),
    ]

    /// One-tap packages, the way shops and forums talk about builds.
    static func quickBuild(_ name: String, for spec: CarSpec) -> [String] {
        switch (name, spec.induction) {
        case ("Stage 1", .turbo): return ["intake", "tune1"]
        case ("Stage 2", .turbo): return ["intake", "downpipe", "intercooler", "tune2"]
        case ("Full send", .turbo): return ["intake", "downpipe", "intercooler", "catback", "tune2", "e85", "fuel", "turbos", "tires", "lsd"]
        case ("Stage 1", .supercharged): return ["intake", "catback", "tune1"]
        case ("Stage 2", .supercharged): return ["intake", "headers", "catback", "tune2", "pulley"]
        case ("Full send", .supercharged): return ["intake", "headers", "catback", "intercooler", "tune2", "pulley", "e85", "fuel", "tires", "lsd"]
        case ("Stage 1", .na): return ["intake", "catback", "tune1"]
        case ("Stage 2", .na): return ["intake", "catback", "headers", "tune1"]
        case ("Full send", .na): return ["intake", "catback", "headers", "tune1", "fuel", "supercharger", "tires", "lsd"]
        case ("Stage 1", .electric): return ["tires"]
        case ("Stage 2", .electric): return ["tires", "wheels", "coilovers"]
        case ("Full send", .electric): return ["tires", "wheels", "coilovers", "swaybars", "bbk", "carbon", "seats"]
        default: return []
        }
    }

    static func available(for spec: CarSpec) -> [PerfMod] {
        all.filter { $0.applies(to: spec.induction) }
    }

    static func byID(_ id: String) -> PerfMod? { all.first { $0.id == id } }
}

/// Per-car numbers the AI worked out, replacing the generic gains and prices.
struct ModOverride: Codable, Hashable {
    var hp: Double?
    var torque: Double?
    var partsLow: Double?
    var partsHigh: Double?
    var note: String?
}

struct BuildResult: Equatable {
    var hp: Double
    var torque: Double
    var weight: Double
    var zeroToSixty: Double
    var quarterMile: Double
    var trapSpeed: Double
    var costLow: Double
    var costHigh: Double
    var laborHours: Double
    var emissionsFlag: Bool
    var stockQuarter: Double
    var stockTrap: Double
}

enum BuildEngine {
    static let shopRate: ClosedRange<Double> = 110...190

    /// Dollars for one mod including shop labor, scaled to the car.
    static func cost(_ mod: PerfMod, car: Car, override: ModOverride? = nil) -> ClosedRange<Double> {
        let low = (override?.partsLow ?? mod.parts.lowerBound * car.tier.parts) + mod.laborHours * shopRate.lowerBound * car.tier.labor
        let high = (override?.partsHigh ?? mod.parts.upperBound * car.tier.parts) + mod.laborHours * shopRate.upperBound * car.tier.labor
        return low...max(low, high)
    }

    /// Crank HP added by one mod in isolation, for the list rows.
    static func hpGain(_ mod: PerfMod, car: Car, override: ModOverride? = nil) -> Double {
        if let v = override?.hp { return v }
        return Double(car.spec.hp) * (mod.hpGain[car.spec.induction] ?? 0) / 100 + mod.hpFlat
    }

    static func tqGain(_ mod: PerfMod, car: Car, override: ModOverride? = nil) -> Double {
        if let v = override?.torque { return v }
        return Double(car.spec.torque) * (mod.tqGain[car.spec.induction] ?? 0) / 100 + mod.tqFlat
    }

    static func compute(car: Car, selected: Set<String>, overrides: [String: ModOverride] = [:]) -> BuildResult {
        let s = car.spec
        var hp = Double(s.hp)
        var tq = Double(s.torque)
        var weight = Double(s.weight)
        var low = 0.0, high = 0.0, hours = 0.0
        var grip = 1.0
        var emissions = false
        var hpMul = 1.0, tqMul = 1.0
        var hpAdd = 0.0, tqAdd = 0.0

        for id in selected {
            guard let mod = ModCatalog.byID(id) else { continue }
            if let o = overrides[id] {
                hpAdd += o.hp ?? 0
                tqAdd += o.torque ?? 0
            } else {
                hpMul *= 1 + (mod.hpGain[s.induction] ?? 0) / 100
                tqMul *= 1 + (mod.tqGain[s.induction] ?? 0) / 100
                hpAdd += mod.hpFlat
                tqAdd += mod.tqFlat
            }
            weight += mod.weightLb
            grip *= mod.launchGrip
            let c = cost(mod, car: car, override: overrides[id])
            low += c.lowerBound
            high += c.upperBound
            hours += mod.laborHours
            emissions = emissions || mod.emissions
        }
        hp = hp * hpMul + hpAdd
        tq = tq * tqMul + tqAdd

        // Quarter mile from the classic Hale formulas, calibrated against the stock car's published 0-60.
        func et(_ p: Double, _ w: Double) -> Double { 5.825 * pow(w / max(p * 0.87, 1), 1.0 / 3.0) }
        func trap(_ p: Double, _ w: Double) -> Double { 234 * pow(max(p * 0.87, 1) / w, 1.0 / 3.0) }

        let stockPW = Double(s.hp) / Double(s.weight)
        let newPW = hp / weight

        // 0-60: scales with power-to-weight until traction runs out. RWD runs out sooner.
        let tractionExponent: Double
        switch s.drive {
        case .awd, .fourWD: tractionExponent = 0.72
        case .rwd: tractionExponent = stockPW > 0.14 ? 0.32 : 0.55
        case .fwd: tractionExponent = stockPW > 0.09 ? 0.30 : 0.50
        }
        var zero = s.zeroToSixty * pow(stockPW / newPW, tractionExponent)
        zero /= pow(grip, 0.55)
        // Street tires will not beat physics.
        let floorTime: Double
        switch s.drive {
        case .awd, .fourWD: floorTime = grip > 1.08 ? 2.0 : 2.3
        case .rwd: floorTime = grip > 1.08 ? 2.8 : 3.1
        case .fwd: floorTime = grip > 1.08 ? 3.6 : 4.0
        }
        zero = max(min(zero, s.zeroToSixty), min(floorTime, s.zeroToSixty))

        let quarter = et(hp, weight) * (grip > 1 ? pow(1 / grip, 0.25) : 1)

        return BuildResult(
            hp: hp, torque: tq, weight: weight, zeroToSixty: zero,
            quarterMile: quarter, trapSpeed: trap(hp, weight),
            costLow: low, costHigh: high, laborHours: hours, emissionsFlag: emissions,
            stockQuarter: et(Double(s.hp), Double(s.weight)), stockTrap: trap(Double(s.hp), Double(s.weight)))
    }

    /// Mods needed by this selection that are not in it yet, in a friendly order.
    static func missingRequirements(selected: Set<String>) -> [PerfMod] {
        var missing: [PerfMod] = []
        for id in selected {
            guard let mod = ModCatalog.byID(id) else { continue }
            for r in mod.requires where !selected.contains(r) {
                // A Stage 2 tune satisfies anything that asks for Stage 1.
                if r == "tune1" && selected.contains("tune2") { continue }
                if let m = ModCatalog.byID(r), !missing.contains(m) { missing.append(m) }
            }
        }
        return missing
    }

    // MARK: Dyno sheet

    struct DynoPoint: Identifiable {
        var rpm: Double
        var hp: Double
        var torque: Double
        var id: Double { rpm }
    }

    /// A believable power curve for the sheet. Peaks match the numbers exactly.
    static func curve(hp: Double, torque: Double, spec: CarSpec) -> [DynoPoint] {
        let redline = Double(spec.redline)
        let isEV = spec.induction == .electric
        let start = isEV ? 500.0 : 1500.0
        let steps = 48
        var raw: [(Double, Double)] = []
        for i in 0...steps {
            let rpm = start + (redline - start) * Double(i) / Double(steps)
            let x = rpm / redline
            var shape: Double
            switch spec.induction {
            case .turbo:
                // Spool, a long plateau, gentle fall at the top.
                let spool = min(1, pow(max(x - 0.14, 0) / 0.20, 1.4))
                let fall = x > 0.72 ? 1 - pow((x - 0.72) / 0.28, 2) * 0.32 : 1
                shape = (0.35 + 0.65 * spool) * fall
            case .supercharged:
                let rise = 0.72 + 0.28 * min(1, x / 0.55)
                let fall = x > 0.78 ? 1 - pow((x - 0.78) / 0.22, 2) * 0.24 : 1
                shape = rise * fall
            case .na:
                let hump = exp(-pow((x - 0.68) / 0.42, 2))
                shape = 0.58 + 0.42 * hump
            case .electric:
                shape = x < 0.42 ? 1 : 0.42 / x
            }
            raw.append((rpm, shape))
        }
        let peak = raw.map { $0.1 }.max() ?? 1
        let base = raw.map { (rpm: $0.0, t: torque * $0.1 / peak) }

        // Shape the top end until peak power is right. Torque never goes above its peak, and
        // HP is always TQ x RPM / 5252, so the curves cross at 5252 like every real dyno sheet.
        func curve(lift: Double) -> [DynoPoint] {
            base.map { p in
                let x = p.rpm / redline
                let w = max(0, min(1, (x - 0.42) / 0.45))
                let t = min(torque, p.t * (1 + lift * w))
                return DynoPoint(rpm: p.rpm, hp: t * p.rpm / 5252, torque: t)
            }
        }
        func peakHP(_ pts: [DynoPoint]) -> Double { pts.map(\.hp).max() ?? 0 }
        var lo = -0.85, hi = 3.0
        for _ in 0..<26 {
            let mid = (lo + hi) / 2
            if peakHP(curve(lift: mid)) < hp { lo = mid } else { hi = mid }
        }
        let pts = curve(lift: (lo + hi) / 2)
        let got = peakHP(pts)
        // If the numbers can't both be true at this redline, keep the headline number honest.
        if abs(got - hp) / max(hp, 1) > 0.01 {
            return pts.map { DynoPoint(rpm: $0.rpm, hp: $0.hp * hp / max(got, 1), torque: $0.torque) }
        }
        return pts
    }
}
