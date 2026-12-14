import Foundation

/// Memory M2 — consolidation runs when the Mac has been quiet: 10 minutes after a conversation ends (or after Aethera
/// turns on), only while no session is open, and any new session cancels it mid-token. It works through past days
/// only (today isn't over) and is idempotent: days with a summary and rounds with extracted facts are skipped, so it
/// effectively runs once a night for yesterday.
extension AssistantController {
    static let consolidationDelay: Duration = .seconds(600)
    /// How far back missing days/weeks are filled in (e.g. after the Mac was off for a few days).
    static let consolidationDays = 7

    /// Background memory work (summaries, facts, meaning vectors) runs whenever no conversation is open. Since the wake
    /// word went (2026-12-14) the mic closes after every conversation, so the quiet state is `.off`: the meaning index,
    /// which waited for `.idle`, stopped being built and the embedder stayed loaded after a recall.
    static func quiet(_ phase: Phase) -> Bool { phase != .session }

    func scheduleConsolidation() {
        guard memory != nil else { return }
        consolidationTask?.cancel()
        consolidationTask = Task { [weak self] in
            // First the rolling summary (quick, so a conversation picked up later already has it)…
            try? await Task.sleep(for: Self.rollingDelay)
            // Not in a conversation — mic open or closed: with listening off the mic closes after each talk, and the
            // pass never ran then (owner 2026-11-14, Memory page empty).
            guard let self, !Task.isCancelled, Self.quiet(self.phase) else { return }
            await self.summarizeEarlier(now: .now)
            // …and the lasting facts from this conversation, so "remember" works without saying it (owner
            // 2026-11-13: "memory should work automatically" — the nightly pass alone left it empty all day).
            await self.extractRecentFacts(now: .now)
            await self.indexMeanings()
            // …then the nightly work for past days.
            try? await Task.sleep(for: Self.consolidationDelay - Self.rollingDelay)
            guard !Task.isCancelled, Self.quiet(self.phase) else { return }
            await self.consolidate(now: .now)
        }
    }

    func consolidate(now: Date) async {
        guard let memory else { return }
        let cal = Consolidation.calendar()
        var days = 0, facts = 0, weeks = 0
        for day in Consolidation.pastDays(before: now, days: Self.consolidationDays) {
            guard !Task.isCancelled else { return }
            let key = Consolidation.dayKey(day)
            guard await memory.summary(kind: "day", period: key) == nil,
                  let end = cal.date(byAdding: .day, value: 1, to: day) else { continue }
            let rounds = await memory.rounds(from: day, to: end)
            guard !rounds.isEmpty else { continue }
            if settings.autoMemory {
                let cursor = await factsCursor(memory)
                facts += await Self.extractFacts(from: rounds.filter { $0.id > cursor }, memory: memory, brain: brain).count
            }
            var parts: [String] = []
            for chunk in Consolidation.dayLog(rounds) {
                guard let text = await brain.digest(system: Consolidation.daySystem, key: "digest.day",
                                                    text: "LOG of \(key):\n\(chunk)", maxTokens: 120)
                else { return }  // cancelled or no model: try again next time
                parts.append(text)
            }
            await memory.saveSummary(.init(kind: "day", period: key, text: parts.joined(separator: " ")))
            days += 1
        }
        for monday in Consolidation.pastWeeks(before: now, weeks: 2) {
            guard !Task.isCancelled else { return }
            let key = Consolidation.dayKey(monday)
            guard await memory.summary(kind: "week", period: key) == nil else { continue }
            var entries: [String] = []
            for offset in 0..<7 {
                guard let d = cal.date(byAdding: .day, value: offset, to: monday) else { continue }
                if let s = await memory.summary(kind: "day", period: Consolidation.dayKey(d)) {
                    entries.append("\(s.period): \(s.text)")
                }
            }
            guard !entries.isEmpty, let chunk = Consolidation.chunks(entries).first,
                  let text = await brain.digest(system: Consolidation.weekSystem, key: "digest.week",
                                                text: "WEEK of \(key):\n\(chunk)", maxTokens: 160)
            else { continue }
            await memory.saveSummary(.init(kind: "week", period: key, text: text))
            weeks += 1
        }
        let months = await consolidateMonths(now: now, memory: memory)
        let years = await consolidateYear(now: now, memory: memory)
        if facts > 0 { await refreshCoreMemories() }
        if days + weeks + facts + months + years > 0 {
            Log.assistant.notice("memory consolidated: \(days) days, \(weeks) weeks, \(months) months, \(years) years, \(facts) facts")
        }
    }

