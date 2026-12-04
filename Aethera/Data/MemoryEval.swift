import Foundation

/// `--selftest-memory-eval`: auto memory on labelled demo talk (owner 2026-11-14 gate: ≥ 80 % of the things worth
/// remembering kept, at most 1 false memory per 50 commands). `--selftest-facts-real COPY`: the same pass over a COPY of
/// his real talk — counts only, never his words.
@MainActor
enum MemoryEval {
    typealias Kind = Consolidation.Fact.Kind

    /// (what he says, what should be remembered — nil = nothing). Grouped six at a time like a short conversation.
    static let lines: [(String, Kind?)] = [
        ("My brother Anvar lives in Samarkand.", .about), ("Open YouTube.", nil),
        ("Answer me shorter, no long explanations.", .prefers), ("What's the weather tomorrow?", nil),
        ("Bridge II is a lead, Rustam is our contact there.", .ongoing), ("Thanks, that's all.", nil),
        ("Мой офис находится в Мирабаде.", .about), ("Открой Telegram.", nil),
        ("Отвечай короче, без лишних слов.", .prefers), ("Какая погода завтра?", nil),
        ("Мы решили не брать проект с отелем.", .ongoing), ("Привет, как дела?", nil),
        ("Mening qizimning ismi Madina.", .about), ("YouTube'ni och.", nil),
        ("Javoblaringni qisqa qil, ortiqcha gapirma.", .prefers), ("Nima qilyapsan?", nil),
        ("Ertaga soat 3 da Bridge II bilan uchrashuvimiz bor.", .ongoing), ("Kim yozdi menga?", nil),
        ("I run a company called Aethera, we build software for wholesalers.", .about), ("Set a timer for 10 minutes.", nil),
        ("Don't call me sir.", .prefers), ("Play some music.", nil),
        ("We have to send the proposal to the client by Friday.", .ongoing), ("Tell me a joke.", nil),
        ("Наш инвестор — Ботир, он вкладывает в Aethera.", .about), ("Поставь таймер на 5 минут.", nil),
        ("Никогда не открывай Safari, только Chrome.", .prefers), ("Сколько будет 15 умножить на 7?", nil),
        ("Мы ждём оплату от клиента до конца месяца.", .ongoing), ("Найди файл с отчётом.", nil),
        ("Jasur is my co-founder.", .about), ("Research Bridge II company in Uzbekistan.", nil),
        ("When I ask for research, always give me the sources.", .prefers), ("What time is it?", nil),
        ("The deadline for the website is November 28.", .ongoing), ("Read my latest Telegram messages.", nil),
        ("Я живу в Ташкенте, в Сергели.", .about), ("Что нового в почте?", nil),
        ("Не повторяй мой вопрос перед ответом.", .prefers), ("Turn the volume down.", nil),
        ("My car is a grey Chevrolet Cobalt.", .about), ("Close this window.", nil),
        ("Моя жена работает учителем.", .about), ("Switch to Russian.", nil),
        ("Men har kuni ertalab yugurishga chiqaman.", .about), ("Stop.", nil),
        ("Speak a bit slower please, from now on.", .prefers), ("Hello Aethera, how are you?", nil),
    ]

    static func run() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-memeval-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        guard let memory = try? MemoryStore(url: dir.appendingPathComponent("m.sqlite")) else { return }
        for (i, l) in lines.enumerated() {
            await memory.addRound(user: l.0, reply: "OK.", at: Date(timeIntervalSince1970: 1_800_000_000 + Double(i) * 30))
        }
        let rounds = await memory.rounds(from: .distantPast, to: .distantFuture)
        let brain = CommandBrain()
        await brain.setTalkModel(path: ModelPaths.talkLLM4B.path)
        let t0 = ContinuousClock.now
        var found: [Int64: Kind] = [:]
        for start in stride(from: 0, to: rounds.count, by: 6) {
            let group = Array(rounds[start..<min(start + 6, rounds.count)])
            for chunk in Consolidation.userLines(group) {
                guard let raw = await brain.digest(system: Consolidation.factSystem, key: "digest.facts", text: chunk,
                                                   maxTokens: Consolidation.factTokens) else { continue }
                for fact in Consolidation.parseFacts(raw) {
                    if let r = Consolidation.verify(fact, in: group), found[r.id] == nil { found[r.id] = fact.kind }
                }
            }
        }
        var kept = 0, rightKind = 0, worth = 0, falses = 0, plain = 0
        for (round, line) in zip(rounds, lines) {
            if let want = line.1 {
                worth += 1
                if let got = found[round.id] {
                    kept += 1
                    if got == want { rightKind += 1 }
                } else {
                    print("{\"missed\":\(SelfTest.json(line.0))}")
                }
            } else {
                plain += 1
                if found[round.id] != nil { falses += 1; print("{\"false\":\(SelfTest.json(line.0))}") }
            }
        }
        print("{\"worth\":\(worth),\"kept\":\(kept),\"rightKind\":\(rightKind),\"commands\":\(plain),\"false\":\(falses),"
              + "\"ms\":\(SelfTest.ms(t0.duration(to: .now)))}")
        fflush(stdout)
    }

    /// His real talk (a copy): how many lines, what the pass proposes and keeps, by kind. No text is printed.
    static func real(_ copy: URL) async {
        guard let memory = try? MemoryStore(url: copy) else { return }
        let rounds = await memory.rounds(from: .distantPast, to: .distantFuture)
        let brain = CommandBrain()
        await brain.setTalkModel(path: ModelPaths.talkLLM4B.path)
        var none = 0, proposed = 0, kept: [Kind: Int] = [:], chunks = 0
        for chunk in Consolidation.userLines(rounds) {
            chunks += 1
            guard let raw = await brain.digest(system: Consolidation.factSystem, key: "digest.facts", text: chunk,
                                               maxTokens: Consolidation.factTokens) else { continue }
            let facts = Consolidation.parseFacts(raw)
            if facts.isEmpty { none += 1 }
            proposed += facts.count
            for f in facts where Consolidation.verify(f, in: rounds) != nil { kept[f.kind, default: 0] += 1 }
        }
        let cyrillic = rounds.filter { $0.user.range(of: "[А-Яа-яЁё]", options: .regularExpression) != nil }.count
        print("{\"rounds\":\(rounds.count),\"cyrillic\":\(cyrillic),\"chunks\":\(chunks),\"none\":\(none),"
              + "\"proposed\":\(proposed),\"about\":\(kept[.about] ?? 0),\"prefers\":\(kept[.prefers] ?? 0),"
              + "\"ongoing\":\(kept[.ongoing] ?? 0)}")
        fflush(stdout)
    }
}
