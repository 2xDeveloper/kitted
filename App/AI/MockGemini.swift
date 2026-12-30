#if DEBUG
import CoreImage
import Foundation
import UIKit

/// Debug builds only: answers the real client's HTTP calls the way Kitted's server does, so every path through
/// the app (limits, the paywall, outages, safety blocks) can be tested without spending money. The server's own
/// behavior, including what it does with Google, is tested in server/test.
/// Launch with: -mockHTTP <scenario>
final class MockGeminiProtocol: URLProtocol {
    static var scenario: String? {
        let args = ProcessInfo.processInfo.arguments
        return args.firstIndex(of: "-mockHTTP").map { args[$0 + 1] }
    }

    private static let logURL = URL(fileURLWithPath: "/tmp/kitted-http.log")

    static func resetLog() {
        try? FileManager.default.removeItem(at: logURL)
    }

    private static func log(_ s: String) {
        let line = s + "\n"
        if let h = try? FileHandle(forWritingTo: logURL) {
            h.seekToEndOfFile()
            h.write(line.data(using: .utf8)!)
            try? h.close()
        } else {
            try? line.write(to: logURL, atomically: true, encoding: .utf8)
        }
    }

    /// Stands in for the server's count. "limit" starts out of renders, "last" with one left, "pro" part way through a month.
    private static var used: Int = {
        switch scenario {
        case "limit": return 3
        case "last": return 2
        case "prolimit": return 100
        case "pro": return 12
        default: return 0
        }
    }()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    private var isPro: Bool {
        // A real StoreKit test purchase attaches its proof, and that's what makes the mock treat you as Pro.
        Self.scenario == "pro" || Self.scenario == "prolimit" || request.value(forHTTPHeaderField: "X-Kitted-Entitlement") != nil
    }

    private var usage: [String: Any] {
        var u: [String: Any] = ["plan": isPro ? "pro" : "free", "used": Self.used, "limit": isPro ? 100 : 3]
        if isPro { u["resets"] = "2026-12-01T00:00:00.000Z" }
        return u
    }

    override func startLoading() {
        let path = request.url?.path ?? ""
        let device = request.value(forHTTPHeaderField: "X-Kitted-Device") ?? "none"
        Self.log("\(request.httpMethod ?? "?") \(path) device=\(device.prefix(8)) proof=\(isPro) key=\(request.value(forHTTPHeaderField: "x-goog-api-key") ?? "none")")

        switch path {
        case "/v1/status": reply(200, usage)
        case "/v1/text": text()
        case "/v1/render": render()
        case "/v1/giveback": giveBack()
        default: reply(404, ["error": "not_found"])
        }
    }

