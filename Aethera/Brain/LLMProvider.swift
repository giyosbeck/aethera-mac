import Foundation

/// The AI service Aethera thinks with (owner 2026-12-14: the local Qwen 2B/4B are gone; the user connects any API in
/// Settings → AI or in onboarding). Two wire formats cover them all: Anthropic Messages, and the OpenAI-compatible
/// chat/completions that OpenAI, Gemini, Groq, OpenRouter, LM Studio and Ollama all speak.
enum LLMProvider: String, CaseIterable, Identifiable, Sendable {
    case anthropic, openai, gemini, groq, custom

    enum Wire: Sendable { case anthropic, openai }

    var id: String { rawValue }
    var wire: Wire { self == .anthropic ? .anthropic : .openai }

    var title: String {
        switch self {
        case .anthropic: "Claude (Anthropic)"
        case .openai: "ChatGPT (OpenAI)"
        case .gemini: "Gemini (Google)"
        case .groq: "Groq"
        case .custom: String(localized: "Other (OpenAI-compatible)")
        }
    }

    var defaultBase: URL? {
        switch self {
        case .anthropic: URL(string: "https://api.anthropic.com/v1")
        case .openai: URL(string: "https://api.openai.com/v1")
        case .gemini: URL(string: "https://generativelanguage.googleapis.com/v1beta/openai")
        case .groq: URL(string: "https://api.groq.com/openai/v1")
        case .custom: nil
        }
    }

    var keysPage: URL? {
        switch self {
        case .anthropic: URL(string: "https://console.anthropic.com/settings/keys")
        case .openai: URL(string: "https://platform.openai.com/api-keys")
        case .gemini: URL(string: "https://aistudio.google.com/apikey")
        case .groq: URL(string: "https://console.groq.com/keys")
        case .custom: nil
        }
    }

    /// What a key of this provider starts with (the Save button waits for it); empty = anything.
    var keyPrefix: String {
        switch self {
        case .anthropic: "sk-ant-"
        case .openai: "sk-"
        case .groq: "gsk_"
        case .gemini, .custom: ""
        }
    }

    /// Picked from the provider's own model list when the user hasn't chosen: the first id that contains one of these,
    /// in this order. Nothing matches → the user picks. Claude: Sonnet 5.5, never Opus by itself (owner 2026-12-15:
    /// "Sonnet 5.5 medium is enough" — Opus costs twice as much); anyone can still pick Opus in Settings → AI.
    var preferredModels: [String] {
        switch self {
        case .anthropic: ["claude-sonnet-5-5", "claude-sonnet", "claude-haiku"]
        case .openai: ["gpt-5-mini", "gpt-5", "gpt-4.1-mini", "gpt-4o-mini"]
        case .gemini: ["gemini-2.5-flash", "flash"]
        case .groq: ["openai/gpt-oss-20b", "gpt-oss", "llama"]
        case .custom: []
        }
    }

    /// Used before the user picks one: only where the id is known to exist (the others wait for the model list).
    var defaultModel: String? {
        switch self {
        case .anthropic: "claude-sonnet-5-5"
        case .groq: "openai/gpt-oss-20b"
        default: nil
        }
    }

    /// The key a personal build may carry (credentials → Info.plist, scripts/build.sh); release.sh refuses to ship one.
    var builtInKeyName: String? {
        switch self {
        case .anthropic: "AetheraAnthropicKey"
        case .groq: "AetheraGroqKey"
        default: nil
        }
    }
}

/// Where the requests go: provider, model, base URL and key. Settings keep the choice in UserDefaults and the key in the
/// Keychain (`SecretStore`), one key per provider so switching back and forth keeps both.
struct LLMConfig: Sendable, Equatable {
    let provider: LLMProvider
    let model: String
    let base: URL
    /// Empty only for a custom server that needs none (LM Studio, Ollama on this Mac).
    let key: String

    /// Posted when the user changes the AI in Settings or onboarding.
    static let changed = Notification.Name("uz.aethera.llmChanged")
    static let providerDefault = "llm.provider"
    static let baseDefault = "llm.baseURL"
    /// The Groq key of the old cloud tier (2026-11-15); still read, so nobody has to paste it again.
    static let legacyGroqKey = "groq.api_key"

    static func modelDefault(_ p: LLMProvider) -> String { "llm.model.\(p.rawValue)" }
    /// A custom server's key belongs to that server (host and port): changing the address never sends the old key
    /// to the new one.
    nonisolated static func keyName(_ p: LLMProvider, base: URL? = nil) -> String {
        guard p == .custom else { return "llm.key.\(p.rawValue)" }
        return "llm.key.custom.\(base?.scheme ?? "")://\(base?.host ?? "")" + (base?.port.map { ":\($0)" } ?? "")
    }

    /// The AI in use, or nil when none is connected. Reads the Keychain: never on the main thread.
    /// AETHERA_LLM_PROVIDER / AETHERA_LLM_MODEL override the choice for self-tests.
    nonisolated static func current(defaults: UserDefaults = .standard,
                                    env: [String: String] = ProcessInfo.processInfo.environment) -> LLMConfig? {
        guard let provider = chosenProvider(defaults: defaults, env: env),
              let base = base(for: provider, defaults: defaults),
              let model = model(for: provider, defaults: defaults, env: env) else { return nil }
        guard let key = key(for: provider, base: base) ?? (provider == .custom ? "" : nil) else { return nil }
        return LLMConfig(provider: provider, model: model, base: base, key: key)
    }

