import CoreLocation
import MapKit
import SwiftUI

struct ShopResult: Identifiable, Equatable {
    let id = UUID()
    let item: MKMapItem
    let name: String
    let coordinate: CLLocationCoordinate2D
    let address: String
    let phone: String?
    var distanceMiles: Double?

    static func == (a: ShopResult, b: ShopResult) -> Bool { a.id == b.id }
}

/// Finds real shops with Apple Maps. No API key, no cost.
@MainActor
final class ShopSearch: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var results: [ShopResult] = []
    @Published var loading = false
    @Published var message: String?
    @Published var center: CLLocationCoordinate2D?
    @Published var needsPlace = false

    private let manager = CLLocationManager()
    private var pending: ShopCategory?
    private var userLocation: CLLocation?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func start(_ category: ShopCategory) {
        pending = category
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            needsPlace = true
            if let center { search(category, around: center) }
        default:
            if let loc = userLocation ?? manager.location {
                userLocation = loc
                center = loc.coordinate
                search(category, around: loc.coordinate)
            } else {
                loading = true
                manager.requestLocation()
                // GPS can take a while or never come back. Offer a typed place instead of an empty screen.
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 7_000_000_000)
                    guard let self, self.userLocation == nil, self.center == nil else { return }
                    self.loading = false
                    self.needsPlace = true
                }
            }
        }
    }

    /// Uses a typed city or ZIP in place of GPS.
    func useTyped(place: String, category: ShopCategory) {
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = place
        loading = true
        MKLocalSearch(request: req).start { [weak self] response, _ in
            guard let self else { return }
            Task { @MainActor in
                if let c = response?.mapItems.first?.placemark.coordinate {
                    self.center = c
                    self.search(category, around: c)
                } else {
                    self.loading = false
                    self.message = "Couldn't find that place."
                }
            }
        }
    }

    private var searchToken = 0

    private func search(_ category: ShopCategory, around c: CLLocationCoordinate2D) {
        loading = true
        message = nil
        searchToken += 1
        let token = searchToken
        let region = MKCoordinateRegion(center: c, latitudinalMeters: 40000, longitudinalMeters: 40000)
        let origin = CLLocation(latitude: c.latitude, longitude: c.longitude)
        Task { [weak self] in
            var seen = Set<String>()
            var merged: [ShopResult] = []
            var failed = 0
            for q in category.searchQueries {
                let req = MKLocalSearch.Request()
                req.naturalLanguageQuery = q
                req.region = region
                req.resultTypes = .pointOfInterest
                do {
                    let response = try await MKLocalSearch(request: req).start()
                    for item in response.mapItems {
                        let coord = item.placemark.coordinate
                        let key = "\((item.name ?? "").lowercased())|\(Int(coord.latitude * 2000))|\(Int(coord.longitude * 2000))"
                        guard seen.insert(key).inserted else { continue }
                        let meters = CLLocation(latitude: coord.latitude, longitude: coord.longitude).distance(from: origin)
                        merged.append(ShopResult(item: item, name: item.name ?? "Shop", coordinate: coord,
                                                 address: Self.shortAddress(item.placemark), phone: item.phoneNumber, distanceMiles: meters / 1609.34))
                    }
                } catch {
                    failed += 1
                }
            }
            guard let self, token == self.searchToken else { return }
            self.loading = false
            merged.sort { ($0.distanceMiles ?? 0) < ($1.distanceMiles ?? 0) }
            self.results = Array(merged.prefix(30))
            if merged.isEmpty {
                self.message = failed == category.searchQueries.count ? "Couldn't load shops. Check your connection." : "Nothing close by. Try another category."
            }
        }
    }

    private static func shortAddress(_ p: CLPlacemark) -> String {
        [p.subThoroughfare, p.thoroughfare].compactMap { $0 }.joined(separator: " ") + (p.locality.map { ", \($0)" } ?? "")
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            if let p = self.pending, self.manager.authorizationStatus != .notDetermined { self.start(p) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            guard let loc = locations.last else { return }
            self.userLocation = loc
            self.center = loc.coordinate
            self.needsPlace = false
            if let p = self.pending { self.search(p, around: loc.coordinate) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            // A typed place is only needed if GPS never comes through.
            if self.userLocation == nil { self.needsPlace = true }
            self.loading = false
        }
    }
}

struct ShopsView: View {
    @EnvironmentObject private var app: AppModel
    @StateObject private var search = ShopSearch()
    @State private var category: ShopCategory = .wrap
    @State private var camera: MapCameraPosition = .automatic
    @State private var selection: UUID?
    @State private var place = ""

