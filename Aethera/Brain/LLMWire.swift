import Foundation

/// Request bodies, stream events and errors of the two wire formats. Pure, so every shape is unit-tested.
enum LLMWire {
    static let anthropicVersion = "2026-10-21"

    /// Request shapes tried in order: the leanest-for-speed first, and on a 400 the next one. Models differ in what
    /// they accept (thinking off, effort, max_completion_tokens…) and the list changes faster than a release; the shape
    /// that worked is remembered per model (LLMClient). No temperature: the 2026-10-21 Messages API and reasoning
    /// models reject it.
    static func shapes(_ wire: LLMProvider.Wire) -> Int { 4 }

    static func body(wire: LLMProvider.Wire, model: String, system: String, user: String, maxTokens: Int,
                     shape: Int) -> [String: Any] {
        // Reasoning tokens count against the cap on many models; the spoken length is held by the prompt and by
        // stopping the stream, not by a tight cap.
        let cap = max(1024, maxTokens)
        switch wire {
        case .anthropic:
            let cached: [[String: Any]] = [["type": "text", "text": system, "cache_control": ["type": "ephemeral"]]]
            var b: [String: Any] = ["model": model, "max_tokens": cap, "stream": true, "system": LLMUsage.shared.caches ? cached : system,
                                    "messages": [["role": "user", "content": user]]]
            switch shape {
            case 0: b["thinking"] = ["type": "disabled"]; b["output_config"] = ["effort": "low"]  // Haiku 5.5, Opus 5
            // Sonnet 5.5, the default: medium effort (owner 2026-12-15), thinking still off for the voice's speed.
            case 1: b["thinking"] = ["type": "between_tools"]; b["output_config"] = ["effort": "medium"]
            case 2: b["output_config"] = ["effort": "low"]  // Opus 5.5: thinking can't be turned off
            default: break  // older models: no effort
            }
            return b
        case .openai:
            var b: [String: Any] = ["model": model, "stream": true,
                                    "messages": [["role": "system", "content": system], ["role": "user", "content": user]]]
            switch shape {
            case 0: b["max_completion_tokens"] = cap; b["reasoning_effort"] = "low"
            case 1: b["max_completion_tokens"] = cap
            case 2: b["max_tokens"] = cap
            default: break
            }
            return b
        }
    }

    static func request(_ config: LLMConfig, path: String) -> URLRequest {
        var r = URLRequest(url: config.base.appendingPathComponent(path))
        switch config.provider.wire {
        case .anthropic:
            r.setValue(config.key, forHTTPHeaderField: "x-api-key")
            r.setValue(anthropicVersion, forHTTPHeaderField: "anthropic-version")
        case .openai:
            if !config.key.isEmpty { r.setValue("Bearer \(config.key)", forHTTPHeaderField: "Authorization") }
        }
        return r
    }

    static func chatPath(_ wire: LLMProvider.Wire) -> String { wire == .anthropic ? "messages" : "chat/completions" }

    enum Event: Equatable {
        case text(String), refused, failed(LLMError), ignore
    }

    /// One line of a server-sent-events stream.
    static func event(fromSSELine line: String, wire: LLMProvider.Wire) -> Event {
        guard line.hasPrefix("data:") else { return .ignore }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard payload != "[DONE]", let json = object(payload.data(using: .utf8)) else { return .ignore }
        if let failure = failure(in: json) { return .failed(failure) }
        switch wire {
        case .anthropic:
            switch json["type"] as? String {
            case "content_block_delta":
                let delta = json["delta"] as? [String: Any]
                return delta?["type"] as? String == "text_delta" ? .text(delta?["text"] as? String ?? "") : .ignore
            case "message_delta":
                return (json["delta"] as? [String: Any])?["stop_reason"] as? String == "refusal" ? .refused : .ignore
            default: return .ignore
            }
        case .openai:
            guard let choice = (json["choices"] as? [[String: Any]])?.first else { return .ignore }
            if choice["finish_reason"] as? String == "content_filter" { return .refused }
            return ((choice["delta"] as? [String: Any])?["content"] as? String).map(Event.text) ?? .ignore
        }
    }

