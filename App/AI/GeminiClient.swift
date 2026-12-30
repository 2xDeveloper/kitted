import CryptoKit
import Foundation
import Security

// MARK: - Device identity

private enum Keychain {
    private static func query(_ service: String, _ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    static func read(service: String, account: String) -> String? {
        var q = query(service, account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String, service: String, account: String) {
        var q = query(service, account)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }

    static func delete(service: String, account: String) {
        SecItemDelete(query(service, account) as CFDictionary)
    }
}

/// A random ID in the Keychain. It outlives a reinstall, so deleting the app doesn't reset free renders.
enum DeviceIdentity {
    private static let service = "com.example.kitted.device"
    private static let account = "id"

    /// What the server checks: "<id>.<signature>".
    static let header: String = {
        let id = Keychain.read(service: service, account: account) ?? {
            let new = UUID().uuidString.lowercased()
            Keychain.write(new, service: service, account: account)
            return new
        }()
        let code = HMAC<SHA256>.authenticationCode(for: Data(id.utf8), using: SymmetricKey(data: Data(ServerConfig.appSecret.utf8)))
        return id + "." + code.map { String(format: "%02x", $0) }.joined()
    }()

    #if DEBUG
    static func reset() {
        Keychain.delete(service: service, account: account)
    }
    #endif
}

// MARK: - Usage

/// How many renders are spent, as the server counts them.
struct Usage: Equatable {
    var plan: String
    var used: Int
    var limit: Int
    var resets: Date?

    var isPro: Bool { plan == "pro" }
    var left: Int { max(0, limit - used) }

    /// Shown when the renders run out.
    var limitMessage: String {
        guard isPro else { return "You've used your \(limit) free renders." }
        let when = resets.map { " More on \($0.formatted(.dateTime.month(.abbreviated).day()))." } ?? ""
        return "You've used all \(limit) renders this month.\(when)"
    }

    private init?(plan: String?, used: Int?, limit: Int?, resets: String?) {
        guard let plan, let used, let limit else { return nil }
        self.plan = plan
        self.used = used
        self.limit = limit
        self.resets = resets.flatMap { ISO8601DateFormatter.withFractions.date(from: $0) }
    }

    init?(json: [String: Any]) {
        self.init(plan: json["plan"] as? String, used: json["used"] as? Int, limit: json["limit"] as? Int, resets: json["resets"] as? String)
    }

    init?(headers http: HTTPURLResponse) {
        self.init(plan: http.value(forHTTPHeaderField: "x-kitted-plan"),
                  used: http.value(forHTTPHeaderField: "x-kitted-used").flatMap { Int($0) },
                  limit: http.value(forHTTPHeaderField: "x-kitted-limit").flatMap { Int($0) },
                  resets: http.value(forHTTPHeaderField: "x-kitted-resets"))
    }
}

private extension ISO8601DateFormatter {
    /// Matches JavaScript's toISOString, like 2026-12-01T00:00:00.000Z.
    static let withFractions: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
}

// MARK: - Errors

enum AIError: LocalizedError, Equatable {
    case limit(Usage)
    case paused
    case down
    case rateLimited
    /// The AI drew a different picture, so the app threw it away. Holds the count after the render came back.
    case redrawn(Usage?)
    case blocked(String)
    case noImage(String?)
    case network
    case server(String)

    var errorDescription: String? {
        switch self {
        case .limit(let usage): return usage.limitMessage
        case .paused: return "Renders are paused right now. Try again later."
        case .down: return "The AI is down right now. Try again in a bit."
        case .rateLimited: return "That's a lot of requests today. Try again tomorrow."
        case .redrawn: return "The AI redrew the whole picture instead of editing it. Try again."
        case .blocked(let why): return why.isEmpty ? "The model declined that request. Try wording it differently." : why
        case .noImage(let text): return text ?? "The model came back without an image. Try again."
        case .network: return "Couldn't reach the AI. Check your connection."
        case .server(let s): return s
        }
    }
}

// MARK: - Client

/// Talks to Kitted's AI server (see server/), which holds the Gemini key, picks the model and counts usage.
/// Successful replies are Google's, passed through as they came.
struct GeminiClient {
    private static var base: String {
        #if DEBUG
        if let override = ProcessInfo.processInfo.environment["KITTED_API_BASE"] { return override }
        #endif
        return ServerConfig.baseURL
    }

    static var privacyPolicyURL: URL? { URL(string: "\(base)/privacy") }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 150
        c.timeoutIntervalForResource = 240
        c.waitsForConnectivity = false
        #if DEBUG
        if MockGeminiProtocol.scenario != nil { c.protocolClasses = [MockGeminiProtocol.self] }
        #endif
        return URLSession(configuration: c)
    }()

    // MARK: Image edit

    /// Sends the photo and instruction, returns image bytes.
    func editImage(jpeg: Data, prompt: String, aspect: String, size: String) async throws -> (data: Data, model: String, usage: Usage?, credits: Int) {
        let params: [String: Any] = ["prompt": String(prompt.prefix(6000)), "aspect": aspect, "size": size]
        var body = try JSONSerialization.data(withJSONObject: params)
        body.append(0x0A)
        body.append(jpeg)
        let reply = try await send("v1/render", body: body, contentType: "application/octet-stream")
        return (try Self.extractImage(from: reply.json),
                reply.http.value(forHTTPHeaderField: "x-kitted-model") ?? "",
                Usage(headers: reply.http),
                reply.http.value(forHTTPHeaderField: "x-kitted-credits").flatMap { Int($0) } ?? 1)
    }

    /// The app threw away a render the server already counted, so this asks for it back.
    /// The server limits how many, and returns the new count either way.
    func giveBack(credits: Int) async -> Usage? {
        guard let body = try? JSONSerialization.data(withJSONObject: ["credits": credits]),
              let reply = try? await send("v1/giveback", body: body, contentType: "application/json") else { return nil }
        return Usage(json: reply.json)
    }

    // MARK: Text as JSON

    /// Asks a cheap text model for JSON. An image can be attached for context.
    func jsonReply(system: String, user: String, imageJPEG: Data? = nil) async throws -> [String: Any] {
        var params: [String: Any] = ["system": String(system.prefix(5000)), "user": String(user.suffix(12000))]
        if let imageJPEG { params["image"] = imageJPEG.base64EncodedString() }
        let reply = try await send("v1/text", body: try JSONSerialization.data(withJSONObject: params), contentType: "application/json")
        guard let obj = Self.parseJSONObject(Self.extractText(from: reply.json)) else { throw AIError.server("Unreadable reply.") }
        return obj
    }

    // MARK: Usage

    func usage() async throws -> Usage {
        let reply = try await send("v1/status")
        guard let usage = Usage(json: reply.json) else { throw AIError.server("Unreadable reply.") }
        return usage
    }

    // MARK: HTTP

    private func send(_ path: String, body: Data? = nil, contentType: String? = nil) async throws -> (json: [String: Any], http: HTTPURLResponse) {
        guard let url = URL(string: "\(Self.base)/\(path)") else { throw AIError.server("Bad URL.") }
        var req = URLRequest(url: url)
        req.httpMethod = body == nil ? "GET" : "POST"
        req.httpBody = body
        if let contentType { req.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        req.setValue(DeviceIdentity.header, forHTTPHeaderField: "X-Kitted-Device")
        if let proof = await Subscription.proof() { req.setValue(proof, forHTTPHeaderField: "X-Kitted-Entitlement") }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await Self.session.data(for: req)
        } catch {
            throw AIError.network
        }
        let http = response as? HTTPURLResponse
        let code = http?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if (200..<300).contains(code), let obj, let http { return (obj, http) }
        throw Self.mapError(code: code, json: obj)
    }

    static func mapError(code: Int, json: [String: Any]?) -> AIError {
        switch json?["error"] as? String {
        case "limit":
            if let json, let usage = Usage(json: json) { return .limit(usage) }
            return .server("You're out of renders.")
        case "paused": return .paused
        case "ai_down": return .down
        case "slow_down": return .rateLimited
        case "too_big": return .server("That photo is too big. Try a smaller one.")
        case "bad_device": return .server("This copy of Kitted couldn't be verified. Update the app and try again.")
        default: return .server(code >= 500 || code == 0 ? "The AI is busy. Try again." : "Something went wrong. Try again.")
        }
    }

    // MARK: Parsing. Tolerant of both API shapes.

    static func extractImage(from json: [String: Any]) throws -> Data {
        if let b64 = findImageBase64(in: json), let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters), !data.isEmpty {
            return data
        }
        // Blocked by safety?
        if let feedback = json["promptFeedback"] as? [String: Any], let reason = feedback["blockReason"] as? String {
            throw AIError.blocked("The model blocked that request (\(reason.lowercased().replacingOccurrences(of: "_", with: " "))).")
        }
        if let candidates = json["candidates"] as? [[String: Any]], let first = candidates.first,
           let reason = first["finishReason"] as? String, reason != "STOP" {
            if reason.contains("SAFETY") || reason.contains("PROHIBITED") || reason.contains("RECITATION") {
                throw AIError.blocked("The model declined this one. Try describing it differently.")
            }
        }
        let text = extractText(from: json)
        throw AIError.noImage(text.isEmpty ? nil : text)
    }

