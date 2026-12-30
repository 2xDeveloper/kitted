import SwiftUI

struct ViewerItem: Identifiable {
    var id: String { after }
    let after: String
    let before: String?
    let title: String
    let locked: Bool
}

/// Before and after. Drag the handle to wipe between them.
struct CompareSlider: View {
    let after: UIImage
    let before: UIImage?
    /// Start with the wipe visible. Otherwise it starts on the render, and the handle sits at the edge.
    var startSplit: CGFloat = 1
    @State private var split: CGFloat = 1
    @State private var dragging = false
    @State private var didSetStart = false

    var body: some View {
        Image(uiImage: after)
            .resizable()
            .scaledToFit()
            .overlay {
                if let before {
                    GeometryReader { geo in
                        let w = geo.size.width
                        let x = split * w
                        Image(uiImage: before)
                            .resizable()
                            .scaledToFill()
                            .frame(width: w, height: geo.size.height)
                            .clipped()
                            .mask(alignment: .leading) {
                                Rectangle().frame(width: max(0, w - x))
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                            }
                        // Handle
                        Rectangle()
                            .fill(K.text)
                            .frame(width: 1.5)
                            .offset(x: x - 0.75)
                            .opacity(split > 0.995 && !dragging ? 0 : 1)
                        handle
                            .position(x: min(max(x, 0), w), y: geo.size.height / 2)
                            .offset(x: split > 0.995 ? -20 : 0)
                        if split < 0.995 {
                            HStack {
                                TechLabel("After", color: K.text)
                                    .padding(.horizontal, 7).padding(.vertical, 4)
                                    .background(Color.black.opacity(0.55), in: Capsule())
                                Spacer()
                                TechLabel("Before", color: K.text)
                                    .padding(.horizontal, 7).padding(.vertical, 4)
                                    .background(Color.black.opacity(0.55), in: Capsule())
                            }
                            .padding(10)
                        }
                        Color.clear
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 8)
                                    .onChanged { v in
                                        dragging = true
                                        split = min(max(v.location.x / w, 0), 1)
                                    }
                                    .onEnded { _ in dragging = false }
                            )
                    }
                }
            }
            .onAppear {
                if !didSetStart {
                    split = startSplit
                    didSetStart = true
                }
            }
    }

    private var handle: some View {
        ZStack {
            Circle().fill(.black.opacity(0.65))
            Circle().strokeBorder(Color.white.opacity(0.6), lineWidth: 1)
            HStack(spacing: 3) {
                Image(systemName: "chevron.left")
                Image(systemName: "chevron.right")
            }
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(K.text)
        }
        .frame(width: 32, height: 32)
        .allowsHitTesting(false)
    }
}

/// Full screen look at one build, with zoom.
struct CompareViewer: View {
    let item: ViewerItem
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1
    @State private var offset: CGSize = .zero
    @GestureState private var pan: CGSize = .zero

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let after = ImageStore.load(item.after) {
                CompareSlider(after: after, before: item.before.flatMap { ImageStore.load($0) }, startSplit: item.before == nil ? 1 : 0.5)
                    .scaleEffect(scale * pinch)
                    .offset(x: offset.width + pan.width, y: offset.height + pan.height)
                    .simultaneousGesture(
                        MagnificationGesture()
                            .updating($pinch) { v, s, _ in s = v }
                            .onEnded { v in
                                scale = min(max(scale * v, 1), 5)
                                if scale == 1 { offset = .zero }
                            }
                    )
                    .simultaneousGesture(
                        scale > 1 ?
                        DragGesture().updating($pan) { v, s, _ in s = v.translation }
                            .onEnded { v in
                                offset.width += v.translation.width
                                offset.height += v.translation.height
                            } : nil
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.spring(response: 0.3)) {
                            scale = scale > 1 ? 1 : 2.5
                            offset = .zero
                        }
                    }
            }
            VStack {
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(K.text)
                            .frame(width: 38, height: 38)
                            .background(Color.white.opacity(0.1), in: Circle())
                    }
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("viewer.close")
                    Spacer()
                    if let after = ImageStore.load(item.after) {
                        ShareLink(item: Image(uiImage: after), preview: SharePreview(item.title, image: Image(uiImage: after))) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(K.text)
                                .frame(width: 38, height: 38)
                                .background(Color.white.opacity(0.1), in: Circle())
                        }
                        .accessibilityLabel("Share")
                    }
                }
                .padding(.horizontal, K.gutter)
                .padding(.top, 8)
                Spacer()
                VStack(spacing: 5) {
                    Text(item.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(K.text)
                    if item.locked {
                        TechLabel("Surroundings locked to your photo", color: K.text2)
                    }
                }
                .padding(.bottom, 12)
            }
        }
        .statusBarHidden(true)
    }
}
