import Foundation

/// Where a reply's time goes after the transcript is ready (the "rest" in the event log: total − stt − route grew from
/// ~0.4 s on 2026-11-12 to ~3.2 s on 2026-11-14). Runs the live stages headless, nothing executed or spoken:
/// Uzbek reading (4B) → route (rules / 2B) → answer's first sentence and full answer, or an action result phrased (4B).
/// Three passes: cold (models loaded inside the first turn, as after an idle release), warm, and warm with a second 4B
/// reading a long page at the same time (what a background research job does).
///   Aethera --selftest-latency [--no-contention]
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

    static func run(contention: Bool, coldOnly: Bool = false, cloudOnly: Bool = false) async {
        setvbuf(stdout, nil, _IOLBF, 0)
        let brain = CommandBrain()
        if cloudOnly { await cloud(brain: brain); return }
        await brain.setTalkModel(path: ModelPaths.talkLLM4B.path)  // the owner's setting (natural4B)
        await pass("cold", brain: brain, onlyFirst: true)
        // Prewarm (AssistantController.prewarm): loading starts at Talk / notch hover, the turn arrives this much later
        // (~2.5 s = Talk pressed + a short sentence; 6 s = hover, then Talk, then the sentence).
        for lead in [2.5, 6.0] {
            for c in [cases[0], cases[2]] {
                await brain.unload()
                Task.detached { try? await brain.prepare() }
                try? await Task.sleep(for: .seconds(lead))
                let row = await measure(c, brain: brain)
                print(json(["pass": "prewarm-\(lead)s", "said": c.said].merging(row) { a, _ in a }))
            }
        }
        if coldOnly { await brain.unload(); return }
        await pass("warm", brain: brain, onlyFirst: false)
        if contention {
            let research = Contention()
            guard await research.start() else { print("{\"error\":\"contention model did not load\"}"); return }
            await pass("research", brain: brain, onlyFirst: false)
            await research.stop()
        }
        await brain.unload()
    }

    /// The cloud tier through the app's own code (CommandBrain.cloudAnswer / cloudPhrase), connection warmed first as
    /// the notch prewarm does. Uzbek reading stays local by design, so only RU/EN cases go out.
    private static func cloud(brain: CommandBrain) async {
        await CloudModel.shared.warm()
        for c in cases where !c.uzbek {
            let t0 = ContinuousClock.now
            let reply = c.facts == nil
                ? await brain.cloudAnswer(c.said, language: c.language, place: "Saturday, 15 November 2026, 12:00, Tashkent")
                : await brain.cloudPhrase(c.facts!, userSaid: c.said, previous: "", language: c.language)
            print(json(["pass": "cloud", "said": c.said, "total_ms": SelfTest.ms(t0.duration(to: .now)),
                        "reply": reply ?? "nil → local"]))
        }
    }

    /// cold: a question and an action, each timed with the model load inside it (what a turn after a release pays).
    private static func pass(_ label: String, brain: CommandBrain, onlyFirst: Bool) async {
        for c in onlyFirst ? [cases[0], cases[2]] : cases {
            if onlyFirst { await brain.unload() }
            let row = await measure(c, brain: brain)
            print(json(["pass": label, "said": c.said] .merging(row) { a, _ in a }))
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

    /// A second 4B reading ~1.5k-token pages in a loop, like ResearchRun does with its own engine.
    private actor Contention {
        private let engine = LlamaEngine()
        private var task: Task<Void, Never>?

        func start() async -> Bool {
            guard (try? await engine.load(path: ModelPaths.talkLLM4B.path, contextSize: 512)) != nil else { return false }
            let page = String(repeating: "The company reported revenue growth in the third quarter, driven by new contracts. ", count: 90)
            let engine = self.engine
            task = Task.detached {
                while !Task.isCancelled {
                    _ = try? await engine.complete("Extract the facts from this page:\n\(page)\nFacts:", grammar: nil,
                                                   maxTokens: 120, contextSize: 8192)
                }
            }
            try? await Task.sleep(for: .seconds(2))  // the first page is being read when the turns start
            return true
        }

        func stop() async {
            task?.cancel()
            await task?.value
            await engine.unload()
        }
    }

    private static func json(_ d: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}
