import Foundation
import Testing
@testable import Aethera

/// The connected AI (owner 2026-12-14: the local 2B/4B are gone, any API in Settings). These pin the wire formats
/// and the failure words: a wrong field means a 400 on every reply, a wrong error means Aethera says the wrong thing.
@Suite("AI over the API")
struct LLMTests {
    @Test("Anthropic stream: only text deltas are spoken; thinking is skipped; a refusal is noticed")
    func anthropicEvents() {
        let text = #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Лев"}}"#
        #expect(LLMWire.event(fromSSELine: text, wire: .anthropic) == .text("Лев"))
        let thinking = #"data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"hm"}}"#
        #expect(LLMWire.event(fromSSELine: thinking, wire: .anthropic) == .ignore)
        #expect(LLMWire.event(fromSSELine: "event: message_start", wire: .anthropic) == .ignore)
        let refusal = #"data: {"type":"message_delta","delta":{"stop_reason":"refusal"}}"#
        #expect(LLMWire.event(fromSSELine: refusal, wire: .anthropic) == .refused)
        let overloaded = #"data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#
        #expect(LLMWire.event(fromSSELine: overloaded, wire: .anthropic) == .failed(.server(529)))
    }

    @Test("OpenAI-compatible stream: content pieces in order; keep-alives and the end marker are not text")
    func openAIEvents() {
        #expect(LLMWire.event(fromSSELine: #"data: {"choices":[{"delta":{"content":"Hi"}}]}"#, wire: .openai) == .text("Hi"))
        #expect(LLMWire.event(fromSSELine: #"data: {"choices":[{"delta":{"role":"assistant"}}]}"#, wire: .openai) == .ignore)
        #expect(LLMWire.event(fromSSELine: "data: [DONE]", wire: .openai) == .ignore)
        #expect(LLMWire.event(fromSSELine: ": keep-alive", wire: .openai) == .ignore)
        #expect(LLMWire.event(fromSSELine: "data: not json", wire: .openai) == .ignore)
        #expect(LLMWire.event(fromSSELine: #"data: {"choices":[{"delta":{},"finish_reason":"content_filter"}]}"#,
                              wire: .openai) == .refused)
    }

    @Test("No request shape sends a temperature (the 2026-10-21 API and reasoning models reject it)")
    func noTemperature() {
        for wire in [LLMProvider.Wire.anthropic, .openai] {
            for shape in 0..<LLMWire.shapes(wire) {
                let b = LLMWire.body(wire: wire, model: "m", system: "s", user: "u", maxTokens: 60, shape: shape)
                #expect(b["temperature"] == nil && b["top_p"] == nil && b["stream"] as? Bool == true)
            }
        }
    }

    @Test("Shapes go from fastest to plainest; the last one carries only what every model accepts")
    func shapes() {
        let a0 = LLMWire.body(wire: .anthropic, model: "m", system: "SYS", user: "U", maxTokens: 60, shape: 0)
        #expect((a0["thinking"] as? [String: String])?["type"] == "disabled")
        #expect((a0["output_config"] as? [String: String])?["effort"] == "low")
        #expect(a0["system"] as? String == "SYS")
        // Reasoning tokens count against the cap: a 60-token cap left answers empty, so it never goes under 1024.
        #expect(a0["max_tokens"] as? Int == 1024)
        // Sonnet 5.5 (the default) runs at medium effort with thinking off; the shapes other models land on stay low,
        // so picking Opus or Haiku never raises its spend by itself.
        let a1 = LLMWire.body(wire: .anthropic, model: "m", system: "s", user: "u", maxTokens: 60, shape: 1)
        #expect((a1["thinking"] as? [String: String])?["type"] == "between_tools")
        #expect((a1["output_config"] as? [String: String])?["effort"] == "medium")
        let a2 = LLMWire.body(wire: .anthropic, model: "m", system: "s", user: "u", maxTokens: 60, shape: 2)
        #expect(a2["thinking"] == nil && (a2["output_config"] as? [String: String])?["effort"] == "low")
        let a3 = LLMWire.body(wire: .anthropic, model: "m", system: "s", user: "u", maxTokens: 2000, shape: 3)
        #expect(a3["thinking"] == nil && a3["output_config"] == nil && a3["max_tokens"] as? Int == 2000)
        let o0 = LLMWire.body(wire: .openai, model: "m", system: "SYS", user: "U", maxTokens: 60, shape: 0)
        #expect(o0["max_completion_tokens"] as? Int == 1024 && o0["reasoning_effort"] as? String == "low")
        #expect((o0["messages"] as? [[String: String]])?.first?["role"] == "system")
        let o2 = LLMWire.body(wire: .openai, model: "m", system: "s", user: "u", maxTokens: 60, shape: 2)
        #expect(o2["max_tokens"] as? Int == 1024 && o2["max_completion_tokens"] == nil)
        let o3 = LLMWire.body(wire: .openai, model: "m", system: "s", user: "u", maxTokens: 60, shape: 3)
        #expect(o3["max_tokens"] == nil && o3["max_completion_tokens"] == nil && o3["reasoning_effort"] == nil)
    }

    @Test("Failures map to what the user can do about them")
    func errors() {
        let body = { (s: String) in Data(s.utf8) }
        #expect(LLMWire.error(status: 401, body: Data()) == .unauthorized)
        #expect(LLMWire.error(status: 400, body: body(#"{"type":"error","error":{"type":"invalid_request_error","message":"Your credit balance is too low to access the Anthropic API."}}"#)) == .noCredit)
        #expect(LLMWire.error(status: 429, body: body(#"{"error":{"message":"You exceeded your current quota","type":"insufficient_quota"}}"#)) == .noCredit)
        #expect(LLMWire.error(status: 429, body: body(#"{"type":"error","error":{"type":"rate_limit_error","message":"slow down"}}"#)) == .rateLimited)
        #expect(LLMWire.error(status: 404, body: Data()) == .unknownModel)
        #expect(LLMWire.error(status: 529, body: Data()) == .server(529) && LLMError.server(529).transient)
        #expect(!LLMError.unauthorized.transient && !LLMError.rejected("x").transient)
        // Gemini wraps the error in an array.
        #expect(LLMWire.error(status: 400, body: body(#"[{"error":{"code":400,"message":"Bad field","status":"INVALID_ARGUMENT"}}]"#)) == .rejected("Bad field"))
    }

    @Test("Model list: chat models only, newest-looking first")
    func models() {
        let data = Data(#"{"data":[{"id":"text-embedding-3-small"},{"id":"gpt-4o-mini"},{"id":"tts-1"},{"id":"gpt-5-mini"},{"id":"whisper-1"}]}"#.utf8)
        #expect(LLMWire.modelIDs(from: data) == ["gpt-5-mini", "gpt-4o-mini"])
        #expect(LLMConfig.preferred(in: ["gpt-4o-mini", "gpt-5-mini"], for: .openai) == "gpt-5-mini")
        // Owner 2026-12-15: Sonnet 5.5 by default, never Opus unless the user picks it.
        #expect(LLMConfig.preferred(in: ["claude-opus-5-5", "claude-haiku-5-5", "claude-sonnet-5-5"],
                                    for: .anthropic) == "claude-sonnet-5-5")
        #expect(LLMConfig.preferred(in: ["claude-opus-5-5", "claude-haiku-5-5"], for: .anthropic) == "claude-haiku-5-5")
        #expect(LLMConfig.preferred(in: ["claude-opus-5-5"], for: .anthropic) == nil)
        #expect(LLMConfig.preferred(in: ["x"], for: .custom) == nil)
    }

    @Test("The first complete JSON object is found, braces inside strings included")
    func jsonObject() {
        #expect(LLMWire.jsonObject(in: #"x {"a":"}{","b":{"c":1}} y {"d":2}"#) == #"{"a":"}{","b":{"c":1}}"#)
        #expect(LLMWire.jsonObject(in: #"{"cut": "#) == nil)
        #expect(LLMWire.jsonObject(in: "no json") == nil)
    }

    @Test("A custom server's key is tied to its address; a bad Gemini key reads as a bad key")
    func keysPerServer() {
        let a = URL(string: "https://openrouter.ai/api/v1"), b = URL(string: "http://localhost:11434/v1")
        #expect(LLMConfig.keyName(.custom, base: a) != LLMConfig.keyName(.custom, base: b))
        #expect(LLMConfig.keyName(.custom, base: b) == "llm.key.custom.http://localhost:11434")
        #expect(LLMConfig.keyName(.custom, base: URL(string: "https://localhost:11434/v1"))
                != LLMConfig.keyName(.custom, base: b))
        // Plain http only on this Mac: a key never travels a network in clear text, not even the local one.
        #expect(LLMConfig.parseBase("http://localhost:1234/v1") != nil && LLMConfig.parseBase("http://127.0.0.1:1234/v1") != nil)
        #expect(LLMConfig.parseBase("http://studio.local:1234/v1") == nil && LLMConfig.parseBase("https://studio.local/v1") != nil)
        #expect(LLMConfig.parseBase("http://example.com/v1") == nil && LLMConfig.parseBase("ftp://x") == nil)
        #expect(LLMConfig.keyName(.anthropic) == "llm.key.anthropic")
        let gemini = Data(#"[{"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT"}}]"#.utf8)
        #expect(LLMWire.error(status: 400, body: gemini) == .unauthorized)
        #expect(LLMWire.shapeProblem(.rejected("max_tokens: unsupported parameter")))
        #expect(!LLMWire.shapeProblem(.rejected("prompt is too long")) && !LLMWire.shapeProblem(.unauthorized))
    }

    @Test("No choice saved and no key built in: no AI — an old Groq key never sends everything to Groq by itself")
    func noSilentProvider() {
        let suite = "llm-none-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        // The test host is a Debug build without built-in keys.
        #expect(LLMConfig.builtInKey(.groq) == nil && LLMConfig.builtInKey(.anthropic) == nil)
        #expect(LLMConfig.chosenProvider(defaults: d, env: [:]) == nil)
    }

    @Test("Choice of service and model: saved choice wins, a custom server needs a real address")
    func config() {
        let suite = "llm-test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        d.set("openai", forKey: LLMConfig.providerDefault)
        #expect(LLMConfig.chosenProvider(defaults: d, env: [:]) == .openai)
        #expect(LLMConfig.chosenProvider(defaults: d, env: ["AETHERA_LLM_PROVIDER": "groq"]) == .groq)
        #expect(LLMConfig.model(for: .openai, defaults: d, env: [:]) == nil)  // no guessed id: the user picks
        #expect(LLMConfig.model(for: .anthropic, defaults: d, env: [:]) == "claude-sonnet-5-5")
        d.set("claude-haiku-5-5", forKey: LLMConfig.modelDefault(.anthropic))
        #expect(LLMConfig.model(for: .anthropic, defaults: d, env: [:]) == "claude-haiku-5-5")
        #expect(LLMConfig.base(for: .custom, defaults: d) == nil)
        d.set("ftp://x", forKey: LLMConfig.baseDefault)
        #expect(LLMConfig.base(for: .custom, defaults: d) == nil)
        d.set("http://localhost:11434/v1", forKey: LLMConfig.baseDefault)
        #expect(LLMConfig.base(for: .custom, defaults: d)?.absoluteString == "http://localhost:11434/v1")
        #expect(LLMConfig.base(for: .anthropic, defaults: d)?.host == "api.anthropic.com")
    }

    @Test("With no AI, Aethera says so and where to fix it — never a guess")
    func trouble() {
        #expect(Persona.aiTrouble(LLMError.notConnected, .english).contains("Settings"))
        #expect(Persona.aiTrouble(LLMError.notConnected, .russian).contains("настройках"))
        #expect(Persona.aiTrouble(LLMError.offline, .english).contains("can't reach"))
        #expect(Persona.aiTrouble(CancellationError(), .english).contains("can't reach"))
    }
}
