import SwiftUI
import PhotosUI
import UIKit

struct StudioView: View {
    @EnvironmentObject private var app: AppModel
    @StateObject private var model = StudioModel()

    @State private var pickerItem: PhotosPickerItem?
    @State private var showLibrary = false
    @State private var showCamera = false
    @State private var activePreset: PresetCategory?
    @State private var viewer: ViewerItem?
    @FocusState private var composerFocused: Bool
    /// Nil follows the default: tools show until the first render, then tuck behind the + button.
    @State private var toolsPinned: Bool?

    private var car: Car? { app.currentCar }
    private var messages: [ChatMessage] {
        guard let car else { return [] }
        return app.project(for: car.id).messages
    }
    private var hasRender: Bool { messages.contains { $0.before != nil && $0.image != nil } }
    private var toolsVisible: Bool { !composerFocused && !model.isBusy && (toolsPinned ?? !hasRender) }

    var body: some View {
        ZStack {
            K.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                if messages.isEmpty {
                    emptyState
                } else {
                    thread
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !messages.isEmpty { composer }
        }
        .photosPicker(isPresented: $showLibrary, selection: $pickerItem, matching: .images)
        .onChange(of: pickerItem) { _, item in
            guard let item, let car else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    model.attach(image, app: app, carID: car.id)
                }
                pickerItem = nil
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { image in
                if let car { model.attach(image, app: app, carID: car.id) }
            }
            .ignoresSafeArea()
        }
        .sheet(item: $activePreset) { category in
            PresetSheet(category: category) { request in
                if let car { model.sendPreset(request, app: app, carID: car.id) }
            }
            .presentationDetents([.large, .fraction(0.72)])
            .presentationDragIndicator(.visible)
            .presentationBackground(K.bg)
            .presentationCornerRadius(26)
        }
        .fullScreenCover(item: $viewer) { item in
            CompareViewer(item: item)
        }
        .onChange(of: app.currentCarID) { _, _ in
            model.cancel()
        }
        .onChange(of: app.proJustUnlocked) { _, unlocked in
            guard unlocked else { return }
            app.proJustUnlocked = false
            // They bought Pro to finish this render, so finish it.
            if let car, let last = messages.last, last.needsPro == true {
                model.retry(last, app: app, carID: car.id)
            }
        }
        .onAppear(perform: debugSeed)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            Menu {
                ForEach(app.cars) { c in
                    Button {
                        app.select(c.id)
                    } label: {
                        if c.id == car?.id {
                            Label(c.fullName, systemImage: "checkmark")
                        } else {
                            Text(c.fullName)
                        }
                    }
                }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(car?.shortName ?? "Studio")
                            .font(.kDisplay(19, weight: .semibold))
                            .foregroundStyle(K.text)
                            .lineLimit(1)
                        if app.cars.count > 1 {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(K.text2)
                        }
                    }
                    if let car {
                        Text("\(String(car.year)) \(car.make)")
                            .font(.system(size: 12))
                            .foregroundStyle(K.text2)
                    }
                }
            }
            Spacer()
            if let usage = app.usage, !usage.isPro, !app.isPro {
                Button(usage.left > 0 ? "\(usage.left) left" : "Go Pro") {
                    app.showPaywall = true
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(K.text2)
                .accessibilityLabel(usage.left > 0 ? "\(usage.left) free left" : "Go Pro")
                .accessibilityIdentifier("studio.freeLeft")
            }
            if !messages.isEmpty {
                photoMenu {
                    Image(systemName: "camera")
                        .font(.system(size: 17, weight: .regular))
                        .foregroundStyle(K.text)
                        .frame(width: 40, height: 40)
                        .contentShape(Circle())
                }
                .accessibilityLabel("New photo")
            }
        }
        .padding(.horizontal, K.gutter)
        .padding(.top, 12)
        .padding(.bottom, 14)
    }

    @ViewBuilder
    private func photoMenu<L: View>(@ViewBuilder label: () -> L) -> some View {
        Menu {
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button {
                    showCamera = true
                } label: {
                    Label("Take photo", systemImage: "camera")
                }
            }
            Button {
                showLibrary = true
            } label: {
                Label("Choose photo", systemImage: "photo.on.rectangle")
            }
        } label: {
            label()
        }
    }

    // MARK: Empty

    private var emptyState: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 12)
            if let car {
                GhostCar(style: car.spec.body)
                    .frame(height: 210)
                    .padding(.horizontal, K.gutter)
            }

            VStack(spacing: 10) {
                Text("Start with a photo")
                    .font(.kDisplay(26))
                    .foregroundStyle(K.text)
                Text("Then change anything. Same car, same light.")
                    .font(.system(size: 16))
                    .foregroundStyle(K.text2)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, K.gutter)
            .padding(.top, 28)

            Spacer(minLength: 12)

            VStack(spacing: 14) {
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button {
                        showCamera = true
                    } label: {
                        Label("Take a photo", systemImage: "camera.fill")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    Button("Choose from library") { showLibrary = true }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("studio.choose")
                } else {
                    Button {
                        showLibrary = true
                    } label: {
                        Label("Choose a photo", systemImage: "photo.on.rectangle")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("studio.choose")
                }
                Text("Works best with the whole car in frame, in daylight.")
                    .font(.system(size: 13))
                    .foregroundStyle(K.text3)
                    .padding(.top, 6)
            }
            .padding(.horizontal, K.gutter)
            .padding(.bottom, 24)
        }
    }

    // MARK: Thread

    private var thread: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 30) {
                    ForEach(messages) { m in
                        messageView(m)
                            .id(m.id)
                    }
                    if model.thinking {
                        ThinkingWave()
                            .padding(.leading, K.gutter)
                            .id("thinking")
                    }
                    if let stage = model.stage, let source = model.renderingSource {
                        RenderingCard(image: source, stage: stage) {
                            model.cancel()
                        }
                        .padding(.horizontal, K.gutter)
                        .id("rendering")
                    }
                    Color.clear.frame(height: 12).id("bottom")
                }
                .padding(.top, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: messages.count) { _, _ in
                withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: model.stage) { _, s in
                if s != nil {
                    withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
            }
            .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
        }
    }

    @ViewBuilder
    private func messageView(_ m: ChatMessage) -> some View {
        if m.role == .user {
            if let t = m.text {
                HStack {
                    Spacer(minLength: 64)
                    Text(t)
                        .font(.system(size: 16))
                        .foregroundStyle(K.text2)
                        .multilineTextAlignment(.trailing)
                }
                .padding(.horizontal, K.gutter)
            }
            if let name = m.image, let img = ImageStore.load(name) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: K.radius, style: .continuous))
                    .contextMenu { versionMenu(name) }
                    .padding(.horizontal, K.gutter)
                    .onTapGesture {
                        viewer = ViewerItem(after: name, before: nil, title: car?.shortName ?? "Photo", locked: false)
                    }
            }
        } else {
            VStack(alignment: .leading, spacing: 18) {
                if let t = m.text, !t.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: "sparkle")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(K.volt)
                        Text(t)
                            .font(.system(size: 17))
                            .lineSpacing(3)
                            .foregroundStyle(K.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, K.gutter)
                }
                if let name = m.image {
                    RenderCard(message: m, imageName: name, carName: car?.fullName ?? "", onOpen: {
                        viewer = ViewerItem(after: name, before: m.before, title: m.title ?? "Render", locked: m.locked)
                    }, onShops: {
                        app.openShops(m.shop)
                    })
                    .contextMenu { versionMenu(name) }
                    .padding(.horizontal, K.gutter)
                } else if let est = m.estimate {
                    EstimateRow(estimate: est, shop: m.shop) {
                        app.openShops(m.shop)
                    }
                    .padding(.horizontal, K.gutter)
                }
                if let failure = m.failed {
                    let waitingOnPro = m.needsPro == true && !app.isPro
                    FailureCard(text: failure, needsPro: waitingOnPro, canRetry: m.retry != nil) {
                        if waitingOnPro {
                            app.showPaywall = true
                        } else if let car {
                            model.retry(m, app: app, carID: car.id)
                        }
                    }
                    .padding(.horizontal, K.gutter)
                }
                if m.id == messages.last?.id, !m.suggestions.isEmpty, !model.isBusy {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(m.suggestions, id: \.self) { s in
                                Button(s) {
                                    if let car { model.send(s, app: app, carID: car.id) }
                                }
                                .buttonStyle(ChipButtonStyle())
                            }
                        }
                        .padding(.horizontal, K.gutter)
                    }
                }
            }
        }
    }

    /// New requests stack on the latest picture. This takes the build back to any earlier one.
    @ViewBuilder
    private func versionMenu(_ name: String) -> some View {
        if name != model.latestImageName(messages), let car {
            Button {
                app.updateProject(car.id) { p in
                    p.messages.append(ChatMessage(role: .user, image: name))
                    p.messages.append(ChatMessage(role: .assistant, text: "Back to this version. What's next?"))
                }
            } label: {
                Label("Build from this version", systemImage: "arrow.uturn.backward")
            }
        }
        if let img = ImageStore.load(name) {
            Button {
                UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
            } label: {
                Label("Save to Photos", systemImage: "arrow.down.to.line")
            }
        }
    }

    // MARK: Composer

    private var composer: some View {
        VStack(spacing: 16) {
            if toolsVisible {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(PresetCategory.allCases) { c in
                            Button {
                                composerFocused = false
                                activePreset = c
                            } label: {
                                VStack(spacing: 9) {
                                    Image(systemName: c.symbol)
                                        .font(.system(size: 18, weight: .regular))
                                        .foregroundStyle(K.text)
                                        .frame(width: 54, height: 54)
                                        .background(K.surface, in: Circle())
                                        .overlay { Circle().strokeBorder(K.line, lineWidth: 1) }
                                    Text(c.rawValue)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(K.text2)
                                }
                                .frame(width: 66)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("preset.\(c.rawValue)")
                        }
                    }
                    .padding(.horizontal, K.gutter - 6)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            HStack(alignment: .bottom, spacing: 10) {
                Button {
                    composerFocused = false
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) {
                        toolsPinned = !toolsVisible
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 18, weight: .regular))
                        .foregroundStyle(K.text)
                        .rotationEffect(.degrees(toolsVisible ? 45 : 0))
                        .frame(width: 48, height: 48)
                        .background(K.surface, in: Circle())
                        .overlay { Circle().strokeBorder(K.line, lineWidth: 1) }
                }
                .disabled(model.isBusy)
                .accessibilityLabel(toolsVisible ? "Hide tools" : "Show tools")
                .accessibilityIdentifier("composer.tools")

                let empty = model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                HStack(alignment: .bottom, spacing: 6) {
                    TextField("Ask for any change", text: $model.draft, axis: .vertical)
                        .font(.system(size: 16))
                        .foregroundStyle(K.text)
                        .tint(K.volt)
                        .lineLimit(1...4)
                        .focused($composerFocused)
                        .padding(.vertical, 8)
                        .accessibilityIdentifier("composer.field")
                    Button {
                        composerFocused = false
                        if let car { model.send(model.draft, app: app, carID: car.id) }
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(empty ? K.text3 : K.onVolt)
                            .frame(width: 36, height: 36)
                            .background {
                                Circle().fill(empty ? AnyShapeStyle(K.surfaceHigh) : AnyShapeStyle(K.voltFill))
                            }
                    }
                    .disabled(empty || model.isBusy)
                    .accessibilityLabel("Send")
                    .accessibilityIdentifier("composer.send")
                }
                .padding(.leading, 18)
                .padding(.trailing, 6)
                .padding(.vertical, 6)
                .background(K.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(K.line, lineWidth: 1)
                }
            }
            .padding(.horizontal, K.gutter)
        }
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(K.bg)
        .animation(.spring(response: 0.35, dampingFraction: 0.86), value: toolsVisible)
    }

    // MARK: Debug

    private func debugSeed() {
        #if DEBUG
        guard let car, messages.isEmpty, ProcessInfo.processInfo.arguments.contains("-seedPhoto") else { return }
        if let path = ProcessInfo.processInfo.environment["KITTED_SEED_PHOTO"], let img = UIImage(contentsOfFile: path) {
            model.attach(img, app: app, carID: car.id)
        }
        if ProcessInfo.processInfo.arguments.contains("-seedRender") {
            model.draft = ""
            model.sendPreset(PresetRequest(spoken: "Wrap it in satin Nardo Grey", instruction: "Wrap every painted body panel in satin Nardo Grey. Finish: satin.", title: "Satin Nardo Grey", costKey: "wrap"), app: app, carID: car.id)
        }
        #endif
    }
}

