import StoreKit
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var showPaywall = false
    @State private var showManage = false
    @State private var quality = RenderQuality.current
    @AppStorage("revealSound") private var revealSound = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Settings")
                        .font(.kDisplay(24))
                        .foregroundStyle(K.text)
                    Spacer()
                    Button("Done") { dismiss() }
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(K.text)
                        .accessibilityIdentifier("settings.done")
                }
                .padding(.top, 28)

                section("Renders")
                row(title: "Left", value: rendersLeft, valueColor: K.text2, chevron: false)
                Hairline()
                VStack(alignment: .leading, spacing: 14) {
                    Text("Resolution")
                        .font(.system(size: 16))
                        .foregroundStyle(K.text)
                    HStack(spacing: 8) {
                        ForEach(RenderQuality.allCases) { q in
                            OptionPill(title: q.rawValue, selected: q == (app.isPro ? quality : shownQuality)) {
                                if q == .ultra && !app.isPro {
                                    showPaywall = true
                                } else {
                                    quality = q
                                    RenderQuality.current = q
                                }
                            }
                            .accessibilityIdentifier("settings.quality.\(q.rawValue)")
                        }
                    }
                    Text(app.isPro ? "4K uses 2 renders." : "4K comes with Pro.")
                        .font(.system(size: 13))
                        .foregroundStyle(K.text2)
                }
                .padding(.vertical, 18)

                section("Kitted Pro")
                if app.isPro {
                    Button {
                        showManage = true
                    } label: {
                        row(title: "Manage subscription", value: "Active", valueColor: K.volt, chevron: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings.manage")
                } else {
                    Button {
                        showPaywall = true
                    } label: {
                        row(title: "See plans", value: "Free plan", valueColor: K.text2, chevron: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings.paywall")
                }

                section("Experience")
                Toggle(isOn: $revealSound) {
                    Text("Sound on car reveal")
                        .font(.system(size: 16))
                        .foregroundStyle(K.text)
                }
                .tint(K.voltDeep)
                .padding(.vertical, 8)

                section("Your data")
                Text("Your garage and renders stay on this iPhone. When you render, the photo goes through Kitted's server to Google's Gemini API to be edited. Our server doesn't keep your photos or what you type. It keeps a random device ID and how many renders you've used. Shop search uses Apple Maps.")
                    .font(.system(size: 13))
                    .foregroundStyle(K.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 6)

                Text(versionLine)
                    .font(.kLabel(10.5))
                    .foregroundStyle(K.text3)
                    .padding(.top, 30)
                    .padding(.bottom, 20)
            }
            .padding(.horizontal, K.gutter)
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView()
                .presentationBackground(K.bg)
        }
        .manageSubscriptionsSheet(isPresented: $showManage)
        .task { await app.refreshPro() }
    }

    /// What the picker shows on the free plan, where a saved 4K choice doesn't apply.
    private var shownQuality: RenderQuality { quality == .ultra ? .high : quality }

    private var rendersLeft: String {
        guard let usage = app.usage else { return "–" }
        return usage.isPro ? "\(usage.left) of \(usage.limit) this month" : "\(usage.left) of \(usage.limit) free"
    }

    private var versionLine: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "KITTED \(v) (\(b))"
    }

    private func section(_ title: String) -> some View {
        TechLabel(title)
            .padding(.top, 38)
            .padding(.bottom, 8)
    }

    private func row(title: String, value: String, valueColor: Color, chevron: Bool) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 16))
                .foregroundStyle(K.text)
            Spacer()
            Text(value)
                .font(.system(size: 15))
                .foregroundStyle(valueColor)
                .monospacedDigit()
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(K.text3)
            }
        }
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }
}

// MARK: - Paywall

