import SwiftUI

@main
struct KittedApp: App {
    @StateObject private var app = AppModel()

    init() {
        // Keep the tab bar black on iOS versions before liquid glass.
        let bar = UITabBarAppearance()
        bar.configureWithOpaqueBackground()
        bar.backgroundColor = UIColor(red: 0.03, green: 0.035, blue: 0.043, alpha: 1)
        bar.shadowColor = UIColor(white: 1, alpha: 0.09)
        if #unavailable(iOS 26.0) {
            UITabBar.appearance().standardAppearance = bar
            UITabBar.appearance().scrollEdgeAppearance = bar
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .preferredColorScheme(.dark)
                .tint(K.volt)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        Group {
            #if DEBUG
            if let freeze = debugFreeze {
                RevealView(spec: debugCar.revealSpec, freezeAt: freeze) {}
            } else if ProcessInfo.processInfo.arguments.contains("-revealNow") {
                RevealView(spec: debugCar.revealSpec) {}
            } else {
                main
            }
            #else
            main
            #endif
        }
        .onAppear(perform: debugSetup)
    }

    @ViewBuilder
    private var main: some View {
        if app.cars.isEmpty {
            AddCarFlow(isFirstCar: true)
        } else {
            MainTabs()
        }
    }

    #if DEBUG
    private var debugFreeze: Double? {
        let args = ProcessInfo.processInfo.arguments
        return args.firstIndex(of: "-revealFreeze").flatMap { Double(args[$0 + 1]) }
    }

    private var debugCar: Car {
        let args = ProcessInfo.processInfo.arguments
        let want = args.firstIndex(of: "-car").map { args[$0 + 1] } ?? "M5"
        let entry = CarCatalog.search(want).first ?? CarCatalog.all[0]
        return entry.car(year: entry.years.upperBound)
    }
    #endif

    private func debugSetup() {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-seedCar"), app.cars.isEmpty {
            app.add(debugCar)
        }
        if let i = args.firstIndex(of: "-tab") {
            switch args[i + 1] {
            case "dyno": app.selectedTab = .dyno
            case "shops": app.selectedTab = .shops
            case "garage": app.selectedTab = .garage
            default: app.selectedTab = .studio
            }
        }
        if args.contains("-seedMods"), let car = app.currentCar {
            app.updateProject(car.id) { $0.selectedMods = ["intake", "tune1", "catback", "tires"] }
        }
        #endif
    }
}

struct MainTabs: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        TabView(selection: $app.selectedTab) {
            StudioView()
                .tabItem { Label("Studio", systemImage: "paintbrush.pointed") }
                .tag(AppTab.studio)
            DynoView()
                .tabItem { Label("Dyno", systemImage: "gauge.with.dots.needle.67percent") }
                .tag(AppTab.dyno)
            ShopsView()
                .tabItem { Label("Shops", systemImage: "mappin.and.ellipse") }
                .tag(AppTab.shops)
            GarageView()
                .tabItem { Label("Garage", systemImage: "car.side") }
                .tag(AppTab.garage)
        }
        .sheet(isPresented: $app.showPaywall) {
            PaywallView()
                .presentationBackground(K.bg)
        }
    }
}