    var body: some View {
        ZStack {
            K.bg.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                Text("Shops")
                    .font(.kDisplay(27))
                    .foregroundStyle(K.text)
                    .padding(.horizontal, K.gutter)
                    .padding(.top, 18)

                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(ShopCategory.allCases) { c in
                                OptionPill(title: c.rawValue, selected: c == category) {
                                    category = c
                                    search.start(c)
                                }
                                .id(c)
                            }
                        }
                        .padding(.horizontal, K.gutter)
                    }
                    .padding(.top, 20)
                    .onChange(of: app.shopSearch) { _, cat in
                        if let cat {
                            category = cat
                            proxy.scrollTo(cat, anchor: .center)
                            search.start(cat)
                            app.shopSearch = nil
                        }
                    }
                }

                map
                    .frame(height: 230)
                    .clipShape(RoundedRectangle(cornerRadius: K.radius, style: .continuous))
                    .padding(.horizontal, K.gutter)
                    .padding(.top, 22)

                if search.needsPlace {
                    placeField
                        .padding(.horizontal, K.gutter)
                        .padding(.top, 18)
                }

                list
            }
        }
        .onAppear {
            if let cat = app.shopSearch {
                category = cat
                app.shopSearch = nil
            }
            search.start(category)
        }
        .onChange(of: search.results) { _, results in
            guard !results.isEmpty else { return }
            let coords = results.map(\.coordinate)
            let lats = coords.map(\.latitude), lons = coords.map(\.longitude)
            let center = CLLocationCoordinate2D(latitude: (lats.min()! + lats.max()!) / 2, longitude: (lons.min()! + lons.max()!) / 2)
            let span = MKCoordinateSpan(latitudeDelta: max((lats.max()! - lats.min()!) * 1.35, 0.03), longitudeDelta: max((lons.max()! - lons.min()!) * 1.35, 0.03))
            withAnimation { camera = .region(MKCoordinateRegion(center: center, span: span)) }
        }
    }

    private var map: some View {
        Map(position: $camera, selection: $selection) {
            UserAnnotation()
            ForEach(search.results) { r in
                Marker(r.name, coordinate: r.coordinate)
                    .tint(K.volt)
                    .tag(r.id)
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .mapControlVisibility(.hidden)
    }

    private var placeField: some View {
        HStack(spacing: 8) {
            Image(systemName: "mappin")
                .foregroundStyle(K.text2)
            TextField("", text: $place, prompt: Text("Enter a city or ZIP").foregroundColor(K.text3))
                .font(.system(size: 15))
                .foregroundStyle(K.text)
                .tint(K.volt)
                .submitLabel(.search)
                .onSubmit {
                    if !place.isEmpty { search.useTyped(place: place, category: category) }
                }
        }
        .padding(.horizontal, 18)
        .frame(height: 50)
        .background(K.surface, in: Capsule())
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if search.loading && search.results.isEmpty {
                        HStack {
                            Spacer()
                            ProgressView().tint(K.text2)
                            Spacer()
                        }
                        .padding(.top, 30)
                    } else if let msg = search.message {
                        Text(msg)
                            .font(.system(size: 14))
                            .foregroundStyle(K.text2)
                            .padding(.top, 20)
                    } else if search.results.isEmpty && search.needsPlace {
                        Text("Location is off. Enter a city to see shops near it.")
                            .font(.system(size: 14))
                            .foregroundStyle(K.text2)
                            .padding(.top, 20)
                    }
                    ForEach(search.results) { r in
                        ShopRow(result: r, selected: r.id == selection)
                            .id(r.id)
                        Hairline()
                    }
                }
                .padding(.horizontal, K.gutter)
                .padding(.bottom, 16)
            }
            .padding(.top, 12)
            .onChange(of: selection) { _, id in
                if let id { withAnimation { proxy.scrollTo(id, anchor: .top) } }
            }
        }
    }
}

struct ShopRow: View {
    let result: ShopResult
    let selected: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(result.name)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(selected ? K.volt : K.text)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let d = result.distanceMiles {
                        Text(String(format: "%.1f mi", d))
                            .monospacedDigit()
                    }
                    if !result.address.isEmpty {
                        Text(result.address).lineLimit(1)
                    }
                }
                .font(.system(size: 13))
                .foregroundStyle(K.text2)
            }
            Spacer(minLength: 6)
            if let phone = result.phone, let url = URL(string: "tel:\(phone.filter { "+0123456789".contains($0) })") {
                Link(destination: url) {
                    Image(systemName: "phone")
                        .font(.system(size: 14, weight: .medium))
                }
                .buttonStyle(ChipButtonStyle())
                .accessibilityLabel("Call \(result.name)")
            }
            Button {
                result.item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
            } label: {
                Image(systemName: "arrow.triangle.turn.up.right.diamond")
                    .font(.system(size: 14, weight: .medium))
            }
            .buttonStyle(ChipButtonStyle())
            .accessibilityLabel("Directions to \(result.name)")
        }
        .padding(.vertical, 18)
    }
}
