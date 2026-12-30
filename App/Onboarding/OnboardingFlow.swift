import SwiftUI

/// First run and "add another car": pick the car, see it come to life.
struct AddCarFlow: View {
    @EnvironmentObject private var app: AppModel
    var isFirstCar: Bool
    var onClose: (() -> Void)? = nil

    private enum Step: Equatable {
        case welcome
        case search
        case confirm(CatalogCar)
        case custom(String)
        case reveal(Car)
    }

    @State private var step: Step

    init(isFirstCar: Bool, onClose: (() -> Void)? = nil) {
        self.isFirstCar = isFirstCar
        self.onClose = onClose
        _step = State(initialValue: isFirstCar ? .welcome : .search)
    }

    var body: some View {
        ZStack {
            K.bg.ignoresSafeArea()
            switch step {
            case .welcome:
                WelcomeView {
                    withAnimation(.easeInOut(duration: 0.25)) { step = .search }
                }
                .transition(.opacity)
            case .search:
                CarSearchView(canClose: onClose != nil, onClose: { onClose?() }, onPick: { c in
                    withAnimation(.easeInOut(duration: 0.22)) { step = .confirm(c) }
                }, onCustom: { typed in
                    withAnimation(.easeInOut(duration: 0.22)) { step = .custom(typed) }
                })
                .transition(.opacity)
            case .confirm(let c):
                ConfirmCarView(entry: c, onBack: {
                    withAnimation(.easeInOut(duration: 0.22)) { step = .search }
                }, onScan: { car in
                    start(car)
                })
                .transition(.opacity)
            case .custom(let typed):
                CustomCarView(typed: typed, onBack: {
                    withAnimation(.easeInOut(duration: 0.22)) { step = .search }
                }, onScan: { car in
                    start(car)
                })
                .transition(.opacity)
            case .reveal(let car):
                RevealView(spec: car.revealSpec, ctaTitle: isFirstCar ? "Enter the garage" : "Back to the garage") {
                    app.add(car)
                    onClose?()
                }
                .transition(.opacity)
            }
        }
        .preferredColorScheme(.dark)
    }

    private func start(_ car: Car) {
        withAnimation(.easeIn(duration: 0.3)) { step = .reveal(car) }
    }
}

// MARK: - Welcome

struct WelcomeView: View {
    let onStart: () -> Void

    var body: some View {
        ZStack {
            CarViewport(style: .coupe, interactive: false, showGrid: true)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                KittedWordmark(size: 22)
                    .padding(.top, 14)
                Spacer()
                Text("Build it before\nyou buy it.")
                    .font(.kDisplay(33, weight: .heavy))
                    .foregroundStyle(K.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Any paint, wheels, stance or aero on your own photo, with real numbers on power and cost.")
                    .font(.system(size: 16))
                    .foregroundStyle(K.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 16)
                Button("Add your car", action: onStart)
                    .buttonStyle(PrimaryButtonStyle())
                    .padding(.top, 36)
                    .padding(.bottom, 20)
                    .accessibilityIdentifier("welcome.start")
            }
            .padding(.horizontal, K.gutter)
        }
    }
}

struct KittedWordmark: View {
    var size: CGFloat = 20

    var body: some View {
        Text("KITTED")
            .font(.kBadge(size))
            .foregroundStyle(K.text)
            .tracking(0.5)
            .transformEffect(CGAffineTransform(a: 1, b: 0, c: -0.18, d: 1, tx: size * 0.2, ty: 0))
            .accessibilityLabel("Kitted")
    }
}

// MARK: - Search

struct CarSearchView: View {
    let canClose: Bool
    let onClose: () -> Void
    let onPick: (CatalogCar) -> Void
    let onCustom: (String) -> Void

    @State private var query = ""
    @FocusState private var focused: Bool

