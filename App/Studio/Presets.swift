import SwiftUI

/// A build request assembled from the option sheets.
struct PresetRequest {
    /// What appears in the chat, in the owner's voice.
    var spoken: String
    /// What the retoucher gets.
    var instruction: String
    var title: String
    /// Words the price table can match.
    var costKey: String
    var scope: EditScope = .car
}

enum PresetCategory: String, CaseIterable, Identifiable {
    case paint = "Paint"
    case wheels = "Wheels"
    case stance = "Stance"
    case body = "Aero"
    case glass = "Glass"
    case details = "Details"
    case scene = "Scene"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .paint: return "paintpalette"
        case .wheels: return "circle.circle"
        case .stance: return "arrow.down.to.line"
        case .body: return "car.side"
        case .glass: return "sun.max"
        case .details: return "wand.and.rays"
        case .scene: return "photo"
        }
    }
}

struct PaintColor: Identifiable, Hashable {
    let name: String
    let hex: UInt32
    var id: String { name }

    static let all: [PaintColor] = [
        PaintColor(name: "Nardo Grey", hex: 0x8C8F91),
        PaintColor(name: "Chalk", hex: 0xCFCBBF),
        PaintColor(name: "Frozen White", hex: 0xE9E9E5),
        PaintColor(name: "Liquid Silver", hex: 0xBFC3C7),
        PaintColor(name: "Battleship", hex: 0x55595C),
        PaintColor(name: "Jet Black", hex: 0x0C0C0E),
        PaintColor(name: "Midnight Purple", hex: 0x2C1B42),
        PaintColor(name: "Ultraviolet", hex: 0x4C2A92),
        PaintColor(name: "Midnight Blue", hex: 0x111E3F),
        PaintColor(name: "Riviera Blue", hex: 0x2E7AD8),
        PaintColor(name: "Miami Blue", hex: 0x08A6C9),
        PaintColor(name: "British Racing Green", hex: 0x10382B),
        PaintColor(name: "Python Green", hex: 0x5DAE3B),
        PaintColor(name: "Acid Green", hex: 0xB7E31B),
        PaintColor(name: "Sunflower", hex: 0xF2C318),
        PaintColor(name: "Papaya", hex: 0xF16A18),
        PaintColor(name: "Rosso Red", hex: 0xC4122C),
        PaintColor(name: "Burgundy", hex: 0x4F1020),
        PaintColor(name: "Rose Gold", hex: 0xC98F7E),
        PaintColor(name: "Bronze", hex: 0x7A5B38),
    ]
}

/// The sheet behind each category button. Real options, the way a shop would talk about them.
struct PresetSheet: View {
    let category: PresetCategory
    let onSend: (PresetRequest) -> Void
    @Environment(\.dismiss) private var dismiss

