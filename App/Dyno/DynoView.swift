import SwiftUI

/// Pick mods, watch the sheet move. Every number updates live.
struct DynoView: View {
    @EnvironmentObject private var app: AppModel
    @State private var tailoring = false
    @State private var tailorFailed = false
    @AppStorage("dynoAtWheels") private var atWheels = false

    private var car: Car? { app.currentCar }

    var body: some View {
        ZStack {
            K.bg.ignoresSafeArea()
            if let car {
                content(car)
            }
        }
    }

    private func selected(_ car: Car) -> Set<String> {
        Set(app.project(for: car.id).selectedMods)
    }

    private func overrides(_ car: Car) -> [String: ModOverride] {
        app.project(for: car.id).modOverrides ?? [:]
    }

    private func content(_ car: Car) -> some View {
        let sel = selected(car)
        let result = BuildEngine.compute(car: car, selected: sel, overrides: overrides(car))
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header(car)
                if car.source == .estimate {
                    Text("Starting from rough numbers for this car. Set the real ones in Garage, Edit numbers.")
                        .font(.system(size: 13))
                        .foregroundStyle(K.text2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)
                }
                powerBlock(car, result: result)
                    .padding(.top, 30)
                quickBuilds(car, selected: sel)
                    .padding(.top, 28)
                DynoChart(hp: result.hp * loss(car), torque: result.torque * loss(car), stockHP: Double(car.spec.hp) * loss(car), stockTorque: Double(car.spec.torque) * loss(car), spec: car.spec)
                    .frame(height: 230)
                    .padding(.top, 34)
                    .animation(.spring(response: 0.5, dampingFraction: 0.82), value: result.hp * loss(car))
                timesRow(car, result: result)
                    .padding(.top, 28)
                tailorRow(car)
                    .padding(.top, 28)
                missingBanner(car, selected: sel)
                modList(car, selected: sel)
                    .padding(.top, 10)
                footnote(result)
                    .padding(.top, 28)
                    .padding(.bottom, 24)
            }
            .padding(.horizontal, K.gutter)
        }
        .statusBarBackdrop()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            buildBar(car, result: result, count: sel.count)
        }
    }

    // MARK: Header

    private func header(_ car: Car) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Dyno")
                    .font(.kDisplay(27))
                    .foregroundStyle(K.text)
                Text("\(car.shortName) · \(car.spec.engine)")
                    .font(.system(size: 13))
                    .foregroundStyle(K.text2)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            // Everyone argues crank versus wheel. Show both.
            HStack(spacing: 0) {
                segment("Crank", on: !atWheels) { atWheels = false }
                segment("Wheel", on: atWheels) { atWheels = true }
            }
            .padding(2)
            .background(K.surface, in: Capsule())
            .overlay { Capsule().strokeBorder(K.line, lineWidth: 1) }
            .padding(.top, 4)
        }
        .padding(.top, 18)
    }

    private func segment(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(on ? K.bg : K.text2)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background {
                    if on { Capsule().fill(K.text) }
                }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("dyno.\(title)")
    }

    /// Drivetrain loss from crank to wheels. Typical chassis dyno figures.
    private func loss(_ car: Car) -> Double {
        guard atWheels else { return 1 }
        switch car.spec.drive {
        case .fwd: return 0.88
        case .rwd: return 0.85
        case .awd, .fourWD: return 0.80
        }
    }

    private func powerBlock(_ car: Car, result: BuildResult) -> some View {
        HStack(alignment: .top, spacing: 18) {
            bigNumber(value: result.hp * loss(car), stock: Double(car.spec.hp) * loss(car), unit: atWheels ? "WHP" : "HP")
            bigNumber(value: result.torque * loss(car), stock: Double(car.spec.torque) * loss(car), unit: atWheels ? "WTQ" : "LB-FT")
        }
    }

    private func bigNumber(value: Double, stock: Double, unit: String) -> some View {
        let gain = value - stock
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("\(Int(value.rounded()))")
                    .font(.kGauge(44, weight: .bold))
                    .foregroundStyle(K.text)
                    .contentTransition(.numericText(value: value))
                    .animation(.spring(response: 0.4), value: value)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                TechLabel(unit, color: K.text2)
            }
            Group {
                if gain >= 0.5 {
                    Text("+\(Int(gain.rounded())) over stock")
                        .foregroundStyle(K.volt)
                } else {
                    Text("Stock")
                        .foregroundStyle(K.text3)
                }
            }
            .font(.system(size: 13, weight: .medium))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func timesRow(_ car: Car, result: BuildResult) -> some View {
        HStack(spacing: 0) {
            timeCell("0–60", String(format: "%.1f", result.zeroToSixty), "s", change: result.zeroToSixty - car.spec.zeroToSixty)
            divider
            timeCell("1/4 mile", String(format: "%.1f", result.quarterMile), "s", change: result.quarterMile - result.stockQuarter)
            divider
            timeCell("Trap", "\(Int(result.trapSpeed.rounded()))", "mph", change: nil)
            divider
            timeCell("Weight", weightText(result.weight), "lb", change: nil)
        }
        .padding(.vertical, 18)
        .background {
            RoundedRectangle(cornerRadius: K.radius, style: .continuous)
                .fill(K.surface)
                .overlay {
                    RoundedRectangle(cornerRadius: K.radius, style: .continuous).strokeBorder(K.line, lineWidth: 1)
                }
        }
    }

    private func weightText(_ w: Double) -> String {
        Int(w.rounded()).formatted()
    }

    private var divider: some View {
        Rectangle().fill(K.line).frame(width: 1, height: 34)
    }

    private func timeCell(_ label: String, _ value: String, _ unit: String, change: Double?) -> some View {
        VStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.kGauge(17))
                    .foregroundStyle(change.map { $0 < -0.04 } == true ? K.volt : K.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(unit)
                    .font(.system(size: 10))
                    .foregroundStyle(K.text2)
            }
            TechLabel(label, size: 9.5)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: AI tailoring

    @ViewBuilder
    private func tailorRow(_ car: Car) -> some View {
        if app.project(for: car.id).modOverrides != nil {
            HStack(spacing: 7) {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(K.volt)
                Text("Gains and prices tailored to your \(car.model)")
                    .font(.system(size: 13))
                    .foregroundStyle(K.text2)
            }
        } else if car.spec.induction != .electric {
            Button {
                tailor(car)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Tailor to my \(car.model)")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(K.text)
                        Text(tailorFailed ? "Couldn't get that. Tap to try again." : "These are typical gains for a \(induction(car)) engine. AI can use what's known about yours.")
                            .font(.system(size: 12))
                            .foregroundStyle(K.text2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 10)
                    if tailoring {
                        ProgressView().tint(K.text2)
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(K.text3)
                    }
                }
                .padding(18)
                .background {
                    RoundedRectangle(cornerRadius: K.radius, style: .continuous)
                        .strokeBorder(K.line, lineWidth: 1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(tailoring)
        }
    }

    private func induction(_ car: Car) -> String {
        switch car.spec.induction {
        case .na: return "naturally aspirated"
        case .turbo: return "turbo"
        case .supercharged: return "supercharged"
        case .electric: return "electric"
        }
    }

    private func tailor(_ car: Car) {
        tailoring = true
        tailorFailed = false
        Task {
            let result = await CarIntel.tailorMods(car: car)
            tailoring = false
            if let result {
                app.updateProject(car.id) { $0.modOverrides = result }
            } else {
                tailorFailed = true
            }
        }
    }

    // MARK: Quick builds

    private func quickBuilds(_ car: Car, selected: Set<String>) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            TechLabel("Quick builds")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(["Stock", "Stage 1", "Stage 2", "Full send"], id: \.self) { name in
                        let ids = Set(ModCatalog.quickBuild(name, for: car.spec))
                        OptionPill(title: name, selected: selected == ids) {
                            UIImpactFeedbackGenerator(style: name == "Full send" ? .heavy : .medium).impactOccurred()
                            withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) {
                                app.updateProject(car.id) { $0.selectedMods = Array(ids) }
                            }
                        }
                        .accessibilityIdentifier("quick.\(name)")
                    }
                }
                .padding(.horizontal, K.gutter)
            }
            .padding(.horizontal, -K.gutter)
        }
    }

    // MARK: Requirements

    @ViewBuilder
    private func missingBanner(_ car: Car, selected: Set<String>) -> some View {
        let missing = BuildEngine.missingRequirements(selected: selected)
        if !missing.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 14))
                    .foregroundStyle(K.volt)
                Text("This build also needs: \(ListFormatter.localizedString(byJoining: missing.map { $0.name.lowercased() }))")
                    .font(.system(size: 13))
                    .foregroundStyle(K.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Button("Add") {
                    app.updateProject(car.id) { p in
                        for m in missing where !p.selectedMods.contains(m.id) {
                            p.selectedMods.append(m.id)
                        }
                    }
                }
                .buttonStyle(ChipButtonStyle(filled: true))
            }
            .padding(16)
            .background(K.surface, in: RoundedRectangle(cornerRadius: K.radius, style: .continuous))
            .padding(.top, 24)
        }
    }

    // MARK: List

    private func modList(_ car: Car, selected: Set<String>) -> some View {
        let mods = ModCatalog.available(for: car.spec)
        let over = overrides(car)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(ModSection.allCases) { section in
                let rows = mods.filter { $0.section == section }
                if !rows.isEmpty {
                    TechLabel(section.rawValue)
                        .padding(.top, 34)
                        .padding(.bottom, 8)
                    ForEach(rows) { mod in
                        ModRow(mod: mod, car: car, override: over[mod.id], isOn: selected.contains(mod.id)) {
                            toggle(mod, car: car)
                        }
                        Hairline()
                    }
                }
            }
        }
    }

    private func toggle(_ mod: PerfMod, car: Car) {
        UISelectionFeedbackGenerator().selectionChanged()
        app.updateProject(car.id) { p in
            if let i = p.selectedMods.firstIndex(of: mod.id) {
                p.selectedMods.remove(at: i)
            } else {
                p.selectedMods.removeAll { mod.excludes.contains($0) }
                p.selectedMods.append(mod.id)
            }
        }
    }

    private func footnote(_ result: BuildResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if result.emissionsFlag {
                Text("Some parts in this build may not pass smog in California and other strict states. Check before you buy.")
            }
            Text("Estimates for planning, not dyno results. Real numbers depend on fuel, climate, tune and the condition of the car. Prices are typical US parts plus shop labor.")
        }
        .font(.system(size: 12))
        .foregroundStyle(K.text3)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Build bar

    private func buildBar(_ car: Car, result: BuildResult, count: Int) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                TechLabel(count == 0 ? "Nothing added yet" : (count == 1 ? "1 mod" : "\(count) mods"))
                Text(count == 0 ? "$0" : Money.range(result.costLow, result.costHigh))
                    .font(.kGauge(19))
                    .foregroundStyle(K.text)
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.2), value: result.costLow)
            }
            Spacer()
            Button {
                app.openShops(.tuning)
            } label: {
                HStack(spacing: 5) {
                    Text("Find tuners")
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 11, weight: .semibold))
                }
                .padding(.horizontal, 18)
            }
            .buttonStyle(CompactVoltStyle())
            .disabled(count == 0)
        }
        .padding(.horizontal, K.gutter)
        .padding(.vertical, 14)
        .background(K.bg)
        .overlay(alignment: .top) { Hairline() }
    }
}