/// Kitted Pro. Prices come from the App Store. Pro only turns on through a real StoreKit transaction.
struct PaywallView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var products: [Product] = []
    @State private var loaded = false
    @State private var plan = ProPlan.yearly
    @State private var busy = false
    @State private var message: String?

    private let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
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
            .padding(.top, 18)

            KittedWordmark(size: 26)
            Text("Pro")
                .font(.kBadge(44))
                .foregroundStyle(K.volt)
                .transformEffect(CGAffineTransform(a: 1, b: 0, c: -0.18, d: 1, tx: 8, ty: 0))
                .padding(.top, 2)

            if let usage = app.usage, !usage.isPro, usage.left == 0 {
                Text(usage.limitMessage)
                    .font(.system(size: 15))
                    .foregroundStyle(K.text2)
                    .padding(.top, 10)
                    .accessibilityIdentifier("paywall.reason")
            }

            VStack(alignment: .leading, spacing: 15) {
                feature("100 photoreal renders every month")
                feature("Up to 4K exports")
                feature("Unlimited cars and Dyno builds")
                feature("Numbers tailored to your exact car")
            }
            .padding(.top, 26)

            Spacer()

            VStack(spacing: 10) {
                planCard(.yearly, title: "Yearly", tag: "Best value")
                planCard(.weekly, title: "Weekly", tag: nil)
            }

            Button {
                buy()
            } label: {
                if busy {
                    ProgressView().tint(K.onVolt)
                } else {
                    Text(products.isEmpty ? (loaded ? "Plans unavailable" : "Loading plans") : "Continue")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(products.isEmpty || busy)
            .padding(.top, 16)
            .accessibilityIdentifier("paywall.continue")

            Text(message ?? footer)
                .font(.system(size: 12))
                .foregroundStyle(K.text3)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
                .padding(.top, 10)
                .accessibilityIdentifier("paywall.message")

            HStack(spacing: 18) {
                Button("Restore purchases") { restore() }
                    .disabled(busy)
                    .accessibilityIdentifier("paywall.restore")
                Link("Terms", destination: termsURL)
                if let privacy = GeminiClient.privacyPolicyURL {
                    Link("Privacy", destination: privacy)
                }
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(K.text2)
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
            .padding(.bottom, 10)
        }
        .padding(.horizontal, K.gutter)
        .task {
            products = await Subscription.products()
            loaded = true
        }
    }

    private var footer: String {
        if products.isEmpty { return loaded ? "Couldn't reach the App Store. Check your connection and open this again." : " " }
        return "Renews automatically until you cancel, anytime, in Settings."
    }

    private func product(_ plan: ProPlan) -> Product? {
        products.first { $0.id == plan.productID }
    }

    private func price(_ plan: ProPlan) -> String {
        guard let p = product(plan) else { return "–" }
        return "\(p.displayPrice) / \(plan == .yearly ? "year" : "week")"
    }

    private func detail(_ plan: ProPlan) -> String {
        guard plan == .yearly, let p = product(.yearly) else { return "Cancel anytime" }
        return "Works out to \((p.price / 52).formatted(p.priceFormatStyle)) a week"
    }

    private func feature(_ text: String) -> some View {
        HStack(spacing: 11) {
            Image(systemName: "checkmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(K.volt)
            Text(text)
                .font(.system(size: 16))
                .foregroundStyle(K.text)
        }
    }

    private func planCard(_ card: ProPlan, title: String, tag: String?) -> some View {
        Button {
            plan = card
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(K.text)
                        if let tag {
                            Text(tag.uppercased())
                                .font(.kLabel(9))
                                .tracking(0.6)
                                .foregroundStyle(K.onVolt)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(K.volt, in: Capsule())
                        }
                    }
                    Text(detail(card))
                        .font(.system(size: 13))
                        .foregroundStyle(K.text2)
                }
                Spacer()
                Text(price(card))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(K.text)
                    .monospacedDigit()
            }
            .padding(15)
            .background {
                RoundedRectangle(cornerRadius: K.radius, style: .continuous)
                    .fill(K.surface)
                    .overlay {
                        RoundedRectangle(cornerRadius: K.radius, style: .continuous)
                            .strokeBorder(plan == card ? K.volt : K.line, lineWidth: plan == card ? 1.5 : 1)
                    }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("paywall.plan.\(card.rawValue)")
    }

    private func buy() {
        guard let product = product(plan) else { return }
        busy = true
        message = nil
        Task {
            defer { busy = false }
            do {
                switch try await product.purchase() {
                case .success(let result):
                    guard case .verified(let transaction) = result else {
                        message = "Apple couldn't confirm that purchase. Try Restore purchases."
                        return
                    }
                    await transaction.finish()
                    await unlocked()
                case .pending:
                    message = "Waiting for approval. Pro turns on as soon as it's approved."
                case .userCancelled:
                    break
                @unknown default:
                    break
                }
            } catch {
                message = "That didn't go through. You weren't charged."
            }
        }
    }

    private func restore() {
        busy = true
        message = nil
        Task {
            defer { busy = false }
            do {
                try await AppStore.sync()
            } catch {
                message = "Couldn't reach the App Store. Try again."
                return
            }
            await app.refreshPro()
            if app.isPro {
                await unlocked()
            } else {
                message = "No active Pro plan on this Apple account."
            }
        }
    }

    private func unlocked() async {
        await app.refreshPro()
        app.proJustUnlocked = true
        dismiss()
    }
}