    /// The chosen provider; with no choice yet, the one whose key is built into this copy (a personal build). A Groq
    /// key saved for the old cloud tier never picks Groq by itself: that tier promised messages, mail and the screen
    /// stay on the Mac, so sending them now needs the user's own choice in Settings → AI.
    nonisolated static func chosenProvider(defaults: UserDefaults = .standard,
                                           env: [String: String] = ProcessInfo.processInfo.environment) -> LLMProvider? {
        if let p = env["AETHERA_LLM_PROVIDER"].flatMap(LLMProvider.init(rawValue:)) { return p }
        if let p = defaults.string(forKey: providerDefault).flatMap(LLMProvider.init(rawValue:)) { return p }
        return [LLMProvider.anthropic, .groq].first { builtInKey($0) != nil }
    }

    nonisolated static func model(for provider: LLMProvider, defaults: UserDefaults = .standard,
                                  env: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        let m = env["AETHERA_LLM_MODEL"] ?? defaults.string(forKey: modelDefault(provider)) ?? provider.defaultModel
        return m?.isEmpty == false ? m : nil
    }

    /// A custom server's address is saved only after it answered a check, so the saved one is a working one.
    nonisolated static func base(for provider: LLMProvider, defaults: UserDefaults = .standard) -> URL? {
        guard provider == .custom else { return provider.defaultBase }
        return defaults.string(forKey: baseDefault).flatMap(parseBase)
    }

    /// An https address, or plain http only on this Mac (LM Studio, Ollama) — a key never travels a network in
    /// clear text, not even the local one.
    nonisolated static func parseBase(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: trimmed), let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        if url.scheme == "https" { return url }
        let local = ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
        return url.scheme == "http" && local ? url : nil
    }

    /// The user's own key first, then the old Groq key, then a key built into this copy.
    nonisolated static func key(for provider: LLMProvider, defaults: UserDefaults = .standard) -> String? {
        key(for: provider, base: base(for: provider, defaults: defaults))
    }

    nonisolated static func key(for provider: LLMProvider, base: URL?) -> String? {
        ownKey(for: provider, base: base) ?? builtInKey(provider)
    }

    nonisolated static func ownKey(for provider: LLMProvider, defaults: UserDefaults = .standard) -> String? {
        ownKey(for: provider, base: base(for: provider, defaults: defaults))
    }

    nonisolated static func ownKey(for provider: LLMProvider, base: URL?) -> String? {
        if provider == .custom, base == nil { return nil }
        if let own = SecretStore.get(keyName(provider, base: base)), !own.isEmpty { return own }
        if provider == .groq, let old = SecretStore.get(legacyGroqKey), !old.isEmpty { return old }
        return nil
    }

    nonisolated static func builtInKey(_ provider: LLMProvider) -> String? {
        let built = provider.builtInKeyName.flatMap { Bundle.main.infoDictionary?[$0] as? String }
        return built?.isEmpty == false ? built : nil
    }

    /// The model the user hasn't picked yet: the first id in the provider's list matching its preferences.
    nonisolated static func preferred(in ids: [String], for provider: LLMProvider) -> String? {
        for want in provider.preferredModels {
            if let exact = ids.first(where: { $0 == want }) { return exact }
            if let near = ids.first(where: { $0.contains(want) }) { return near }
        }
        return nil
    }
}

/// What went wrong with a request, in words the Settings page and the voice can use.
enum LLMError: Error, Equatable, Sendable {
    case notConnected, unauthorized, noCredit, rateLimited, unknownModel, refused, timeout, offline, empty
    case rejected(String)
    case server(Int)

    /// Shown under the key field in Settings and onboarding.
    var message: String {
        switch self {
        case .notConnected: String(localized: "No AI connected yet.")
        case .unauthorized: String(localized: "The service didn't accept this key — copy it again.")
        case .noCredit: String(localized: "The account has no credit left — add some in the provider's billing page.")
        case .rateLimited: String(localized: "Too many requests right now — try again in a minute.")
        case .unknownModel: String(localized: "This model isn't available for your key — pick another.")
        case .refused: String(localized: "The AI declined this request.")
        case .timeout: String(localized: "The AI took too long to answer.")
        case .offline: String(localized: "Can't reach the service — check the internet or the address.")
        case .empty: String(localized: "The AI sent an empty reply.")
        case .rejected(let why): why.isEmpty ? String(localized: "The service rejected the request.") : why
        case .server(let code): String(localized: "The service has a problem right now (\(code)).")
        }
    }

    /// For the log: the kind only — a provider's message can echo the request.
    var kind: String {
        switch self {
        case .rejected: "rejected"
        case .server(let code): "server \(code)"
        default: "\(self)"
        }
    }

    /// Worth one quick retry: the provider is overloaded or hiccuped.
    var transient: Bool {
        if case .server(let code) = self { return [500, 502, 503, 529].contains(code) }
        return false
    }
}