    private var results: [CatalogCar] { CarCatalog.search(query) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("What are you driving?")
                    .font(.kDisplay(25, weight: .bold))
                    .foregroundStyle(K.text)
                Spacer()
                if canClose {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(K.text2)
                            .frame(width: 34, height: 34)
                            .background(K.surfaceHigh, in: Circle())
                    }
                    .accessibilityLabel("Close")
                }
            }
            .padding(.top, 22)

            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(K.text2)
                TextField("", text: $query, prompt: Text("M5, Supra, F-150, Hellcat").foregroundColor(K.text3))
                    .font(.system(size: 17))
                    .foregroundStyle(K.text)
                    .tint(K.volt)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.words)
                    .focused($focused)
                    .submitLabel(.search)
                    .accessibilityIdentifier("search.field")
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(K.text3)
                    }
                    .accessibilityLabel("Clear")
                }
            }
            .padding(.horizontal, 18)
            .frame(height: 54)
            .background(K.surface, in: Capsule())
            .overlay {
                Capsule().strokeBorder(focused ? K.lineStrong : K.line, lineWidth: 1)
            }
            .padding(.top, 24)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    TechLabel(query.isEmpty ? "Popular builds" : "Results")
                        .padding(.top, 30)
                        .padding(.bottom, 10)
                    ForEach(results) { c in
                        Button {
                            focused = false
                            onPick(c)
                        } label: {
                            row(c)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("search.result.\(c.model)")
                        Hairline()
                    }
                    if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                        Button {
                            focused = false
                            onCustom(query.trimmingCharacters(in: .whitespaces))
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Not listed? Add “\(query.trimmingCharacters(in: .whitespaces))”")
                                        .font(.system(size: 16, weight: .medium))
                                        .foregroundStyle(K.text)
                                    Text("We'll start from an estimate. You can correct the numbers.")
                                        .font(.system(size: 13))
                                        .foregroundStyle(K.text2)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(K.text3)
                            }
                            .padding(.vertical, 18)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("search.custom")
                    }
                }
                .padding(.bottom, 20)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .padding(.horizontal, K.gutter)
    }

    private func row(_ c: CatalogCar) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(c.make)
                    .font(.system(size: 12))
                    .foregroundStyle(K.text2)
                Text([c.model, c.trim].compactMap { $0 }.joined(separator: " "))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(K.text)
                Text(verbatim: "\(c.years.lowerBound)–\(c.years.upperBound) · \(c.spec.engine)")
                    .font(.system(size: 12))
                    .foregroundStyle(K.text3)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                Text("\(c.spec.hp)")
                    .font(.kGauge(17))
                    .foregroundStyle(K.text)
                TechLabel("HP")
            }
        }
        .padding(.vertical, 17)
        .contentShape(Rectangle())
    }
}

// MARK: - Confirm

struct ConfirmCarView: View {
    let entry: CatalogCar
    let onBack: () -> Void
    let onScan: (Car) -> Void

    @State private var year: Int

    init(entry: CatalogCar, onBack: @escaping () -> Void, onScan: @escaping (Car) -> Void) {
        self.entry = entry
        self.onBack = onBack
        self.onScan = onScan
        _year = State(initialValue: entry.years.upperBound)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BackButton(action: onBack)
                .padding(.top, 8)
            Text(entry.make.uppercased())
                .font(.kLabel(12))
                .tracking(3)
                .foregroundStyle(K.text2)
                .padding(.top, 30)
            Text([entry.model, entry.trim].compactMap { $0 }.joined(separator: " "))
                .font(.kBadge(32))
                .foregroundStyle(K.text)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
                .transformEffect(CGAffineTransform(a: 1, b: 0, c: -0.14, d: 1, tx: 5, ty: 0))
                .padding(.top, 8)

            TechLabel("Model year")
                .padding(.top, 38)
                .padding(.bottom, 14)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(entry.years.reversed()), id: \.self) { y in
                            OptionPill(title: String(y), selected: y == year) { year = y }
                                .id(y)
                        }
                    }
                    .padding(.horizontal, K.gutter)
                }
                .padding(.horizontal, -K.gutter)
            }

            TechLabel("Stock numbers")
                .padding(.top, 38)
                .padding(.bottom, 10)
            SpecSheet(spec: entry.spec)

            Spacer()

            Button("Scan my car") {
                onScan(entry.car(year: year))
            }
            .buttonStyle(PrimaryButtonStyle())
            .padding(.bottom, 20)
            .accessibilityIdentifier("confirm.scan")
        }
        .padding(.horizontal, K.gutter)
    }
}

struct BackButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(K.text)
                .frame(width: 40, height: 40)
                .background(K.surface, in: Circle())
                .overlay { Circle().strokeBorder(K.line, lineWidth: 1) }
        }
        .accessibilityLabel("Back")
    }
}

