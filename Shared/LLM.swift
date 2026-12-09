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
    // Short on purpose: the prompt is re-sent on every commit, so
    // its length is latency. Same contract, fewer input tokens.
    static let systemPrompt = """
    输入法联想引擎：根据上文预测紧接着的下一个词。只输出 JSON 字符串数组，如 ["明天","下午"]。最多5个，每词≤6字，按可能性排序，不重复，不含上文结尾已有的词，无标点，不解释。无法预测输出 []。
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
            var request = URLRequest(url: url, timeoutInterval: 6)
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
                "temperature": 0.1,
                "max_tokens": 32,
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

    /// One-tap correction of already-typed text: fix typos and
    /// punctuation only, keep wording and tone.
    static func correct(text: String, config: LLMConfig) async throws -> String {
        var base = config.baseURL.trimmingCharacters(in: .whitespaces)
        while base.hasSuffix("/") { base.removeLast() }
        let endpoint = base.hasSuffix("/chat/completions")
            ? base : base + "/chat/completions"
        guard let url = URL(string: endpoint) else { throw LLMError.badURL }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let key = config.apiKey.trimmingCharacters(in: .whitespaces)
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        var body: [String: Any] = [
            "model": config.model.trimmingCharacters(in: .whitespaces),
            "messages": [
                ["role": "system", "content": "你是输入法纠错引擎。只修正错别字、同音字错误和明显标点错误，不改写、不润色、不增删内容，保持原意和语气。只输出修正后的全文，不要解释。"],
                ["role": "user", "content": text]
            ],
            "temperature": 0.1,
            "stream": false
        ]
        if url.host?.contains("kado.so") == true {
            body["safety_identifier"] = safetyIdentifier()
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw LLMError.http(http.statusCode, "")
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = object["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String,
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LLMError.empty
        }
        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Most likely sentence for a full-pinyin string, used when the
    /// local dictionary segmentation cannot know phrases like
    /// 白日依山尽.
    static func sentence(pinyin: String, config: LLMConfig) async throws -> String {
        var base = config.baseURL.trimmingCharacters(in: .whitespaces)
        while base.hasSuffix("/") { base.removeLast() }
        let endpoint = base.hasSuffix("/chat/completions")
            ? base : base + "/chat/completions"
        guard let url = URL(string: endpoint) else { throw LLMError.badURL }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let key = config.apiKey.trimmingCharacters(in: .whitespaces)
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        var body: [String: Any] = [
            "model": config.model.trimmingCharacters(in: .whitespaces),
            "messages": [
                ["role": "system", "content": "你是输入法整句引擎。根据拼音给出最可能的一句中文，优先常用语、成语、诗句。只输出这句中文，不要标点，不要解释。"],
                ["role": "user", "content": pinyin]
            ],
            "temperature": 0.1,
            "max_tokens": 60,
            "stream": false
        ]
        if url.host?.contains("kado.so") == true {
            body["safety_identifier"] = safetyIdentifier()
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw LLMError.http(http.statusCode, "")
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = object["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw LLMError.empty
        }
        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Streaming prediction: each word is handed over as soon as its
    /// closing quote arrives, so the first suggestion is usable long
    /// before the model finishes. Thinking is disabled where the
    /// provider supports it; a 400 falls back to plain predict().
    static func predictStream(context: String, config: LLMConfig,
                              onWord: @escaping (String) -> Void) async throws -> [String] {
        var base = config.baseURL.trimmingCharacters(in: .whitespaces)
        while base.hasSuffix("/") { base.removeLast() }
        let endpoint = base.hasSuffix("/chat/completions")
            ? base : base + "/chat/completions"
        guard let url = URL(string: endpoint),
              url.scheme == "https" || url.scheme == "http" else {
            throw LLMError.badURL
        }
        var request = URLRequest(url: url, timeoutInterval: 6)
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
            "temperature": 0.1,
            "max_tokens": 32,
            "stream": true,
            // No thinking: association needs reflexes, not reasoning.
            "reasoning_effort": "minimal",
            "enable_thinking": false,
            "thinking": ["type": "disabled"]
        ]
        if url.host?.contains("kado.so") == true {
            body["safety_identifier"] = safetyIdentifier()
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            // 400 = provider rejected stream/no-think params: plain
            // fallback. Other errors would just fail twice, slower.
            guard http.statusCode == 400 else {
                throw LLMError.http(http.statusCode, "")
            }
            let suggestions = try await predict(context: context, config: config)
            suggestions.forEach(onWord)
            return suggestions
        }
        var accumulated = ""
        var emitted: [String] = []
        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { break }
            guard let data = payload.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data)
                    as? [String: Any],
                  let choices = object["choices"] as? [[String: Any]],
                  let delta = choices.first?["delta"] as? [String: Any],
                  let piece = delta["content"] as? String else { continue }
            accumulated += piece
            // Emit every completed quoted word in the JSON array so far.
            let words = accumulated
                .components(separatedBy: "\"")
                .enumerated()
                .filter { $0.offset % 2 == 1 }
                .map { $0.element }
            // Last fragment may be an unfinished word; only emit words
            // whose closing quote has arrived (odd index with a
            // following separator present in the raw text).
            let completeCount = accumulated.filter { $0 == "\"" }.count / 2
            for raw in words.prefix(completeCount) {
                guard emitted.count < 5,
                      let word = clean([raw]).first,
                      !emitted.contains(word) else { continue }
                emitted.append(word)
                onWord(word)
            }
        }
        if emitted.isEmpty {
            let suggestions = parse(accumulated)
            suggestions.forEach(onWord)
            return suggestions
        }
        return emitted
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
        let junk = CharacterSet(charactersIn: "，。！？、；：,.!?;:\"'[]()（）《》…—· ")
        return items
            .map { $0.trimmingCharacters(in: junk) }
            .filter {
                !$0.isEmpty && $0.count <= 6
                    && $0.rangeOfCharacter(from: junk) == nil
                    && seen.insert($0).inserted
            }
            .prefix(5)
            .map { $0 }
    }
}
