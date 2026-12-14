import Foundation

/// Where a reply's time goes after the transcript is ready. Runs the live stages headless against the connected AI,
/// nothing executed or spoken: Uzbek reading → route (rules / AI) → answer's first sentence and full answer, or an
/// action result phrased. Two passes: cold (the connection opened inside the turn) and warm (prewarmed, as the notch
/// hover and Talk do). The AI is the one in Settings, or AETHERA_LLM_PROVIDER / AETHERA_LLM_MODEL.
///   Aethera --selftest-latency
enum LatencySelfTest {
    struct Case {
        let said: String
        let uzbek: Bool
        let language: SpokenLanguage
        /// What an action would report (the phrase step's input); nil when the route is expected to be `answer`.
        let facts: String?
    }

    static let cases: [Case] = [
        Case(said: "Who wrote War and Peace?", uzbek: false, language: .english, facts: nil),
        Case(said: "What's the weather tomorrow?", uzbek: false, language: .english, facts: "Tashkent tomorrow: 6°, sunny, up to 11."),
        Case(said: "Set a timer for five minutes", uzbek: false, language: .english, facts: "Timer set for 5 minutes."),
        Case(said: "Кто написал Войну и мир?", uzbek: false, language: .russian, facts: nil),
        Case(said: "Какая погода завтра?", uzbek: false, language: .russian, facts: "Tashkent tomorrow: 6°, sunny, up to 11."),
        Case(said: "Поставь таймер на пять минут", uzbek: false, language: .russian, facts: "Timer set for 5 minutes."),
        Case(said: "Urush va tinchlikni kim yozgan?", uzbek: true, language: .russian, facts: nil),
        Case(said: "Ertaga ob-havo qanday bo'ladi?", uzbek: true, language: .russian, facts: "Tashkent tomorrow: 6°, sunny, up to 11."),
        Case(said: "Besh daqiqaga taymer qo'y", uzbek: true, language: .russian, facts: "Timer set for 5 minutes."),
    ]

    static func run() async {
        setvbuf(stdout, nil, _IOLBF, 0)
        let brain = CommandBrain()
        guard let config = LLMConfig.current() else { print("{\"error\":\"no AI connected\"}"); return }
        print(json(["provider": config.provider.rawValue, "model": config.model]))
        // Cold: a fresh client, so the first request opens its own connection (what a turn without prewarm pays).
        let c0 = ContinuousClock.now
        _ = try? await LLMClient(defaults: .standard).complete(system: "Reply with OK.", user: "ping", maxTokens: 16)
        print(json(["pass": "cold-connection", "total_ms": SelfTest.ms(c0.duration(to: .now))]))
        try? await brain.prepare()
        for c in cases {
            let row = await measure(c, brain: brain)
            print(json(["pass": "warm", "said": c.said].merging(row) { a, _ in a }))
        }
    }

    private static func measure(_ c: Case, brain: CommandBrain) async -> [String: Any] {
        var row: [String: Any] = [:]
        let t0 = ContinuousClock.now
        var command = c.said
        if c.uzbek {
            let u0 = ContinuousClock.now
            let reading = await brain.readUzbek(c.said)
            row["uzbek_ms"] = SelfTest.ms(u0.duration(to: .now))
            command = reading?.command ?? c.said
            row["read_as"] = command
        }
        let r0 = ContinuousClock.now
        let routed = try? await brain.route(command)
        row["route_ms"] = SelfTest.ms(r0.duration(to: .now))
        row["via_rules"] = routed?.viaRules ?? false
        row["tool"] = routed?.intent.tool.rawValue ?? "-"
        let s0 = ContinuousClock.now
        let first = Stamp()
        if routed?.intent.tool == .answer || c.facts == nil {
            let text = (try? await brain.answer(command, language: c.language) { _ in first.mark() }) ?? ""
            row["first_sentence_ms"] = first.ms(since: s0) ?? -1  // -1: no early sentence (wrong language → translated)
            row["answer_ms"] = SelfTest.ms(s0.duration(to: .now))
            row["reply"] = text
        } else if let facts = c.facts {
            let text = await brain.phrase(facts, userSaid: command, previous: "", language: c.language)
            row["phrase_ms"] = SelfTest.ms(s0.duration(to: .now))
            row["reply"] = text
        }
        // Text ready to speak: the early first sentence if there was one, else the whole reply (TTS adds ~0.2 s).
        row["text_ready_ms"] = first.ms(since: t0) ?? SelfTest.ms(t0.duration(to: .now))
        row["total_ms"] = SelfTest.ms(t0.duration(to: .now))
        return row
    }

    /// When the first sentence was ready (called from the generation loop).
    private final class Stamp: @unchecked Sendable {
        private let lock = NSLock()
        private var at: ContinuousClock.Instant?
        func mark() { lock.withLock { if at == nil { at = .now } } }
        func ms(since start: ContinuousClock.Instant) -> Int? { lock.withLock { at.map { SelfTest.ms(start.duration(to: $0)) } } }
    }

    private static func json(_ d: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}