    /// Meaning vectors for facts and exchanges that have none yet (a few hundred ms per batch), then the embedder is
    /// freed until the next conversation.
    func indexMeanings() async {
        guard let memory, Embedder.available else { return }
        let done = await Self.indexMeanings(in: memory, keepGoing: { Self.quiet(self.phase) },
                                            embed: { try await Embedder.shared.embed($0) })
        if Self.quiet(phase) { await Embedder.shared.unload() }  // a conversation that opened meanwhile keeps it
        if done > 0 { Log.assistant.notice("memory: \(done) meanings indexed") }
    }

    /// Embeds what has no vector yet, 32 at a time, while `keepGoing()` holds; stops at the first failure. Returns how
    /// many were indexed.
    static func indexMeanings(in memory: MemoryStore, keepGoing: () -> Bool,
                              embed: (String) async throws -> [Float]) async -> Int {
        var done = 0
        while !Task.isCancelled, keepGoing() {
            let batch = await memory.unvectored(limit: 32)
            guard !batch.isEmpty else { break }
            for item in batch {
                guard !Task.isCancelled, let v = try? await embed(item.text) else { return done }
                await memory.setVector(v, kind: item.kind, ref: item.ref)
                done += 1
            }
        }
        return done
    }

    /// Past months without a summary, from their day summaries (folded chunk by chunk — a month can be long).
    private func consolidateMonths(now: Date, memory: MemoryStore) async -> Int {
        let cal = Consolidation.calendar()
        var done = 0
        for first in Consolidation.pastMonths(before: now, count: 2) {
            let key = Consolidation.monthKey(first)
            guard !Task.isCancelled, await memory.summary(kind: "month", period: key) == nil,
                  let days = cal.range(of: .day, in: .month, for: first) else { continue }
            var entries: [String] = []
            for offset in 0..<days.count {
                guard let d = cal.date(byAdding: .day, value: offset, to: first),
                      let s = await memory.summary(kind: "day", period: Consolidation.dayKey(d)) else { continue }
                entries.append("\(s.period): \(s.text)")
            }
            guard !entries.isEmpty else { continue }
            var summary = ""
            for chunk in Consolidation.chunks(entries, limit: 1500) {
                guard let text = await brain.digest(
                    system: Consolidation.monthSystem, key: "digest.month",
                    text: "MONTH \(key)\nSUMMARY SO FAR: \(summary.isEmpty ? "(none)" : summary)\nDIARY:\n\(chunk)",
                    maxTokens: 200) else { return done }
                summary = text
            }
            await memory.saveSummary(.init(kind: "month", period: key, text: summary))
            done += 1
        }
        return done
    }

    /// Last year, once it is over and has month summaries.
    private func consolidateYear(now: Date, memory: MemoryStore) async -> Int {
        let cal = Consolidation.calendar()
        guard let lastYear = cal.date(byAdding: .year, value: -1, to: now) else { return 0 }
        let key = Consolidation.yearKey(lastYear)
        guard !Task.isCancelled, await memory.summary(kind: "year", period: key) == nil else { return 0 }
        var entries: [String] = []
        for m in 1...12 {
            if let s = await memory.summary(kind: "month", period: String(format: "%@-%02d", key, m)) {
                entries.append("\(s.period): \(s.text)")
            }
        }
        guard !entries.isEmpty, let chunk = Consolidation.chunks(entries).first,
              let text = await brain.digest(system: Consolidation.yearSystem, key: "digest.year",
                                            text: "YEAR \(key):\n\(chunk)", maxTokens: 240) else { return 0 }
        await memory.saveSummary(.init(kind: "year", period: key, text: text))
        return 1
    }

