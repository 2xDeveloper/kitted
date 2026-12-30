import Foundation

enum Induction: String, Codable, CaseIterable, Identifiable {
    case na, turbo, supercharged, electric

    var id: String { rawValue }

    var label: String {
        switch self {
        case .na: return "Naturally aspirated"
        case .turbo: return "Turbocharged"
        case .supercharged: return "Supercharged"
        case .electric: return "Electric"
        }
    }
}

enum Drivetrain: String, Codable, CaseIterable, Identifiable {
    case rwd = "RWD", awd = "AWD", fwd = "FWD", fourWD = "4WD"
    var id: String { rawValue }
}

/// Stock factory numbers. Approximate, and the owner can edit them.
struct CarSpec: Codable, Hashable {
    var hp: Int
    var torque: Int
    var zeroToSixty: Double
    var weight: Int
    var drive: Drivetrain
    var engine: String
    var induction: Induction
    var redline: Int
    var body: BodyStyle
}

enum SpecSource: String, Codable {
    case catalog      // from the built-in table
    case ai           // estimated by the AI for a car not in the table
    case estimate     // rough defaults from the body style
    case owner        // edited by the owner
}

struct Car: Codable, Identifiable, Hashable {
    var id = UUID()
    var year: Int
    var make: String
    var model: String
    var trim: String?
    var spec: CarSpec
    var source: SpecSource = .catalog
    var tier: PriceTier = .sport

    /// "M5 Competition"
    var shortName: String {
        if let trim, !trim.isEmpty { return "\(model) \(trim)" }
        return model
    }

    /// "2021 BMW M5 Competition"
    var fullName: String { "\(year) \(make) \(shortName)" }

    private var soundName: String {
        if spec.induction == .electric { return "reveal_ev" }
        let e = spec.engine.uppercased()
        if e.contains("V8") || e.contains("V10") || e.contains("V12") { return "reveal_v8" }
        return spec.induction == .na ? "reveal_na" : "reveal_turbo"
    }

    var revealSpec: RevealSpec {
        var detail = "\(year)"
        detail += " · \(spec.body.label)"
        if source == .estimate { detail += " · estimated specs" }
        return RevealSpec(
            make: make,
            model: shortName,
            detail: detail,
            engine: "\(spec.engine) · \(spec.drive.rawValue)",
            hp: spec.hp,
            torque: spec.torque,
            zeroToSixty: spec.zeroToSixty,
            body: spec.body,
            redline: Double(spec.redline),
            electric: spec.induction == .electric,
            sound: soundName
        )
    }
}

/// How expensive parts and shop labor tend to be for this kind of car.
enum PriceTier: String, Codable {
    case economy, sport, premium, exotic

    var parts: Double {
        switch self {
        case .economy: return 0.85
        case .sport: return 1.0
        case .premium: return 1.25
        case .exotic: return 2.0
        }
    }

    var labor: Double {
        switch self {
        case .economy: return 0.9
        case .sport: return 1.0
        case .premium: return 1.2
        case .exotic: return 1.7
        }
    }
}
