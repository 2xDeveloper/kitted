import StoreKit
import SwiftUI
import UIKit

// MARK: - Chat data

struct ChatMessage: Codable, Identifiable, Hashable {
    enum Role: String, Codable { case user, assistant }

    var id = UUID()
    var role: Role
    var text: String?
    /// The photo in this message, a filename in ImageStore.
    var image: String?
    /// For renders: the photo it was made from, so before and after can be compared.
    var before: String?
    var title: String?
    var estimate: CostEstimate?
    var shop: ShopCategory?
    var suggestions: [String] = []
    var locked = false
    var failed: String?
    /// This failure was running out of free renders. Optional so older saved garages still load.
    var needsPro: Bool?
    /// The instruction to resend when a render fails.
    var retry: RetryInfo?
    var createdAt = Date()
}

struct RetryInfo: Codable, Hashable {
    var instruction: String
    var title: String
    var scope: EditScope
    var sourceImage: String
}

/// All state saved for one car.
struct CarProject: Codable {
    var messages: [ChatMessage] = []
    /// Dyno selection.
    var selectedMods: [String] = []
    /// Numbers the AI tailored to this car.
    var modOverrides: [String: ModOverride]?
}

// MARK: - Image files

enum ImageStore {
    private static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Kitted/Images", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 14
        return c
    }()

    static func save(_ image: UIImage, quality: CGFloat = 0.93) -> String? {
        guard let data = image.jpegData(compressionQuality: quality) else { return nil }
        let name = UUID().uuidString + ".jpg"
        do {
            try data.write(to: folder.appendingPathComponent(name), options: .atomic)
            cache.setObject(image, forKey: name as NSString)
            return name
        } catch {
            return nil
        }
    }

    static func load(_ name: String) -> UIImage? {
        if let hit = cache.object(forKey: name as NSString) { return hit }
        guard let image = UIImage(contentsOfFile: folder.appendingPathComponent(name).path) else { return nil }
        cache.setObject(image, forKey: name as NSString)
        return image
    }

    static func delete(_ name: String) {
        cache.removeObject(forKey: name as NSString)
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
    }
}

// MARK: - App model

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var cars: [Car] = []
    @Published var currentCarID: UUID?
    @Published private(set) var projects: [UUID: CarProject] = [:]
    @Published var selectedTab: AppTab = .studio
    @Published var shopSearch: ShopCategory?

    /// The server's count of renders. Nil until it first answers.
    @Published var usage: Usage?
    /// Whether this Apple account has an active Pro plan. The server checks the same thing for itself.
    @Published private(set) var isPro = false
    @Published var showPaywall = false
    /// Set when a purchase or restore just unlocked Pro, so the Studio can finish the render that was waiting.
    @Published var proJustUnlocked = false

    private var storeUpdates: Task<Void, Never>?

    private let fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Kitted", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("garage.json")
    }()

    private struct Saved: Codable {
        var cars: [Car]
        var currentCarID: UUID?
        var projects: [UUID: CarProject]
    }

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-resetData") {
            try? FileManager.default.removeItem(at: fileURL)
            DeviceIdentity.reset()
            RenderQuality.current = .high
            MockGeminiProtocol.resetLog()
        }
        #endif
        load()
        startStore()
    }

    var currentCar: Car? {
        cars.first { $0.id == currentCarID } ?? cars.first
    }

    func project(for id: UUID) -> CarProject {
        projects[id] ?? CarProject()
    }

    func updateProject(_ id: UUID, _ change: (inout CarProject) -> Void) {
        var p = projects[id] ?? CarProject()
        change(&p)
        projects[id] = p
        save()
    }

    func add(_ car: Car) {
        cars.append(car)
        currentCarID = car.id
        save()
    }

    func select(_ id: UUID) {
        currentCarID = id
        save()
    }

    func update(_ car: Car) {
        guard let i = cars.firstIndex(where: { $0.id == car.id }) else { return }
        cars[i] = car
        save()
    }

    func remove(_ id: UUID) {
        if let p = projects[id] {
            for m in p.messages {
                if let f = m.image { ImageStore.delete(f) }
            }
        }
        projects[id] = nil
        cars.removeAll { $0.id == id }
        if currentCarID == id { currentCarID = cars.first?.id }
        save()
    }

    /// Empties the Studio for this car. The Dyno build stays.
    func clearRenders(_ id: UUID) {
        guard var p = projects[id] else { return }
        for m in p.messages {
            if let f = m.image { ImageStore.delete(f) }
        }
        p.messages = []
        projects[id] = p
        save()
    }

    func openShops(_ cat: ShopCategory?) {
        shopSearch = cat
        selectedTab = .shops
    }

    // MARK: Pro

    private func startStore() {
        // Also catches purchases made elsewhere, renewals, and refunds.
        storeUpdates = Task { [weak self] in
            for await update in Transaction.updates {
                if case .verified(let transaction) = update { await transaction.finish() }
                await self?.refreshPro()
            }
        }
        Task { await refreshPro() }
    }

    func refreshPro() async {
        isPro = await Subscription.proof() != nil
        await refreshUsage()
    }

    func refreshUsage() async {
        #if DEBUG
        if MockAI.enabled { return }
        #endif
        if let latest = try? await GeminiClient().usage() { usage = latest }
    }

    /// True when the renders are gone, so the photo doesn't get uploaded just to be refused.
    func outOfRenders() async -> Bool {
        guard usage?.left == 0 else { return false }
        await refreshPro() // It may have reset, or a subscription may have started or lapsed.
        return usage?.left == 0
    }

    /// Waits a moment because a sheet that's still closing would block this one from opening.
    func presentPaywall() {
        Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            showPaywall = true
        }
    }

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: fileURL), let s = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        cars = s.cars
        currentCarID = s.currentCarID ?? s.cars.first?.id
        projects = s.projects
    }

    private func save() {
        let s = Saved(cars: cars, currentCarID: currentCarID, projects: projects)
        guard let data = try? JSONEncoder().encode(s) else { return }
        let url = fileURL
        DispatchQueue.global(qos: .utility).async {
            try? data.write(to: url, options: .atomic)
        }
    }
}

enum AppTab: Hashable {
    case studio, dyno, shops, garage
}
