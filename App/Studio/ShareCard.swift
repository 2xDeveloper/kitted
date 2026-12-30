import SwiftUI
import UIKit

/// Draws the before and after picture that people can share, with the build's name and the car under it.
enum ShareCard {
    static func make(before: UIImage, after: UIImage, title: String, carName: String) -> UIImage {
        let width: CGFloat = 1440
        let gap: CGFloat = 6
        let footer: CGFloat = 132
        let landscape = after.size.width >= after.size.height

        let photoW = landscape ? width : (width - gap) / 2
        let photoH = photoW * after.size.height / max(after.size.width, 1)
        let height = landscape ? photoH * 2 + gap + footer : photoH + footer

        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        fmt.preferredRange = .standard
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: fmt).image { ctx in
            let g = ctx.cgContext
            UIColor(red: 0.03, green: 0.035, blue: 0.043, alpha: 1).setFill()
            g.fill(CGRect(x: 0, y: 0, width: width, height: height))

            let first = CGRect(x: 0, y: 0, width: photoW, height: photoH)
            let second = landscape
                ? CGRect(x: 0, y: photoH + gap, width: photoW, height: photoH)
                : CGRect(x: photoW + gap, y: 0, width: photoW, height: photoH)
            before.draw(in: first)
            after.draw(in: second)
            tag("BEFORE", in: first)
            tag("AFTER", in: second)

            let y = height - footer
            let name = NSAttributedString(string: title, attributes: [
                .font: UIFont.systemFont(ofSize: 40, weight: .semibold),
                .foregroundColor: UIColor.white,
            ])
            name.draw(at: CGPoint(x: 44, y: y + 24))
            let car = NSAttributedString(string: carName, attributes: [
                .font: UIFont.systemFont(ofSize: 28, weight: .regular),
                .foregroundColor: UIColor(white: 1, alpha: 0.55),
            ])
            car.draw(at: CGPoint(x: 44, y: y + 76))

            let mark = NSAttributedString(string: "KITTED", attributes: [
                .font: UIFont.italicSystemFont(ofSize: 34).withWeight(.black),
                .foregroundColor: UIColor(red: 0.78, green: 0.96, blue: 0.18, alpha: 1),
                .kern: 1.5,
            ])
            let size = mark.size()
            mark.draw(at: CGPoint(x: width - size.width - 44, y: y + (footer - size.height) / 2))
        }
    }

    private static func tag(_ text: String, in rect: CGRect) {
        let s = NSAttributedString(string: text, attributes: [
            .font: UIFont.monospacedSystemFont(ofSize: 24, weight: .semibold),
            .foregroundColor: UIColor.white,
            .kern: 2,
        ])
        let size = s.size()
        let pad = CGRect(x: rect.minX + 24, y: rect.minY + 24, width: size.width + 28, height: size.height + 14)
        UIColor(white: 0, alpha: 0.55).setFill()
        UIBezierPath(roundedRect: pad, cornerRadius: pad.height / 2).fill()
        s.draw(at: CGPoint(x: pad.minX + 14, y: pad.minY + 7))
    }
}

private extension UIFont {
    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        var traits = (fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]) ?? [:]
        traits[.weight] = weight
        let d = fontDescriptor.addingAttributes([.traits: traits])
        return UIFont(descriptor: d, size: pointSize)
    }
}

/// Share button with both options.
struct ShareBuildMenu: View {
    let after: UIImage
    let before: UIImage?
    let title: String
    let carName: String

    @State private var card: UIImage?

    var body: some View {
        Menu {
            ShareLink(item: Image(uiImage: after), preview: SharePreview(title, image: Image(uiImage: after))) {
                Label("Share the render", systemImage: "photo")
            }
            if let card {
                ShareLink(item: Image(uiImage: card), preview: SharePreview("\(title), before and after", image: Image(uiImage: card))) {
                    Label("Share before & after", systemImage: "rectangle.split.1x2")
                }
            }
        } label: {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(K.text)
                .padding(.horizontal, 13)
                .frame(height: 34)
                .background {
                    Capsule().fill(K.surface).overlay { Capsule().strokeBorder(K.line, lineWidth: 1) }
                }
        }
        .accessibilityLabel("Share")
        .accessibilityIdentifier("render.share")
        .task {
            guard card == nil, let before else { return }
            let b = before, a = after, t = title, c = carName
            card = await Task.detached(priority: .utility) { ShareCard.make(before: b, after: a, title: t, carName: c) }.value
        }
    }
}