    // Paint
    @State private var finish = "Satin"
    @State private var color = PaintColor.all[0]
    @State private var paintArea = "Whole car"
    // Wheels
    @State private var wheelStyle = "Mesh"
    @State private var wheelFinish = "Satin bronze"
    @State private var wheelSize = "Stock size"
    // Single picks
    @State private var picks: Set<String> = []
    @State private var aeroFinish = "Carbon fiber"

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(category.rawValue)
                    .font(.kDisplay(22))
                    .foregroundStyle(K.text)
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(K.text2)
                        .frame(width: 34, height: 34)
                        .background(K.surfaceHigh, in: Circle())
                }
                .accessibilityLabel("Close")
            }
            .padding(.horizontal, K.gutter)
            .padding(.top, 30)
            .padding(.bottom, 22)

            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    switch category {
                    case .paint: paintOptions
                    case .wheels: wheelOptions
                    case .stance: pickList(Self.stanceOptions, single: true, label: "Ride height & fitment")
                    case .body: aeroOptions
                    case .glass: pickList(Self.glassOptions, single: false, label: "Choose any")
                    case .details: pickList(Self.detailOptions, single: false, label: "Choose any")
                    case .scene: pickList(Self.sceneOptions, single: true, label: "Put it here")
                    }
                }
                .padding(.horizontal, K.gutter)
                .padding(.bottom, 20)
            }

            Button {
                if let r = buildRequest() {
                    dismiss()
                    onSend(r)
                }
            } label: {
                Text(buttonLabel)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.horizontal, 12)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(buildRequest() == nil)
            .padding(.horizontal, K.gutter)
            .padding(.top, 14)
            .padding(.bottom, 16)
            .accessibilityIdentifier("preset.render")
        }
        .background(K.bg.ignoresSafeArea())
    }

    private var buttonLabel: String {
        buildRequest().map { "Render \($0.title.lowercased())" } ?? "Choose an option"
    }

    // MARK: Paint

    private var paintOptions: some View {
        VStack(alignment: .leading, spacing: 32) {
            optionRow("Finish", ["Gloss", "Satin", "Matte", "Metallic", "Pearl", "Chrome"], selection: $finish)
            VStack(alignment: .leading, spacing: 16) {
                TechLabel("Color")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 22) {
                    ForEach(PaintColor.all) { c in
                        Button {
                            color = c
                        } label: {
                            VStack(spacing: 6) {
                                PaintChip(color: Color(hex: c.hex), selected: color == c, finish: finish)
                                Text(c.name)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(color == c ? K.text : K.text2)
                                    .multilineTextAlignment(.center)
                                    .lineLimit(2)
                                    .frame(height: 26, alignment: .top)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            optionRow("Where", ["Whole car", "Roof only", "Hood only", "Mirrors only"], selection: $paintArea)
        }
    }

    // MARK: Wheels

    private var wheelOptions: some View {
        VStack(alignment: .leading, spacing: 32) {
            optionRow("Style", ["Mesh", "5-spoke", "Y-spoke", "Multi-spoke", "Monoblock", "Deep dish", "Turbine", "Beadlock"], selection: $wheelStyle)
            optionRow("Finish", ["Gloss black", "Satin black", "Satin bronze", "Gold", "Gunmetal", "Brushed silver", "Polished", "White"], selection: $wheelFinish)
            optionRow("Size", ["Stock size", "+1 inch", "+2 inch", "+3 inch"], selection: $wheelSize)
        }
    }

    // MARK: Aero

    private var aeroOptions: some View {
        VStack(alignment: .leading, spacing: 32) {
            pickList(Self.aeroParts, single: false, label: "Parts")
            optionRow("Material", ["Carbon fiber", "Gloss black", "Body color"], selection: $aeroFinish)
        }
    }

    // MARK: Pickers

    private func optionRow(_ label: String, _ options: [String], selection: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            TechLabel(label)
            FlowLayout(spacing: 10) {
                ForEach(options, id: \.self) { o in
                    OptionPill(title: o, selected: selection.wrappedValue == o) {
                        selection.wrappedValue = o
                    }
                }
            }
        }
    }

    private func pickList(_ options: [PresetOption], single: Bool, label: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            TechLabel(label)
            VStack(spacing: 0) {
                ForEach(options) { o in
                    Button {
                        if single {
                            picks = picks.contains(o.id) ? [] : [o.id]
                        } else if picks.contains(o.id) {
                            picks.remove(o.id)
                        } else {
                            picks.insert(o.id)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(o.title)
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(K.text)
                                if let sub = o.subtitle {
                                    Text(sub)
                                        .font(.system(size: 13))
                                        .foregroundStyle(K.text2)
                                }
                            }
                            Spacer()
                            Image(systemName: picks.contains(o.id) ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 21, weight: .regular))
                                .foregroundStyle(picks.contains(o.id) ? K.volt : K.text3)
                        }
                        .padding(.vertical, 18)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if o.id != options.last?.id { Hairline() }
                }
            }
        }
    }

    // MARK: Output

    private func buildRequest() -> PresetRequest? {
        switch category {
        case .paint:
            let what = "\(finish.lowercased()) \(color.name)"
            let area: String
            let spoken: String
            switch paintArea {
            case "Roof only":
                area = "Change only the roof panel to \(what). The rest of the car keeps its current paint."
                spoken = "Wrap the roof in \(what)"
            case "Hood only":
                area = "Change only the hood to \(what). The rest of the car keeps its current paint."
                spoken = "Wrap the hood in \(what)"
            case "Mirrors only":
                area = "Change only the mirror caps to \(what). The rest of the car keeps its current paint."
                spoken = "Do the mirrors in \(what)"
            default:
                area = "Wrap every painted body panel in \(what). Finish: \(finish.lowercased())."
                spoken = "Wrap it in \(what)"
            }
            return PresetRequest(spoken: spoken, instruction: area, title: "\(finish) \(color.name)",
                                 costKey: paintArea == "Whole car" ? (finish == "Chrome" ? "chrome wrap" : "wrap") : "roof wrap")
        case .wheels:
            var inst = "Replace all the wheels with \(wheelFinish.lowercased()) \(wheelStyle.lowercased()) wheels."
            if wheelSize != "Stock size" {
                inst += " Make them \(wheelSize.replacingOccurrences(of: "+", with: "")) larger in diameter than the current wheels, with a lower profile tire so the overall tire height stays the same."
            }
            let size = wheelSize == "Stock size" ? "" : " \(wheelSize)"
            return PresetRequest(spoken: "Swap to \(wheelFinish.lowercased()) \(wheelStyle.lowercased()) wheels\(size)", instruction: inst,
                                 title: "\(wheelFinish) \(wheelStyle)", costKey: "wheel")
        case .stance:
            guard let id = picks.first, let o = Self.stanceOptions.first(where: { $0.id == id }) else { return nil }
            return PresetRequest(spoken: o.title, instruction: o.instruction, title: o.title, costKey: o.cost)
        case .body:
            let chosen = Self.aeroParts.filter { picks.contains($0.id) }
            guard !chosen.isEmpty else { return nil }
            let names = chosen.map { $0.title.lowercased() }
            let list = ListFormatter.localizedString(byJoining: names)
            let wide = picks.contains("widebody")
            var inst = "Add to the car: " + chosen.map(\.instruction).joined(separator: " ")
            inst += " Material for the new parts: \(aeroFinish.lowercased())."
            return PresetRequest(spoken: "Add \(list) in \(aeroFinish.lowercased())", instruction: inst,
                                 title: chosen.count == 1 ? chosen[0].title : "\(chosen.count)-piece aero",
                                 costKey: wide ? "widebody" : (chosen.count > 2 ? "body kit" : chosen[0].cost))
        case .glass:
            return combined(Self.glassOptions, fallbackCost: "tint")
        case .details:
            return combined(Self.detailOptions, fallbackCost: "chrome delete")
        case .scene:
            guard let id = picks.first, let o = Self.sceneOptions.first(where: { $0.id == id }) else { return nil }
            return PresetRequest(spoken: o.title, instruction: o.instruction, title: o.title, costKey: "", scope: .scene)
        }
    }

    private func combined(_ options: [PresetOption], fallbackCost: String) -> PresetRequest? {
        let chosen = options.filter { picks.contains($0.id) }
        guard let first = chosen.first else { return nil }
        let spoken = chosen.map(\.title).joined(separator: ", ")
        return PresetRequest(spoken: spoken, instruction: chosen.map(\.instruction).joined(separator: " "),
                             title: chosen.count == 1 ? first.title : "\(chosen.count) changes", costKey: first.cost.isEmpty ? fallbackCost : first.cost)
    }

    // MARK: Option data

    static let stanceOptions: [PresetOption] = [
        PresetOption(id: "low1", title: "Lowered 1 inch", subtitle: "Springs. Tasteful and daily-friendly.", instruction: "Lower the car's body by about one inch. Reduce the gap between the tires and fender arches evenly at all corners.", cost: "lower"),
        PresetOption(id: "low2", title: "Lowered 2 inches", subtitle: "Coilovers. Clean drop, minimal arch gap.", instruction: "Lower the car's body by about two inches on coilovers, leaving a small even gap between the tires and fender arches.", cost: "coilover"),
        PresetOption(id: "slam", title: "Slammed", subtitle: "Air or static. Fender on tire.", instruction: "Slam the car: lower the body until the fender lips sit right at the top of the tires, with no arch gap, as on air suspension. Keep the wheels on the ground.", cost: "air suspension"),
        PresetOption(id: "flush", title: "Flush fitment", subtitle: "Wheels pushed out to the fender line.", instruction: "Give the car flush fitment: push the wheels out so the outer wheel face sits flush with the fender lips at all corners, with a small drop in ride height.", cost: "wheel"),
        PresetOption(id: "lift2", title: "Lifted 2 inches", subtitle: "Leveling kit and taller tires.", instruction: "Lift the vehicle about two inches with a leveling kit and slightly taller all-terrain tires.", cost: "lift"),
        PresetOption(id: "lift4", title: "Lifted 4 inches", subtitle: "Full lift and off-road tires.", instruction: "Lift the vehicle about four inches on an off-road suspension kit with large all-terrain tires that fill the arches.", cost: "lift"),
    ]

    static let aeroParts: [PresetOption] = [
        PresetOption(id: "lip", title: "Front lip", subtitle: nil, instruction: "A low front lip splitter fitted under the front bumper.", cost: "front lip"),
        PresetOption(id: "skirts", title: "Side skirts", subtitle: nil, instruction: "Side skirt extensions along both rocker panels.", cost: "side skirt"),
        PresetOption(id: "diffuser", title: "Rear diffuser", subtitle: nil, instruction: "A rear diffuser with vertical fins under the rear bumper.", cost: "diffuser"),
        PresetOption(id: "ducktail", title: "Ducktail spoiler", subtitle: nil, instruction: "A subtle ducktail spoiler on the trunk lid.", cost: "ducktail"),
        PresetOption(id: "wing", title: "GT wing", subtitle: nil, instruction: "A large GT wing on swan-neck mounts on the trunk.", cost: "wing"),
        PresetOption(id: "hood", title: "Vented hood", subtitle: nil, instruction: "A vented performance hood with heat extractors, replacing the stock hood.", cost: "hood"),
        PresetOption(id: "widebody", title: "Widebody kit", subtitle: "Bolt-on over-fenders", instruction: "A bolt-on widebody kit: wider fender flares at all four corners with exposed rivets, and wheels pushed out to fill them.", cost: "widebody"),
    ]

    static let glassOptions: [PresetOption] = [
        PresetOption(id: "limo", title: "5% limo tint", subtitle: "Nearly black. Not street legal up front in most states.", instruction: "Tint all side and rear windows to a very dark 5 percent limo tint.", cost: "tint"),
        PresetOption(id: "tint20", title: "20% tint", subtitle: "Dark, classy, still see-through.", instruction: "Tint all side and rear windows to a dark 20 percent tint.", cost: "tint"),
        PresetOption(id: "tint35", title: "35% tint", subtitle: "Legal in many states.", instruction: "Tint all side and rear windows to a medium 35 percent tint.", cost: "tint"),
        PresetOption(id: "smokeTail", title: "Smoked taillights", subtitle: nil, instruction: "Darken the taillight lenses with a smoked tint film.", cost: "taillight"),
        PresetOption(id: "smokeHead", title: "Smoked headlights", subtitle: nil, instruction: "Darken the headlight lenses with a light smoked tint film.", cost: "headlight"),
        PresetOption(id: "yellowFog", title: "Yellow fog lights", subtitle: nil, instruction: "Give the fog lights a yellow selective tint.", cost: "headlight"),
    ]

    static let detailOptions: [PresetOption] = [
        PresetOption(id: "chrome", title: "Chrome delete", subtitle: "All brightwork goes gloss black", instruction: "Black out all chrome trim, window surrounds and grille surrounds in gloss black.", cost: "chrome delete"),
        PresetOption(id: "badges", title: "Black badges", subtitle: nil, instruction: "Change the badges and emblems to gloss black.", cost: "badge"),
        PresetOption(id: "debadge", title: "Debadge", subtitle: "Smooth panels, no emblems", instruction: "Remove the badges and emblems from the body panels, leaving clean smooth paint.", cost: "badge"),
        PresetOption(id: "redCal", title: "Red calipers", subtitle: nil, instruction: "Paint the brake calipers bright red.", cost: "caliper"),
        PresetOption(id: "yellowCal", title: "Yellow calipers", subtitle: nil, instruction: "Paint the brake calipers yellow.", cost: "caliper"),
        PresetOption(id: "stripes", title: "Center stripes", subtitle: "Twin racing stripes", instruction: "Add twin center racing stripes running over the hood, roof and trunk in a color that contrasts with the paint.", cost: "stripes"),
        PresetOption(id: "blackRoof", title: "Gloss black roof", subtitle: "Two-tone", instruction: "Wrap the roof panel in gloss black for a two-tone look.", cost: "black roof"),
    ]

    static let sceneOptions: [PresetOption] = [
        PresetOption(id: "studio", title: "Photo studio", subtitle: "Dark seamless backdrop, softbox light", instruction: "Move the car into a dark professional car photo studio with a seamless backdrop and overhead softbox lighting, updating reflections on the car to match.", cost: ""),
        PresetOption(id: "canyon", title: "Canyon road", subtitle: "Golden hour", instruction: "Place the car on an empty canyon road at golden hour, updating the light and reflections on the car to match.", cost: ""),
        PresetOption(id: "tokyo", title: "Tokyo at night", subtitle: "Wet street, neon signs", instruction: "Place the car on a wet Tokyo street at night with neon signs, updating the light and reflections on the car to match.", cost: ""),
        PresetOption(id: "track", title: "Race track", subtitle: "Pit straight, overcast", instruction: "Place the car on the pit straight of a race track under an overcast sky, updating the light and reflections on the car to match.", cost: ""),
        PresetOption(id: "desert", title: "Salt flats", subtitle: "Bright, endless horizon", instruction: "Place the car on bright white salt flats with an empty horizon, updating the light and reflections on the car to match.", cost: ""),
    ]
}

struct PresetOption: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String?
    let instruction: String
    let cost: String
}

/// A paint sample that hints at the finish.
struct PaintChip: View {
    let color: Color
    let selected: Bool
    let finish: String

    private var sheen: Double {
        switch finish {
        case "Gloss", "Chrome", "Pearl": return 0.55
        case "Metallic": return 0.42
        case "Satin": return 0.2
        default: return 0.07
        }
    }

    var body: some View {
        Circle()
            .fill(color)
            .overlay {
                Circle().fill(
                    LinearGradient(colors: [Color.white.opacity(sheen), .clear, Color.black.opacity(0.3)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay { Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 1) }
            .padding(3)
            .overlay {
                if selected { Circle().strokeBorder(K.volt, lineWidth: 2) }
            }
            .frame(width: 58, height: 58)
    }
}

/// Wraps pills onto new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 340
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxX: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 {
                x = 0
                y += rowH + spacing
                rowH = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x)
            rowH = max(rowH, size.height)
        }
        return CGSize(width: min(maxX, width), height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowH + spacing
                rowH = 0
            }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowH = max(rowH, size.height)
        }
    }
}
