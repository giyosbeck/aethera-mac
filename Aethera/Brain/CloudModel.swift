import Foundation

/// Optional cloud tier (owner 2026-11-15): Groq's OpenAI-compatible API with each user's own free key (Settings or
/// onboarding → Keychain). Only for turns that carry nothing private (CloudPolicy). Any failure, a missing key or no
/// first word within `firstWordLimit` → nil, and the local model answers as before.
actor CloudModel {
    static let shared = CloudModel()
    static let keyName = "groq.api_key"
    static let keysPage = URL(string: "https://console.groq.com/keys")!
    static let base = URL(string: "https://api.groq.com/openai/v1")!
    /// Measured from Tashkent 2026-11-15: a whole one-sentence reply in 0.26 s p50, 0.40 s at worst (HQ research/aethera-mac/bulut-modellar.html).
    static let model = "openai/gpt-oss-20b"
    /// No first word by then → the local model takes over (target: first spoken word ≤ 1 s after the user stops).
    static let firstWordLimit: Duration = .milliseconds(1200)
    static let totalLimit: Duration = .seconds(4)

    private let session: URLSession

    init() {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 4
        c.httpMaximumConnectionsPerHost = 2
        session = URLSession(configuration: c)
    }

    /// The user's own key first; a personal build may also carry the developer's (credentials → Info.plist —
    /// scripts/release.sh refuses to ship a build that has one). Never on the main thread (Keychain).
    nonisolated static var key: String? {
        if let own = SecretStore.get(keyName), !own.isEmpty { return own }
        let built = Bundle.main.infoDictionary?["AetheraGroqKey"] as? String
        return built?.isEmpty == false ? built : nil
    }

    nonisolated static var hasOwnKey: Bool { SecretStore.get(keyName)?.isEmpty == false }

    /// Opens the TLS connection ahead of the turn (notch hover / Talk), so the reply doesn't pay the handshake (~0.3 s).
    func warm() async {
        guard let key = Self.key else { return }
        _ = try? await session.data(for: Self.request(path: "models", key: key))
    }

    /// True when Groq accepts the key (Settings / onboarding check before saving).
    static func validate(_ key: String) async -> Bool {
        let r = try? await URLSession.shared.data(for: request(path: "models", key: key))
        return (r?.1 as? HTTPURLResponse)?.statusCode == 200
    }

    /// One short reply, streamed; nil on any problem or when too slow.
    func complete(system: String, user: String, maxTokens: Int, temperature: Double = 0.6) async -> String? {
        guard let key = Self.key else { return nil }
        var req = Self.request(path: "chat/completions", key: key)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: Self.body(system: system, user: user,
                                                                             maxTokens: maxTokens,
                                                                             temperature: temperature))
        let started = Flag()
        let session = self.session
        let work = Task { () -> String? in
            let (bytes, response) = try await session.bytes(for: req)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            var text = ""
            for try await line in bytes.lines {
                guard let piece = Self.delta(fromSSELine: line) else { continue }
                if !piece.isEmpty { started.set() }
                text += piece
            }
            return text
        }
        let watchdog = Task {
            try? await Task.sleep(for: Self.firstWordLimit)
            if !started.isSet { work.cancel(); return }
            try? await Task.sleep(for: Self.totalLimit - Self.firstWordLimit)
            work.cancel()
        }
        let text = try? await work.value
        watchdog.cancel()
        let out = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        return out?.isEmpty == false ? out : nil
    }

    nonisolated static func body(system: String, user: String, maxTokens: Int, temperature: Double = 0.6) -> [String: Any] {
        ["model": model, "stream": true, "max_tokens": maxTokens, "temperature": temperature, "reasoning_effort": "low",
         "messages": [["role": "system", "content": system], ["role": "user", "content": user]]]
    }

    /// The text piece in one server-sent-events line ("data: {…choices[0].delta.content…}"); nil for anything else.
    nonisolated static func delta(fromSSELine line: String) -> String? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard payload != "[DONE]", let data = payload.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choice = (json["choices"] as? [[String: Any]])?.first,
              let delta = choice["delta"] as? [String: Any] else { return nil }
        return delta["content"] as? String ?? ""
    }

    private nonisolated static func request(path: String, key: String) -> URLRequest {
        var r = URLRequest(url: base.appendingPathComponent(path))
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return r
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set() { lock.withLock { value = true } }
        var isSet: Bool { lock.withLock { value } }
    }
}

/// What may leave the Mac (owner 2026-11-15: messages, mail, memory and screen text never do). Pure, so it is tested.
enum CloudPolicy {
    /// Action results whose facts hold nothing private: no message or mail text, contacts, files, screen, memory,
    /// calendar, clipboard, Wi-Fi name or app list.
    static let phraseTools: Set<Tool> = [.timerSet, .weather, .volumeSet, .appControl, .windowControl, .musicControl,
                                         .browserOpen, .webSearch, .screenshot]

    static func mayPhrase(_ tool: Tool) -> Bool { phraseTools.contains(tool) }

    /// A free question goes out alone (with the time and city) — only when it needs nothing from the user's memory,
    /// the conversation so far, Aethera's own facts or the user's things.
    static func mayAnswer(relevantMemories: Int, followUp: Bool, aboutAethera: Bool, aboutOwnStuff: Bool) -> Bool {
        relevantMemories == 0 && !followUp && !aboutAethera && !aboutOwnStuff
    }
}

extension CommandBrain {
    /// An action's result said by the cloud model; nil → `phrase` locally. PREVIOUS is never sent (it may hold a
    /// message read aloud), so a repeat of it is checked here instead.
    func cloudPhrase(_ facts: String, userSaid: String, previous: String, language: SpokenLanguage) async -> String? {
        // Numbers stay digits ("5", not "пять"): the fact check below compares them, and a spelled-out number sent
        // every timer result back to the slow local model (self-test 2026-11-15).
        let user = "FACTS: \(facts)\nUSER SAID: \(userSaid)\nPREVIOUS: -"
        let system = RouterPrompt.phraseSystem(language: language)
            + "\nNumbers are always written as digits, exactly as in FACTS (5, never five / пять)."
        // gpt-oss thinks first and those tokens count: 60 left the sentence empty or cut (2026-11-15). The spoken
        // length is held by the prompt (one sentence) and the fact check, not by this cap.
        guard let raw = await CloudModel.shared.complete(system: system, user: user, maxTokens: 400,
                                                         temperature: 0.3) else { return nil }
        let text = Self.clean(raw)
        guard Self.keepsFacts(text, of: facts), !Self.needsTranslation(text, to: language),
              Speculator.key(text) != Speculator.key(previous) else { return nil }
        return text
    }

    /// A general question answered by the cloud model, with only the time and place as context; nil → local.
    func cloudAnswer(_ question: String, language: SpokenLanguage, place: String) async -> String? {
        let user = "[\(place)]\n\(question)"
        guard let raw = await CloudModel.shared.complete(system: RouterPrompt.answerSystem(language: language),
                                                         user: user, maxTokens: 500) else { return nil }
        // Markdown is read aloud by the voice ("*War and Peace*", self-test 2026-11-15): plain text only.
        let text = Self.cleanAnswer(raw.replacingOccurrences(of: #"[*_`#]"#, with: "", options: .regularExpression))
        return text.isEmpty || Self.needsTranslation(text, to: language) ? nil : text
    }
}