/// The factory sheet: two columns of plain facts.
struct SpecSheet: View {
    let spec: CarSpec

    var body: some View {
        VStack(spacing: 0) {
            line("Engine", spec.engine)
            Hairline()
            line("Power", "\(spec.hp) hp")
            Hairline()
            line("Torque", "\(spec.torque) lb-ft")
            Hairline()
            line("0–60 mph", String(format: "%.1f s", spec.zeroToSixty))
            Hairline()
            line("Curb weight", "\(spec.weight.formatted()) lb")
            Hairline()
            line("Drivetrain", spec.drive.rawValue)
        }
    }

    private func line(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 15))
                .foregroundStyle(K.text2)
            Spacer()
            Text(value)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(K.text)
                .monospacedDigit()
        }
        .padding(.vertical, 14)
    }
}

// MARK: - Not in the list

struct CustomCarView: View {
    let typed: String
    let onBack: () -> Void
    let onScan: (Car) -> Void

    @State private var year: Int
    @State private var make: String
    @State private var model: String
    @State private var body_: BodyStyle = .coupe
    @State private var induction: Induction = .na
    @State private var working = false

    init(typed: String, onBack: @escaping () -> Void, onScan: @escaping (Car) -> Void) {
        self.typed = typed
        self.onBack = onBack
        self.onScan = onScan
        var words = typed.split(separator: " ").map(String.init)
        var y = Calendar.current.component(.year, from: Date())
        if let first = words.first, let n = Int(first), (1950...2030).contains(n) {
            y = n
            words.removeFirst()
        }
        _year = State(initialValue: y)
        _make = State(initialValue: words.first ?? "")
        _model = State(initialValue: words.dropFirst().joined(separator: " "))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                BackButton(action: onBack)
                    .padding(.top, 8)
                Text("Tell us about it")
                    .font(.kDisplay(25))
                    .foregroundStyle(K.text)
                    .padding(.top, 28)

                VStack(spacing: 0) {
                    field("Make", $make)
                    Hairline()
                    field("Model", $model)
                    Hairline()
                    HStack {
                        Text("Year").font(.system(size: 15)).foregroundStyle(K.text2).frame(width: 64, alignment: .leading)
                        Stepper(value: $year, in: 1950...2030) {
                            Text(verbatim: "\(year)").font(.system(size: 16, weight: .medium)).foregroundStyle(K.text).monospacedDigit()
                        }
                    }
                    .padding(.vertical, 12)
                }
                .padding(.top, 22)

                TechLabel("Body").padding(.top, 36).padding(.bottom, 14)
                FlowLayout(spacing: 10) {
                    ForEach(BodyStyle.allCases) { b in
                        OptionPill(title: b.label, selected: b == body_) { body_ = b }
                    }
                }

                TechLabel("Induction").padding(.top, 36).padding(.bottom, 14)
                FlowLayout(spacing: 10) {
                    ForEach(Induction.allCases) { i in
                        OptionPill(title: i.label, selected: i == induction) { induction = i }
                    }
                }

                Button {
                    go()
                } label: {
                    if working {
                        ProgressView().tint(K.onVolt)
                    } else {
                        Text("Scan my car")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(make.isEmpty || working)
                .padding(.top, 42)
                .padding(.bottom, 20)
                .accessibilityIdentifier("custom.scan")
            }
            .padding(.horizontal, K.gutter)
        }
    }

    private func field(_ label: String, _ text: Binding<String>) -> some View {
        HStack {
            Text(label).font(.system(size: 15)).foregroundStyle(K.text2).frame(width: 64, alignment: .leading)
            TextField("", text: text)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(K.text)
                .tint(K.volt)
                .autocorrectionDisabled()
        }
        .padding(.vertical, 16)
    }

    private func go() {
        working = true
        Task {
            // Ask the AI for real numbers. If it can't answer, start from an estimate.
            if var found = await CarIntel.lookup(year: year, make: make, model: model) {
                found.spec.body = found.source == .ai ? found.spec.body : body_
                working = false
                onScan(found)
                return
            }
            working = false
            onScan(CarCatalog.estimate(year: year, make: make, model: model, body: body_, induction: induction))
        }
    }
}