    /// Walks the reply looking for image bytes: inlineData, inline_data, or a {type:"image", data:...} block.
    /// Skips the draft images the model makes while thinking. Google's final image comes last, so that's searched first.
    static func findImageBase64(in value: Any) -> String? {
        if let dict = value as? [String: Any] {
            if (dict["thought"] as? Bool) == true || (dict["type"] as? String) == "thought" { return nil }
            for key in ["inlineData", "inline_data"] {
                if let blob = dict[key] as? [String: Any], let d = blob["data"] as? String, !d.isEmpty {
                    let mime = (blob["mimeType"] as? String) ?? (blob["mime_type"] as? String) ?? "image/"
                    if mime.hasPrefix("image") { return d }
                }
            }
            if (dict["type"] as? String) == "image", let d = dict["data"] as? String, !d.isEmpty { return d }
            for key in ["candidates", "content", "parts", "steps", "output", "outputs", "output_image"] {
                if let inner = dict[key], let found = findImageBase64(in: inner) { return found }
            }
        } else if let arr = value as? [Any] {
            for item in arr.reversed() {
                if let found = findImageBase64(in: item) { return found }
            }
        }
        return nil
    }

    static func extractText(from value: Any) -> String {
        if let dict = value as? [String: Any] {
            if let t = dict["text"] as? String, (dict["thought"] as? Bool) != true { return t }
            if let t = dict["output_text"] as? String { return t }
            var out = ""
            for key in ["candidates", "content", "parts", "steps", "output", "outputs"] {
                if let inner = dict[key] { out += extractText(from: inner) }
            }
            return out
        } else if let arr = value as? [Any] {
            return arr.map { extractText(from: $0) }.joined()
        }
        return ""
    }

    static func parseJSONObject(_ text: String) -> [String: Any]? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = t.firstIndex(of: "{"), let end = t.lastIndex(of: "}"), start <= end {
            t = String(t[start...end])
        }
        guard let d = t.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    }
}
