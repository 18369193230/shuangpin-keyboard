import CryptoKit
import Foundation

/// Large-model next-word association configuration, shared between the
/// host app and the keyboard extension through the App Group.
struct LLMConfig {
    var enabled = false
    var baseURL = ""
    var apiKey = ""
    var model = ""

    var isReady: Bool {
        enabled
            && !baseURL.trimmingCharacters(in: .whitespaces).isEmpty
            && !model.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Sideload re-signing (BariStore) may substitute the App Group id,
    /// so discover the group actually granted to this process from its
    /// own entitlements instead of trusting the hardcoded name. The app
    /// and keyboard get the same substituted id, so they still meet.
    static let groupID: String = {
        typealias CreateFromSelf = @convention(c) (CFAllocator?) -> CFTypeRef?
        typealias CopyEntitlement = @convention(c) (
            CFTypeRef, CFString, UnsafeMutablePointer<CFError?>?) -> CFTypeRef?
        let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
        if let createSym = dlsym(rtldDefault, "SecTaskCreateFromSelf"),
           let copySym = dlsym(rtldDefault, "SecTaskCopyValueForEntitlement") {
            let create = unsafeBitCast(createSym, to: CreateFromSelf.self)
            let copy = unsafeBitCast(copySym, to: CopyEntitlement.self)
            if let task = create(nil),
               let value = copy(task,
                                "com.apple.security.application-groups" as CFString,
                                nil),
               let groups = value as? [String],
               let first = groups.first, !first.isEmpty {
                return first
            }
        }
        return "group.com.bianyuan.shuangpin"
    }()

    private static var shared: UserDefaults {
        UserDefaults(suiteName: groupID) ?? .standard
    }

    /// Clipboard transfer fallback if the App Group still does not meet:
    /// app copies this JSON, keyboard imports it from the pasteboard.
    func exportJSON() -> String {
        let object: [String: Any] = [
            "shuangpin_llm_config": 1, "enabled": enabled,
            "baseURL": baseURL, "apiKey": apiKey, "model": model]
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return "" }
        return text
    }

    @discardableResult
    static func importJSON(_ text: String) -> Bool {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any],
              object["shuangpin_llm_config"] != nil else { return false }
        var config = LLMConfig()
        config.enabled = object["enabled"] as? Bool ?? true
        config.baseURL = object["baseURL"] as? String ?? ""
        config.apiKey = object["apiKey"] as? String ?? ""
        config.model = object["model"] as? String ?? ""
        guard !config.baseURL.isEmpty, !config.model.isEmpty else { return false }
        config.save()
        return true
    }

    static func load() -> LLMConfig {
        func read(_ defaults: UserDefaults) -> LLMConfig {
            LLMConfig(
                enabled: defaults.bool(forKey: "llm_enabled"),
                baseURL: defaults.string(forKey: "llm_base_url") ?? "",
                apiKey: defaults.string(forKey: "llm_api_key") ?? "",
                model: defaults.string(forKey: "llm_model") ?? "")
        }
        let fromShared = read(shared)
        if !fromShared.baseURL.isEmpty || !fromShared.model.isEmpty {
            return fromShared
        }
        // Fallback: config saved inside the keyboard itself, in case the
        // App Group container is unavailable after sideload re-signing.
        return read(.standard)
    }

    func save() {
        for defaults in [Self.shared, UserDefaults.standard] {
            defaults.set(enabled, forKey: "llm_enabled")
            defaults.set(baseURL, forKey: "llm_base_url")
            defaults.set(apiKey, forKey: "llm_api_key")
            defaults.set(model, forKey: "llm_model")
        }
    }
}

enum LLMError: LocalizedError {
    case badURL
    case http(Int, String)
    case empty

    var errorDescription: String? {
        switch self {
        case .badURL: return "接口地址不对"
        case .http(let code, let body): return "请求失败（\(code)）\(body)"
        case .empty: return "模型没有返回联想词"
        }
    }
}

enum LLMClient {
    /// Role lock: the model is an input-method association engine, not a
    /// chat assistant. Short, strict output keeps it fast and on-task.
    static let systemPrompt = """
    你是一名输入法联想引擎工程师。你的唯一职责：根据用户已经输入的上文，预测紧接着最可能输入的下一个词或短语。
    你不是聊天助手：不回答问题，不解释，不续写整句，不发散联想，不输出标点符号。
    只输出一个 JSON 字符串数组，例如 ["明天","下午","晚上"]。最多 8 个，每个不超过 8 个汉字，按可能性从高到低排序，不要重复，不要包含上文结尾已有的词。无法预测时输出 []。
    """

