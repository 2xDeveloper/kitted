import SwiftUI
import UIKit

/// Runs the conversation for the current car.
@MainActor
final class StudioModel: ObservableObject {
    @Published var draft = ""
    @Published var stage: RenderStage?
    /// The picture being rendered from, shown under the scan line.
    @Published var renderingSource: UIImage?
    @Published var thinking = false

    private var task: Task<Void, Never>?

    var isBusy: Bool { stage != nil || thinking }

    /// The latest picture in the thread. New edits stack on top of it.
    func latestImageName(_ messages: [ChatMessage]) -> String? {
        messages.last(where: { $0.image != nil })?.image
    }

    func attach(_ image: UIImage, app: AppModel, carID: UUID) {
        let clean = RenderPipeline.normalize(image)
        guard let name = ImageStore.save(clean, quality: 0.95) else { return }
        app.updateProject(carID) { p in
            p.messages.append(ChatMessage(role: .user, image: name))
            let hasRenders = p.messages.contains { $0.before != nil }
            let line = hasRenders ? "New photo. What are we changing?" : "Good shot. What are we changing?"
            p.messages.append(ChatMessage(role: .assistant, text: line, suggestions: StudioModel.starterIdeas()))
        }
    }

    static func starterIdeas() -> [String] {
        ["Satin black wrap", "Bronze mesh wheels", "Lower it two inches"]
    }

    func send(_ text: String, app: AppModel, carID: UUID) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !isBusy else { return }
        draft = ""
        let car = app.cars.first { $0.id == carID }
        app.updateProject(carID) { p in
            p.messages.append(ChatMessage(role: .user, text: clean))
        }
        task = Task { [weak self] in
            await self?.respond(to: clean, app: app, carID: carID, car: car)
        }
    }

    /// A preset skips the chat model: the instruction is already exact.
    func sendPreset(_ preset: PresetRequest, app: AppModel, carID: UUID) {
        guard !isBusy else { return }
        let car = app.cars.first { $0.id == carID }
        app.updateProject(carID) { p in
            p.messages.append(ChatMessage(role: .user, text: preset.spoken))
        }
        let messages = app.project(for: carID).messages
        guard let source = latestImageName(messages) else {
            app.updateProject(carID) { p in
                p.messages.append(ChatMessage(role: .assistant, text: "Add a photo of your car first and I'll render that on it."))
            }
            return
        }
        let match = CostTable.match(preset.costKey, car: car)
        task = Task { [weak self] in
            await self?.render(
                edit: PlannedEdit(instruction: preset.instruction, title: preset.title, scope: preset.scope),
                sourceName: source, intro: nil, estimate: match?.estimate, shop: match?.shop, suggestions: [],
                app: app, carID: carID, car: car)
        }
    }

    func retry(_ message: ChatMessage, app: AppModel, carID: UUID) {
        guard let info = message.retry, !isBusy else { return }
        let car = app.cars.first { $0.id == carID }
        app.updateProject(carID) { p in
            p.messages.removeAll { $0.id == message.id }
        }
        let match = CostTable.match(info.instruction, car: car)
        task = Task { [weak self] in
            await self?.render(edit: PlannedEdit(instruction: info.instruction, title: info.title, scope: info.scope),
                               sourceName: info.sourceImage, intro: nil, estimate: match?.estimate, shop: match?.shop, suggestions: [],
                               app: app, carID: carID, car: car)
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        stage = nil
        renderingSource = nil
        thinking = false
    }

    private func respond(to text: String, app: AppModel, carID: UUID, car: Car?) async {
        thinking = true
        let messages = app.project(for: carID).messages
        let sourceName = latestImageName(messages)
        let photo = sourceName.flatMap { ImageStore.load($0) }
        let brain = await ChatBrain.think(text: text, history: Array(messages.dropLast()), car: car, photo: photo)
        thinking = false
        if Task.isCancelled { return }

        guard let edit = brain.edit, let sourceName else {
            app.updateProject(carID) { p in
                p.messages.append(ChatMessage(role: .assistant, text: brain.reply, estimate: brain.estimate, shop: brain.shop, suggestions: brain.suggestions))
            }
            return
        }
        await render(edit: edit, sourceName: sourceName, intro: brain.reply, estimate: brain.estimate, shop: brain.shop, suggestions: brain.suggestions, app: app, carID: carID, car: car)
    }

    private func render(edit: PlannedEdit, sourceName: String, intro: String?, estimate: CostEstimate?, shop: ShopCategory?, suggestions: [String], app: AppModel, carID: UUID, car: Car?) async {
        guard let source = ImageStore.load(sourceName) else { return }
        let retry = RetryInfo(instruction: edit.instruction, title: edit.title, scope: edit.scope, sourceImage: sourceName)
        if await app.outOfRenders(), let usage = app.usage {
            if Task.isCancelled { return }
            await outOfRenders(usage, retry: retry, app: app, carID: carID)
            return
        }
        if Task.isCancelled { return }
        renderingSource = source
        stage = .masking
        do {
            let result = try await RenderPipeline.run(source: source, instruction: edit.instruction, car: car, scope: edit.scope, quality: .available(isPro: app.isPro)) { [weak self] s in
                await MainActor.run { self?.stage = s }
            }
            if Task.isCancelled { return }
            guard let name = ImageStore.save(result.image) else { throw AIError.noImage(nil) }
            if let usage = result.usage { app.usage = usage }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            var reply = intro
            if result.changed < 0.004 {
                reply = "That came back almost unchanged. Try saying it another way."
            }
            app.updateProject(carID) { p in
                p.messages.append(ChatMessage(role: .assistant, text: reply, image: name, before: sourceName, title: edit.title, estimate: estimate, shop: shop, suggestions: suggestions, locked: result.locked))
            }
        } catch {
            if Task.isCancelled { return }
            let ai = (error as? AIError) ?? .server("Something went wrong. Try again.")
            if case .limit(let usage) = ai {
                await outOfRenders(usage, retry: retry, app: app, carID: carID)
            } else {
                if case .redrawn(let usage?) = ai { app.usage = usage }
                app.updateProject(carID) { p in
                    p.messages.append(ChatMessage(role: .assistant, failed: ai.errorDescription, retry: retry))
                }
            }
        }
        stage = nil
        renderingSource = nil
    }

    private func outOfRenders(_ refused: Usage, retry: RetryInfo, app: AppModel, carID: UUID) async {
        // Apple may know something newer, like a plan that lapsed while the app was open.
        app.usage = refused
        await app.refreshPro()
        let usage = app.usage ?? refused
        if usage.isPro {
            // Nothing to buy. It comes back on its own next month.
            app.updateProject(carID) { p in
                p.messages.append(ChatMessage(role: .assistant, failed: usage.limitMessage))
            }
        } else if app.isPro {
            // Apple says Pro, the server didn't accept it. Don't try to sell them what they already have.
            app.updateProject(carID) { p in
                p.messages.append(ChatMessage(role: .assistant, failed: "Your Pro plan didn't reach our server. Give it a minute and try again.", retry: retry))
            }
        } else {
            app.updateProject(carID) { p in
                p.messages.append(ChatMessage(role: .assistant, failed: usage.limitMessage, needsPro: true, retry: retry))
            }
            app.presentPaywall()
        }
    }
}