    private func text() {
        switch Self.scenario {
        case "textfail", "down": return reply(503, ["error": "ai_down"])
        case "paused": return reply(503, ["error": "paused"])
        default: break
        }
        let json = requestBody().flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:]
        reply(200, textReply(user: json["user"] as? String ?? ""))
    }

    private func giveBack() {
        let json = requestBody().flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:]
        Self.used = max(0, Self.used - (json["credits"] as? Int ?? 0))
        reply(200, usage)
    }

    private func render() {
        let s = Self.scenario ?? "success"
        // "refused" is the server turning down a render the app thought was fine, like when its count is out of date.
        let limit = isPro ? 100 : 3
        if s == "refused" { return reply(402, ["error": "limit", "plan": "free", "used": 3, "limit": 3]) }
        if Self.used >= limit { return reply(402, ["error": "limit"].merging(usage) { _, new in new }) }

        switch s {
        case "paused": return reply(503, ["error": "paused"])
        case "down": return reply(503, ["error": "ai_down"])
        case "busy": return reply(503, ["error": "busy"])
        case "safety": return reply(200, ["candidates": [["finishReason": "IMAGE_SAFETY", "content": ["parts": []]]]])
        default: break
        }

        let body = requestBody() ?? Data()
        let newline = body.firstIndex(of: 0x0A) ?? body.startIndex
        let params = (try? JSONSerialization.jsonObject(with: body[body.startIndex..<newline])) as? [String: Any]
        let jpeg = body.suffix(from: min(newline + 1, body.endIndex))
        Self.log("  size=\(params?["size"] ?? "nil") aspect=\(params?["aspect"] ?? "nil") promptChars=\((params?["prompt"] as? String)?.count ?? 0) jpegBytes=\(jpeg.count)")
        let edited = fakeEdit(Data(jpeg))

        Self.used += 1
        let headers = ["x-kitted-plan": isPro ? "pro" : "free", "x-kitted-used": "\(Self.used)", "x-kitted-limit": "\(limit)", "x-kitted-model": "mock", "x-kitted-credits": "1"]
            .merging(isPro ? ["x-kitted-resets": "2026-12-01T00:00:00.000Z"] : [:]) { _, new in new }
        if s == "interactions" {
            // Google puts draft images in thought steps. These bytes aren't a real image, so a render only works if they're skipped.
            let draft: [String: Any] = ["type": "thought", "summary": [["type": "image", "mime_type": "image/jpeg", "data": "bm90IGFuIGltYWdl"]]]
            let final: [String: Any] = ["type": "model_output", "content": [["type": "image", "mime_type": "image/jpeg", "data": edited]]]
            return reply(200, ["status": "completed", "steps": [draft, final]], headers: headers)
        }
        reply(200, ["candidates": [["content": ["parts": [["inlineData": ["mimeType": "image/jpeg", "data": edited]]], "role": "model"], "finishReason": "STOP"]]], headers: headers)
    }

    private func reply(_ code: Int, _ object: [String: Any], headers: [String: String] = [:]) {
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"].merging(headers) { _, new in new })!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    private func requestBody() -> Data? {
        if let b = request.httpBody { return b }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let size = 64 * 1024
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let n = stream.read(buffer, maxLength: size)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }

    private func wrapText(_ object: [String: Any]) -> [String: Any] {
        let text = String(data: (try? JSONSerialization.data(withJSONObject: object)) ?? Data(), encoding: .utf8) ?? "{}"
        // Models like to wrap JSON in a code fence. The parser must cope.
        return ["candidates": [["content": ["parts": [["text": "```json\n" + text + "\n```"]], "role": "model"], "finishReason": "STOP"]]]
    }

    private func textReply(user: String) -> [String: Any] {
        if user.contains("JSON fields:") {
            return wrapText(["make": "Honda", "model": "Prelude", "trim": "Type SH", "hp": 195, "torque": 156, "zeroToSixty": 7.0, "weight": 2950, "drive": "FWD", "engine": "2.2L I4", "induction": "na", "redline": 7400, "body": "coupe", "tier": "sport"])
        }
        if user.contains("Mods:") {
            return wrapText([
                "tune1": ["hp": 70, "torque": 90, "partsLow": 500, "partsHigh": 900, "note": "The B58 picks up 70 at the crank on 93 with nothing else."],
                "intake": ["hp": 6, "torque": 5, "partsLow": 280, "partsHigh": 450, "note": "Mostly sound on this engine."],
            ])
        }
        let plan: [String: Any] = [
            "reply": "Satin purple suits those lines. Here it is.",
            "edit": ["instruction": "Wrap every painted body panel in satin midnight purple.", "title": "Satin midnight purple", "scope": "car"],
            "estimate": ["item": "Full vinyl wrap", "low": 4200, "high": 6800, "note": "Porsche door jambs add labor."],
            "shop": "Wraps",
            "suggestions": ["Gold wheels", "Tint the glass", "Lower it an inch"],
        ]
        let text = String(data: (try? JSONSerialization.data(withJSONObject: plan)) ?? Data(), encoding: .utf8) ?? "{}"
        return ["candidates": [["content": ["parts": [["text": text]], "role": "model"], "finishReason": "STOP"]]]
    }

    /// Takes the photo out of the request and returns a recolored copy, base64 encoded the way Google sends it.
    private func fakeEdit(_ jpeg: Data) -> String {
        guard let ui = UIImage(data: jpeg), let cg = ui.cgImage else {
            Self.log("  ERROR: no decodable image in request")
            return ""
        }
        Self.log("  image \(cg.width)x\(cg.height)")
        let ci = CIImage(cgImage: cg).applyingFilter("CIHueAdjust", parameters: ["inputAngle": 1.2])
        guard let out = Compositor.context.createCGImage(ci, from: ci.extent),
              let edited = UIImage(cgImage: out).jpegData(compressionQuality: 0.9) else { return "" }
        return edited.base64EncodedString()
    }
}
#endif