    /// Facts from exchanges not read yet (the last two days), right after a conversation. The cursor (last round id
    /// read) moves only when the pass finished — a new session cancels it and the same rounds are read next time.
    func extractRecentFacts(now: Date) async {
        guard let memory else { return }
        let cursor = await factsCursor(memory)
        let rounds = await memory.rounds(from: now.addingTimeInterval(-2 * 86_400), to: now).filter { $0.id > cursor }
        guard settings.autoMemory, let last = rounds.last else { return }
        let saved = await Self.extractFacts(from: rounds, memory: memory, brain: brain)
        guard !Task.isCancelled else { return }
        await memory.replaceSummary(.init(kind: Self.factsCursorKind, period: String(last.id), text: ""))
        if !saved.isEmpty {
            await refreshCoreMemories()  // new facts reach the next answer
            showRemembered(saved)
        }
        Log.assistant.notice("facts after a conversation: \(saved.count) saved from \(rounds.count) exchanges")
    }

    /// A moment on the closed notch: what Aethera just learned (owner 2026-11-14: auto memory, and he sees it).
    func showRemembered(_ facts: [String]) {
        guard let first = facts.first, model.state == .idle, !model.home else { return }
        let text = facts.count > 1 ? String(localized: "Remembered +\(facts.count - 1)") : String(localized: "Remembered")
        model.showPeek(.init(symbol: "brain", text: text, detail: first, mark: true, urgency: 2), for: 5)
    }

    static let factsCursorKind = "facts-cursor"

    private func factsCursor(_ memory: MemoryStore) async -> Int64 {
        Int64(await memory.latestSummary(kind: Self.factsCursorKind)?.period ?? "") ?? 0
    }

    enum Remembered: Equatable { case saved(Int64), known }

    /// Saves a fact unless it is already known; a fact about the same thing with a new value replaces the old one
    /// (kept, no longer recalled): "office on Chilonzor", later "moved the office to Yunusobod" → one current fact.
    @discardableResult
    static func remember(_ text: String, kind: String, source: String, memory: MemoryStore,
                         brain: CommandBrain) async -> Remembered? {
        let similar = await memory.search(text, limit: 4)
        var replaced: [Int64] = []
        if !similar.isEmpty {
            let old = similar.enumerated().map { "\($0.offset + 1). \($0.element.text)" }.joined(separator: "\n")
            if let raw = await brain.digest(system: Consolidation.reconcileSystem, key: "digest.reconcile",
                                            text: "OLD:\n\(old)\nNEW: \(text)", maxTokens: 40) {
                let verdicts = Consolidation.parseVerdicts(raw, count: similar.count)
                if verdicts.contains(.same) { return .known }
                replaced = zip(similar, verdicts).filter { $0.1 == .replaced }.map(\.0.id)
            }
        }
        guard let id = try? await memory.save(text, kind: kind, source: source) else { return nil }
        await memory.supersede(replaced, by: id)
        if !replaced.isEmpty { Log.assistant.notice("memory: a newer fact replaced \(replaced.count)") }
        return .saved(id)
    }

    /// Proposed facts are kept only with verified evidence (Consolidation.verify); each records its source round.
    static func extractFacts(from rounds: [MemoryStore.Round], memory: MemoryStore, brain: CommandBrain) async -> [String] {
        var saved: [String] = []
        for chunk in Consolidation.userLines(rounds) {
            guard let raw = await brain.digest(system: Consolidation.factSystem, key: "digest.facts", text: chunk,
                                               maxTokens: Consolidation.factTokens) else { return saved }
            for fact in Consolidation.parseFacts(raw) {
                guard let round = Consolidation.verify(fact, in: rounds) else {
                    Log.assistant.notice("fact dropped: no evidence")
                    continue
                }
                let source = "round:\(round.id)"
                guard await !memory.hasMemory(source: source) else { continue }
                if case .saved = await remember(fact.text, kind: fact.kind.stored, source: source, memory: memory,
                                                brain: brain) {
                    saved.append(fact.text)
                }
            }
        }
        return saved
    }
}
