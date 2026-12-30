import SwiftUI

/// Kitted's look: black, white, one volt accent. Color lives on controls and data, never behind them.
enum K {
    static let bg = Color(hex: 0x08090B)
    static let surface = Color(hex: 0x121418)
    static let surfaceHigh = Color(hex: 0x1A1D22)
    static let line = Color.white.opacity(0.09)
    static let lineStrong = Color.white.opacity(0.16)

    static let text = Color(hex: 0xF5F6F7)
    static let text2 = Color(hex: 0x9298A0)
    static let text3 = Color(hex: 0x5C6168)

    static let volt = Color(hex: 0xC8F42E)
    static let voltDeep = Color(hex: 0xA5DA12)
    static let onVolt = Color(hex: 0x0B0D07)
    static let redline = Color(hex: 0xFF3B30)

    static let voltFill = LinearGradient(colors: [Color(hex: 0xD8FF4F), Color(hex: 0xB2E81A)], startPoint: .top, endPoint: .bottom)

    static let radius: CGFloat = 22
    static let radiusSmall: CGFloat = 14
    static let gutter: CGFloat = 24
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }
}

extension Font {
    /// Wide, heavy italics for names and big moments. Reads like a livery.
    static func kBadge(_ size: CGFloat) -> Font { .system(size: size, weight: .black).width(.expanded).italic() }
    /// Wide display type for screen titles.
    static func kDisplay(_ size: CGFloat, weight: Font.Weight = .bold) -> Font { .system(size: size, weight: weight).width(.expanded) }
    /// Instrument numbers.
    static func kGauge(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font { .system(size: size, weight: weight).width(.expanded).monospacedDigit() }
    /// Small technical labels.
    static func kLabel(_ size: CGFloat = 10.5) -> Font { .system(size: size, weight: .semibold, design: .monospaced) }
}

/// Uppercase technical label: "0–60 MPH", "LB-FT".
struct TechLabel: View {
    let text: String
    var color: Color = K.text3
    var size: CGFloat = 10.5

    init(_ text: String, color: Color = K.text3, size: CGFloat = 10.5) {
        self.text = text
        self.color = color
        self.size = size
    }

    var body: some View {
        Text(text.uppercased())
            .font(.kLabel(size))
            .tracking(1.1)
            .foregroundStyle(color)
    }
}

struct Hairline: View {
    var body: some View {
        Rectangle().fill(K.line).frame(height: 1)
    }
}

// MARK: - Buttons

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(isEnabled ? K.onVolt : K.text3)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background {
                Capsule()
                    .fill(isEnabled ? AnyShapeStyle(K.voltFill) : AnyShapeStyle(K.surfaceHigh))
            }
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(K.text)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background {
                Capsule()
                    .fill(K.surface)
                    .overlay {
                        Capsule().strokeBorder(K.line, lineWidth: 1)
                    }
            }
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Small rounded action: Compare, Save, Share.
struct ChipButtonStyle: ButtonStyle {
    var filled = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(filled ? K.onVolt : K.text)
            .padding(.horizontal, 15)
            .frame(height: 38)
            .background {
                Capsule()
                    .fill(filled ? AnyShapeStyle(K.voltFill) : AnyShapeStyle(K.surface))
                    .overlay {
                        if !filled { Capsule().strokeBorder(K.line, lineWidth: 1) }
                    }
            }
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
}

/// A selectable option pill.
struct OptionPill: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(selected ? K.onVolt : K.text)
                .padding(.horizontal, 17)
                .frame(height: 40)
                .background {
                    Capsule()
                        .fill(selected ? AnyShapeStyle(K.voltFill) : AnyShapeStyle(K.surface))
                        .overlay {
                            if !selected { Capsule().strokeBorder(K.line, lineWidth: 1) }
                        }
                }
        }
        .buttonStyle(.plain)
    }
}

struct Card<Content: View>: View {
    var padding: CGFloat = 20
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: K.radius, style: .continuous)
                    .fill(K.surface)
                    .overlay {
                        RoundedRectangle(cornerRadius: K.radius, style: .continuous)
                            .strokeBorder(K.line, lineWidth: 1)
                    }
            }
    }
}

extension View {
    /// Keeps scrolled content from running under the clock and battery.
    func statusBarBackdrop() -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            Color.clear
                .frame(height: 0)
                .background(K.bg.ignoresSafeArea(edges: .top))
        }
    }
}

enum Money {
    static func short(_ v: Double) -> String {
        if v >= 10000 {
            let k = (v / 1000).rounded()
            return "$\(Int(k))k"
        }
        if v >= 1000 {
            let k = (v / 100).rounded() / 10
            if k == k.rounded() { return "$\(Int(k))k" }
            return String(format: "$%.1fk", k)
        }
        return "$\(Int(v.rounded()))"
    }

    static func range(_ low: Double, _ high: Double) -> String {
        "\(short(low)) – \(short(high))"
    }
}