// MARK: - Parts

struct ThinkingWave: View {
    var body: some View {
        MiniWave()
            .frame(width: 38, height: 22)
    }
}

/// The picture with waves of light rolling across it while the render runs.
struct RenderingCard: View {
    let image: UIImage
    let stage: RenderStage
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .saturation(0.75)
                .overlay { RenderWave() }
                .clipShape(RoundedRectangle(cornerRadius: K.radius, style: .continuous))
            HStack(spacing: 12) {
                MiniWave()
                    .frame(width: 34, height: 20)
                Text(stage.label)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(K.text)
                    .contentTransition(.opacity)
                    .animation(.easeOut(duration: 0.25), value: stage.label)
                Spacer()
                Button("Cancel", action: onCancel)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(K.text2)
            }
            .padding(.horizontal, 2)
        }
    }
}

struct EstimateRow: View {
    let estimate: CostEstimate
    let shop: ShopCategory?
    let onShops: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                TechLabel(estimate.item)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Money.range(estimate.low, estimate.high))
                        .font(.kGauge(17))
                        .foregroundStyle(K.text)
                    Text("installed")
                        .font(.system(size: 12))
                        .foregroundStyle(K.text2)
                }
                if let note = estimate.note {
                    Text(note)
                        .font(.system(size: 12))
                        .foregroundStyle(K.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if shop != nil {
                Button(action: onShops) {
                    HStack(spacing: 4) {
                        Text("Find shops")
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10, weight: .semibold))
                    }
                }
                .buttonStyle(ChipButtonStyle())
            }
        }
        .padding(.vertical, 2)
    }
}

