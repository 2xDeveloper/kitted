import SwiftUI

struct GarageView: View {
    @EnvironmentObject private var app: AppModel
    @State private var showSettings = false
    @State private var showAddCar = false
    @State private var showEdit = false
    @State private var replay = false
    @State private var viewer: ViewerItem?

    private var car: Car? { app.currentCar }

    var body: some View {
        ZStack {
            K.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let car {
                        topBar
                        hero(car)
                        specs(car)
                        builds(car)
                        cars
                    }
                }
                .padding(.bottom, 40)
            }
            .statusBarBackdrop()
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .presentationBackground(K.bg)
        }
        .fullScreenCover(isPresented: $showAddCar) {
            AddCarFlow(isFirstCar: false) { showAddCar = false }
                .environmentObject(app)
        }
        .sheet(isPresented: $showEdit) {
            if let car {
                EditSpecsView(car: car)
                    .presentationBackground(K.bg)
            }
        }
        .fullScreenCover(isPresented: $replay) {
            if let car {
                RevealView(spec: car.revealSpec, ctaTitle: "Back to the garage") { replay = false }
            }
        }
        .fullScreenCover(item: $viewer) { CompareViewer(item: $0) }
    }

    private var topBar: some View {
        HStack {
            Text("Garage")
                .font(.kDisplay(27))
                .foregroundStyle(K.text)
            Spacer()
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(K.text)
                    .frame(width: 38, height: 38)
                    .background(K.surface, in: Circle())
                    .overlay { Circle().strokeBorder(K.line, lineWidth: 1) }
            }
            .accessibilityLabel("Settings")
            .accessibilityIdentifier("garage.settings")
        }
        .padding(.horizontal, K.gutter)
        .padding(.top, 18)
    }

    private func hero(_ car: Car) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            CarViewport(style: car.spec.body, interactive: true, showGrid: true,
                        paused: app.selectedTab != .garage || replay || showAddCar || showSettings || showEdit || viewer != nil)
                .frame(height: 290)
                .clipShape(RoundedRectangle(cornerRadius: K.radius, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    Button {
                        replay = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "play.fill").font(.system(size: 10))
                            Text("Replay")
                        }
                    }
                    .buttonStyle(ChipButtonStyle())
                    .padding(14)
                    .accessibilityIdentifier("garage.replay")
                }
                .padding(.horizontal, K.gutter)
                .padding(.top, 22)

            VStack(alignment: .leading, spacing: 7) {
                Text(car.make.uppercased())
                    .font(.kLabel(11))
                    .tracking(2.5)
                    .foregroundStyle(K.text2)
                Text(car.shortName)
                    .font(.kBadge(25))
                    .foregroundStyle(K.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .transformEffect(CGAffineTransform(a: 1, b: 0, c: -0.14, d: 1, tx: 4, ty: 0))
                Text(verbatim: "\(car.year) · \(car.spec.engine) · \(car.spec.drive.rawValue)")
                    .font(.system(size: 13))
                    .foregroundStyle(K.text2)
                    .lineLimit(1)
            }
            .padding(.horizontal, K.gutter)
            .padding(.top, 26)
        }
    }

    private func specs(_ car: Car) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            let result = BuildEngine.compute(car: car, selected: Set(app.project(for: car.id).selectedMods), overrides: app.project(for: car.id).modOverrides ?? [:])
            let modded = !app.project(for: car.id).selectedMods.isEmpty
            HStack(spacing: 0) {
                stat("HP", "\(Int(result.hp.rounded()))")
                stat("LB-FT", "\(Int(result.torque.rounded()))")
                stat("0–60", String(format: "%.1f", result.zeroToSixty))
                stat("LB", Int(result.weight.rounded()).formatted())
            }
            HStack {
                TechLabel(modded ? "With your Dyno build" : specNote(car))
                Spacer()
                Button("Edit numbers") { showEdit = true }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(K.text2)
            }
        }
        .padding(.horizontal, K.gutter)
        .padding(.top, 30)
    }

    private func specNote(_ car: Car) -> String {
        switch car.source {
        case .catalog: return "Stock"
        case .ai: return "Stock, AI estimate"
        case .estimate: return "Rough estimate"
        case .owner: return "Your numbers"
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(value)
                .font(.kGauge(21))
                .foregroundStyle(K.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            TechLabel(label)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func builds(_ car: Car) -> some View {
        let renders = app.project(for: car.id).messages.filter { $0.before != nil && $0.image != nil }
        if !renders.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                TechLabel("Builds")
                let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(renders.reversed()) { m in
                        Button {
                            viewer = ViewerItem(after: m.image!, before: m.before, title: m.title ?? "Build", locked: m.locked)
                        } label: {
                            ZStack(alignment: .bottomLeading) {
                                if let img = ImageStore.load(m.image!) {
                                    Image(uiImage: img)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(height: 130)
                                        .frame(maxWidth: .infinity)
                                        .clipped()
                                }
                                LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .center, endPoint: .bottom)
                                Text(m.title ?? "Build")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(K.text)
                                    .lineLimit(1)
                                    .padding(12)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: K.radiusSmall, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, K.gutter)
            .padding(.top, 42)
        }
    }

    private var cars: some View {
        VStack(alignment: .leading, spacing: 4) {
            TechLabel("Your cars")
                .padding(.bottom, 8)
            ForEach(app.cars) { c in
                HStack(spacing: 10) {
                    Button {
                        app.select(c.id)
                    } label: {
                        HStack {
                            Image(systemName: c.id == car?.id ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 20))
                                .foregroundStyle(c.id == car?.id ? K.volt : K.text3)
                            Text(c.fullName)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(K.text)
                                .lineLimit(1)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Menu {
                        Button {
                            app.clearRenders(c.id)
                        } label: {
                            Label("Clear chat and renders", systemImage: "eraser")
                        }
                        Button(role: .destructive) {
                            app.remove(c.id)
                        } label: {
                            Label("Remove from garage", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .foregroundStyle(K.text2)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("More for \(c.fullName)")
                }
                .padding(.vertical, 12)
                Hairline()
            }
            Button {
                showAddCar = true
            } label: {
                Label("Add a car", systemImage: "plus")
            }
            .buttonStyle(SecondaryButtonStyle())
            .padding(.top, 24)
            .accessibilityIdentifier("garage.addcar")
        }
        .padding(.horizontal, K.gutter)
        .padding(.top, 42)
    }
}

// MARK: - Edit numbers

/// Most owners' cars aren't stock anymore. Let them say so.
struct EditSpecsView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var car: Car
    @State private var hp = ""
    @State private var tq = ""
    @State private var zero = ""
    @State private var weight = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Edit numbers")
                    .font(.kDisplay(22))
                    .foregroundStyle(K.text)
                Spacer()
                Button("Save", action: save)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(K.volt)
            }
            .padding(.top, 22)
            Text("Dyno gains build on these. Change them if your car isn't stock or we got it wrong.")
                .font(.system(size: 14))
                .foregroundStyle(K.text2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)

            VStack(spacing: 0) {
                numberRow("Power", "hp", $hp)
                Hairline()
                numberRow("Torque", "lb-ft", $tq)
                Hairline()
                numberRow("0–60", "s", $zero)
                Hairline()
                numberRow("Weight", "lb", $weight)
            }
            .padding(.top, 14)

            TechLabel("Body").padding(.top, 24).padding(.bottom, 10)
            FlowLayout(spacing: 8) {
                ForEach(BodyStyle.allCases) { b in
                    OptionPill(title: b.label, selected: car.spec.body == b) { car.spec.body = b }
                }
            }
            TechLabel("Induction").padding(.top, 22).padding(.bottom, 10)
            FlowLayout(spacing: 8) {
                ForEach(Induction.allCases) { i in
                    OptionPill(title: i.label, selected: car.spec.induction == i) { car.spec.induction = i }
                }
            }
            TechLabel("Drivetrain").padding(.top, 22).padding(.bottom, 10)
            FlowLayout(spacing: 8) {
                ForEach(Drivetrain.allCases) { d in
                    OptionPill(title: d.rawValue, selected: car.spec.drive == d) { car.spec.drive = d }
                }
            }
            Spacer()
        }
        .padding(.horizontal, K.gutter)
        .onAppear {
            hp = "\(car.spec.hp)"
            tq = "\(car.spec.torque)"
            zero = String(format: "%.1f", car.spec.zeroToSixty)
            weight = "\(car.spec.weight)"
        }
    }

    private func numberRow(_ label: String, _ unit: String, _ text: Binding<String>) -> some View {
        HStack {
            Text(label).font(.system(size: 15)).foregroundStyle(K.text2)
            Spacer()
            TextField("", text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .font(.system(size: 16, weight: .medium).monospacedDigit())
                .foregroundStyle(K.text)
                .tint(K.volt)
                .frame(width: 90)
            Text(unit).font(.system(size: 13)).foregroundStyle(K.text3).frame(width: 36, alignment: .leading)
        }
        .padding(.vertical, 11)
    }

    private func save() {
        if let v = Int(hp), v > 0 { car.spec.hp = v }
        if let v = Int(tq), v > 0 { car.spec.torque = v }
        if let v = Double(zero), v > 0 { car.spec.zeroToSixty = v }
        if let v = Int(weight), v > 0 { car.spec.weight = v }
        car.source = .owner
        app.update(car)
        dismiss()
    }
}