struct CompactVoltStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(isEnabled ? K.onVolt : K.text3)
            .frame(height: 42)
            .background {
                Capsule().fill(isEnabled ? AnyShapeStyle(K.voltFill) : AnyShapeStyle(K.surfaceHigh))
            }
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

struct ModRow: View {
    let mod: PerfMod
    let car: Car
    let override: ModOverride?
    let isOn: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(isOn ? K.volt : K.text3)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(mod.name)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(K.text)
                        Spacer(minLength: 4)
                        Text(gainLabel)
                            .font(.kGauge(14))
                            .foregroundStyle(hpGain >= 1 ? (isOn ? K.volt : K.text) : K.text2)
                    }
                    Text(override?.note ?? mod.note)
                        .font(.system(size: 13))
                        .foregroundStyle(K.text2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(costLabel)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(K.text3)
                        .monospacedDigit()
                }
            }
            .padding(.vertical, 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("mod.\(mod.id)")
    }

    private var hpGain: Double { BuildEngine.hpGain(mod, car: car, override: override) }

    private var gainLabel: String {
        if hpGain >= 1 { return "+\(Int(hpGain.rounded())) hp" }
        if mod.weightLb < 0 { return "\(Int(mod.weightLb)) lb" }
        if mod.launchGrip > 1.02 { return "Quicker" }
        return "Support"
    }

    private var costLabel: String {
        let c = BuildEngine.cost(mod, car: car, override: override)
        return "\(Money.range(c.lowerBound, c.upperBound)) with labor"
    }
}