/// A finished render. Drag across it to compare with the photo it came from.
struct RenderCard: View {
    let message: ChatMessage
    let imageName: String
    var carName = ""
    let onOpen: () -> Void
    let onShops: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let after = ImageStore.load(imageName) {
                CompareSlider(after: after, before: message.before.flatMap { ImageStore.load($0) })
                    .clipShape(RoundedRectangle(cornerRadius: K.radius, style: .continuous))
                    .onTapGesture(perform: onOpen)
                    .accessibilityIdentifier("render.image")
            }
            HStack(spacing: 8) {
                if let title = message.title {
                    Text(title)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(K.text)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if let after = ImageStore.load(imageName) {
                    ShareBuildMenu(after: after, before: message.before.flatMap { ImageStore.load($0) }, title: message.title ?? "Kitted build", carName: carName)
                    SaveToPhotosButton(image: after)
                }
            }
            if let est = message.estimate {
                EstimateRow(estimate: est, shop: message.shop, onShops: onShops)
            }
        }
    }
}

struct SaveToPhotosButton: View {
    let image: UIImage
    @State private var saved = false

    var body: some View {
        Button {
            UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
            withAnimation { saved = true }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } label: {
            Image(systemName: saved ? "checkmark" : "arrow.down.to.line")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(saved ? K.volt : K.text)
        }
        .buttonStyle(ChipButtonStyle())
        .accessibilityLabel("Save to Photos")
    }
}

struct FailureCard: View {
    let text: String
    let needsPro: Bool
    let canRetry: Bool
    let action: () -> Void

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text(text)
                    .font(.system(size: 14))
                    .foregroundStyle(K.text)
                    .fixedSize(horizontal: false, vertical: true)
                if needsPro || canRetry {
                    Button(needsPro ? "See Pro" : "Try again", action: action)
                        .buttonStyle(ChipButtonStyle(filled: true))
                        .accessibilityIdentifier("failure.action")
                }
            }
        }
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    let onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        c.delegate = context.coordinator
        return c
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage { parent.onImage(img) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