    /// A non-200 answer → what to tell the user.
    static func error(status: Int, body: Data) -> LLMError {
        let json = object(body)
        let detail = json.flatMap(failure) ?? .rejected("")
        switch status {
        case 401, 403: return status == 403 && detail != .unauthorized ? detail : .unauthorized
        case 402: return .noCredit
        case 404: return .unknownModel
        case 408, 504: return .timeout
        case 429: return detail == .noCredit ? .noCredit : .rateLimited
        case 400...499: return detail
        default: return .server(status)
        }
    }

    /// A 400 that names a request field the ladder varies (thinking, effort, token limit…): worth trying the next
    /// shape. Anything else — a long prompt, a region block — is final, so it isn't sent three more times.
    static func shapeProblem(_ e: LLMError) -> Bool {
        guard case .rejected(let message) = e else { return false }
        let m = message.lowercased()
        return m.isEmpty || ["thinking", "effort", "reasoning", "output_config", "max_tokens", "max_completion_tokens",
                             "parameter", "unsupported", "not supported", "unrecognized", "extra inputs",
                             "unknown field", "unknown name", "invalid field"].contains { m.contains($0) }
    }

    /// The error inside a body or stream event, in either format (Gemini wraps it in an array).
    private static func failure(in json: [String: Any]) -> LLMError? {
        guard let e = json["error"] as? [String: Any] else { return nil }
        let kind = "\(e["type"] ?? "") \(e["code"] ?? "") \(e["status"] ?? "")".lowercased()
        let message = e["message"] as? String ?? ""
        let lower = message.lowercased()
        if kind.contains("insufficient_quota") || kind.contains("billing") || lower.contains("credit balance")
            || lower.contains("exceeded your current quota") { return .noCredit }
        // Gemini's OpenAI endpoint answers a bad key with 400 INVALID_ARGUMENT "API key not valid".
        if kind.contains("authentication") || kind.contains("invalid_api_key") || kind.contains("permission")
            || lower.contains("api key not valid") || lower.contains("api_key_invalid") { return .unauthorized }
        if kind.contains("not_found") || lower.contains("model_not_found") { return .unknownModel }
        if kind.contains("overloaded") { return .server(529) }
        if kind.contains("rate_limit") { return .rateLimited }
        return .rejected(String(message.prefix(200)))
    }

    private static func object(_ data: Data?) -> [String: Any]? {
        guard let data, let any = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return any as? [String: Any] ?? (any as? [Any])?.first as? [String: Any]
    }

    /// The chat models in a `GET /models` answer, newest-looking first; speech, image and embedding models left out.
    static func modelIDs(from data: Data) -> [String] {
        guard let list = object(data)?["data"] as? [[String: Any]] else { return [] }
        let skip = ["embed", "tts", "whisper", "dall-e", "image", "audio", "moderation", "realtime", "transcribe",
                    "guard", "imagen", "veo", "aqa", "babbage", "davinci", "search", "computer-use", "omni-"]
        return list.compactMap { $0["id"] as? String }
            .filter { id in !skip.contains { id.lowercased().contains($0) } }
            .sorted { $0.localizedStandardCompare($1) == .orderedDescending }
    }

    /// The first complete JSON object in a reply — the model may wrap it in a code fence or a sentence.
    static func jsonObject(in text: String) -> String? {
        guard let start = text.firstIndex(of: "{") else { return nil }
        var depth = 0, inString = false, escaped = false
        for i in text[start...].indices {
            let c = text[i]
            if inString {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                continue
            }
            switch c {
            case "\"": inString = true
            case "{": depth += 1
            case "}":
                depth -= 1
                if depth == 0 { return String(text[start...i]) }
            default: break
            }
        }
        return nil
    }
}