    /// Fetch the model list from an OpenAI-compatible /models endpoint.
    static func fetchModels(config: LLMConfig) async throws -> [String] {
        var base = config.baseURL.trimmingCharacters(in: .whitespaces)
        while base.hasSuffix("/") { base.removeLast() }
        if base.hasSuffix("/chat/completions") {
            base = String(base.dropLast("/chat/completions".count))
        }
        guard let url = URL(string: base + "/models"),
              url.scheme == "https" || url.scheme == "http" else {
            throw LLMError.badURL
        }
        var request = URLRequest(url: url, timeoutInterval: 15)
        let key = config.apiKey.trimmingCharacters(in: .whitespaces)
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw LLMError.http(http.statusCode, String(text.prefix(120)))
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = object["data"] as? [[String: Any]] else {
            throw LLMError.empty
        }
        let models = items.compactMap { $0["id"] as? String }
            .filter { !$0.isEmpty }
            .sorted()
        if models.isEmpty { throw LLMError.empty }
        return models
    }

    static func predict(context: String, config: LLMConfig) async throws -> [String] {
        var base = config.baseURL.trimmingCharacters(in: .whitespaces)
        while base.hasSuffix("/") { base.removeLast() }
        let endpoint = base.hasSuffix("/chat/completions")
            ? base : base + "/chat/completions"
        guard let url = URL(string: endpoint),
              url.scheme == "https" || url.scheme == "http" else {
            throw LLMError.badURL
        }
        func send(includeSafetyID: Bool) async throws -> (Data, URLResponse) {
            var request = URLRequest(url: url, timeoutInterval: 8)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let key = config.apiKey.trimmingCharacters(in: .whitespaces)
            if !key.isEmpty {
                request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            }
            var body: [String: Any] = [
                "model": config.model.trimmingCharacters(in: .whitespaces),
                "messages": [
                    ["role": "system", "content": systemPrompt],
                    ["role": "user", "content": "上文：\(context)"]
                ],
                "temperature": 0.2,
                "max_tokens": 80,
                "stream": false
            ]
            if includeSafetyID {
                body["safety_identifier"] = safetyIdentifier()
            }
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            return try await URLSession.shared.data(for: request)
        }
        // Kado requires a stable anonymous safety_identifier on every
        // request; other providers get it only if they ask for it.
        var (data, response) = try await send(
            includeSafetyID: url.host?.contains("kado.so") == true)
        if let http = response as? HTTPURLResponse, http.statusCode == 400,
           String(data: data, encoding: .utf8)?.contains("safety_identifier") == true {
            (data, response) = try await send(includeSafetyID: true)
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw LLMError.http(http.statusCode, String(text.prefix(200)))
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = object["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw LLMError.empty
        }
        let suggestions = parse(content)
        if suggestions.isEmpty { throw LLMError.empty }
        return suggestions
    }

    /// Stable anonymous ID for providers that require safety_identifier:
    /// SHA-256 of a random per-install UUID, no personal information.
    private static func safetyIdentifier() -> String {
        let defaults = UserDefaults(suiteName: LLMConfig.groupID)
            ?? .standard
        var seed = defaults.string(forKey: "llm_safety_seed") ?? ""
        if seed.isEmpty {
            seed = UUID().uuidString
            defaults.set(seed, forKey: "llm_safety_seed")
            UserDefaults.standard.set(seed, forKey: "llm_safety_seed")
        }
        return SHA256.hash(data: Data(seed.utf8))
            .map { String(format: "%02x", $0) }.joined()
    }

    private static func parse(_ content: String) -> [String] {
        if let start = content.firstIndex(of: "["),
           let end = content.lastIndex(of: "]"), start < end,
           let data = String(content[start...end]).data(using: .utf8),
           let array = try? JSONSerialization.jsonObject(with: data) as? [String] {
            return clean(array)
        }
        let parts = content
            .components(separatedBy: CharacterSet(charactersIn: "\n,，、"))
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'[]")) }
        return clean(parts)
    }

    private static func clean(_ items: [String]) -> [String] {
        var seen = Set<String>()
        return items
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.count <= 8 && seen.insert($0).inserted }
            .prefix(8)
            .map { $0 }
    }
}
