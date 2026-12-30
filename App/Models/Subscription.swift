import StoreKit

/// The Kitted Pro plans. The product IDs must match App Store Connect and server/wrangler.toml exactly.
enum ProPlan: String, CaseIterable, Identifiable {
    case yearly, weekly

    var id: String { rawValue }
    var productID: String { "com.example.kitted.pro.\(rawValue)" }
}

enum Subscription {
    static func products() async -> [Product] {
        (try? await Product.products(for: ProPlan.allCases.map(\.productID))) ?? []
    }

    /// Apple's signed record of the active Pro plan. The server checks it against Apple's certificates,
    /// so the server decides who is Pro, not the app.
    static func proof() async -> String? {
        var best: (expires: Date, jws: String)?
        for await entitlement in Transaction.currentEntitlements {
            guard case .verified(let transaction) = entitlement,
                  ProPlan.allCases.contains(where: { $0.productID == transaction.productID }),
                  transaction.revocationDate == nil, !transaction.isUpgraded else { continue }
            let expires = transaction.expirationDate ?? .distantPast
            if best == nil || expires > best!.expires {
                best = (expires, entitlement.jwsRepresentation)
            }
        }
        return best?.jws
    }
}