// MARK: - Chart

/// A dyno sheet: stock curves dim, build curves bright, RPM along the bottom.
struct DynoChart: View, Animatable {
    var hp: Double
    var torque: Double
    let stockHP: Double
    let stockTorque: Double
    let spec: CarSpec

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(hp, torque) }
        set {
            hp = newValue.first
            torque = newValue.second
        }
    }

    var body: some View {
        Canvas { ctx, size in
            let left: CGFloat = 30, right: CGFloat = 6, top: CGFloat = 10, bottom: CGFloat = 22
            let plot = CGRect(x: left, y: top, width: size.width - left - right, height: size.height - top - bottom)
            let build = BuildEngine.curve(hp: hp, torque: torque, spec: spec)
            let stock = BuildEngine.curve(hp: stockHP, torque: stockTorque, spec: spec)
            let peak = max(hp, torque, stockHP, stockTorque)
            let maxY = niceCeil(peak * 1.08)
            let minX = build.first?.rpm ?? 1000
            let maxX = build.last?.rpm ?? 7000

            func point(_ rpm: Double, _ v: Double) -> CGPoint {
                CGPoint(x: plot.minX + CGFloat((rpm - minX) / (maxX - minX)) * plot.width,
                        y: plot.maxY - CGFloat(v / maxY) * plot.height)
            }

            // Grid
            let ySteps = 4
            for i in 0...ySteps {
                let v = maxY * Double(i) / Double(ySteps)
                let y = plot.maxY - CGFloat(Double(i) / Double(ySteps)) * plot.height
                var line = Path()
                line.move(to: CGPoint(x: plot.minX, y: y))
                line.addLine(to: CGPoint(x: plot.maxX, y: y))
                ctx.stroke(line, with: .color(Color.white.opacity(i == 0 ? 0.16 : 0.06)), lineWidth: 1)
                ctx.draw(Text("\(Int(v))").font(.system(size: 9, weight: .medium, design: .monospaced)).foregroundColor(K.text3),
                         at: CGPoint(x: plot.minX - 5, y: y), anchor: .trailing)
            }
            let stepRPM = spec.induction == .electric ? 4000.0 : 1000.0
            var r = (minX / stepRPM).rounded(.up) * stepRPM
            while r <= maxX {
                let x = point(r, 0).x
                var line = Path()
                line.move(to: CGPoint(x: x, y: plot.minY))
                line.addLine(to: CGPoint(x: x, y: plot.maxY))
                ctx.stroke(line, with: .color(Color.white.opacity(0.04)), lineWidth: 1)
                ctx.draw(Text("\(Int(r / 1000))k").font(.system(size: 9, weight: .medium, design: .monospaced)).foregroundColor(K.text3),
                         at: CGPoint(x: x, y: plot.maxY + 11), anchor: .center)
                r += stepRPM
            }

            func path(_ pts: [BuildEngine.DynoPoint], _ value: (BuildEngine.DynoPoint) -> Double) -> Path {
                var p = Path()
                for (i, q) in pts.enumerated() {
                    let c = point(q.rpm, value(q))
                    if i == 0 { p.move(to: c) } else { p.addLine(to: c) }
                }
                return p
            }

            // Stock, dashed and dim
            let dash = StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [3, 4])
            let changed = abs(hp - stockHP) > 0.5 || abs(torque - stockTorque) > 0.5
            if changed {
                ctx.stroke(path(stock, { $0.hp }), with: .color(K.text3), style: dash)
                ctx.stroke(path(stock, { $0.torque }), with: .color(K.text3), style: dash)
            }
            // Build
            ctx.stroke(path(build, { $0.torque }), with: .color(K.text), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            ctx.stroke(path(build, { $0.hp }), with: .color(K.volt), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))

            // Legend
            let hpLabel = Text("HP").font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundColor(K.volt)
            let tqLabel = Text("TQ").font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundColor(K.text)
            ctx.draw(hpLabel, at: CGPoint(x: plot.minX + 8, y: plot.minY + 6), anchor: .leading)
            ctx.draw(tqLabel, at: CGPoint(x: plot.minX + 30, y: plot.minY + 6), anchor: .leading)
        }
    }

    private func niceCeil(_ v: Double) -> Double {
        let step: Double = v > 1000 ? 200 : (v > 400 ? 100 : 50)
        return (v / step).rounded(.up) * step
    }
}
