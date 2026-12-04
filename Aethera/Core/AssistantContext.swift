import Foundation

/// Conversation context that is never wiped (owner 2026-11-13: "talk now, continue hours later"):
/// 1. the last eight exchanges word for word — kept across sessions and restored from the archive after a launch;
/// 2. a rolling summary of everything before them in the last two days, rewritten by the speaking model while the
///    Mac is quiet (90 s after a conversation pauses; a new session cancels it);
/// 3. older exchanges and day summaries found by search when a question touches them (see AssistantTurns' answer path).
extension AssistantController {
    static let rollingDelay: Duration = .seconds(90)
    /// How far back the rolling summary reaches; older talks are in the day/week summaries and the searchable archive.
    static let earlierWindow: TimeInterval = 2 * 86_400
    static let rollingSystem = """
    You keep a short running summary of the user's conversations with their assistant Aethera, so a conversation can \
    be picked up hours later. You get SUMMARY SO FAR and NEW exchanges with their times. Write the updated summary in \
    English, at most 90 words, plain text: the topics, what the user asked, what was answered or decided, open \
    questions, names and numbers — each with when (for example "this morning", "yesterday evening", "13 Nov"). Only \
    what is written there; never invent. Skip greetings and small talk. When it gets long, drop the oldest and least \
    important details first.
    """

    /// The exchange goes into the live conversation and (unless off the record, secret-looking or screen text) into
    /// the archive the next launch restores from.
    func rememberExchange(_ user: String, _ reply: String, archive: Bool = true) {
        context.remember(user, reply)
        // Misheard speech answered with "didn't catch that" teaches the next answer nothing but noise.
        guard archive, !offRecord, !MemoryStore.looksSecret(user), !Conversation.isForeign(user) else { return }
        let memory = self.memory
        Task { await memory?.addRound(user: user, reply: reply) }
    }

    /// After a launch: the last exchanges of the past two days and the rolling summary, so nothing said before the
    /// restart is lost.
    func restoreConversation(now: Date = .now) async {
        guard let memory, context.history.isEmpty else { return }
        let rounds = await memory.rounds(from: now.addingTimeInterval(-Self.earlierWindow), to: now)
        context.restore(rounds.suffix(SessionContext.historyLimit).map { ($0.user, $0.reply, $0.date) })
        await refreshEarlierSummary()
        Log.assistant.notice("conversation restored: \(self.context.history.count) exchanges, summary \(self.earlierSummary.isEmpty ? "none" : "yes", privacy: .public)")
    }

    static let noteSystem = """
    You write a note that summarizes a conversation between the user and their assistant Aethera. Plain text, 3 to 7 \
    short lines, each starting with "- ": what the user asked, what was answered or decided, open questions. Only what \
    is in the text — never add anything. In the language the user spoke.
    """

    /// "Write our conversation to my notes" — what was really said (this session, plus the earlier summary).
    func conversationNote(now: Date = .now) async -> String? {
        let lines = context.history.map { "User: \($0.user)\nAethera: \($0.reply)" }
        guard !lines.isEmpty else { return nil }
        let text = (earlierSummary.isEmpty ? "" : "Earlier: \(earlierSummary)\n") + lines.joined(separator: "\n")
        guard let s = await brain.digest(system: Self.noteSystem, key: "digest.note", text: String(text.suffix(3000)),
                                         maxTokens: 220), !s.isEmpty else { return nil }
        return "Conversation with Aethera — \(Self.stamp(now))\n\(s)"
    }

    /// The question's meaning vector — only when the embedder is already loaded (it loads at session start), so an
    /// answer never waits for a model load.
    func meaning(of question: String) async -> [Float]? {
        guard await Embedder.shared.isLoaded else { return nil }
        return try? await Embedder.shared.embed(question, query: true)
    }

    /// Facts relevant to the question: word matches and meaning matches, current facts only.
    func relevantMemories(_ question: String, meaning: [Float]?) async -> [String] {
        guard let memory else { return [] }
        let byWords = await memory.search(question, limit: 3)
        var near: [Int64] = []
        if let meaning { near = await memory.nearest(meaning, kind: "memory", limit: 2).map(\.ref) }
        let byMeaning = await memory.memories(ids: near)
        var seen = Set<Int64>()
        return (byWords + byMeaning).filter { seen.insert($0.id).inserted }.map(\.text)
            .filter { !coreMemories.contains($0) }.prefix(3).map { $0 }
    }

    func refreshEarlierSummary() async {
        earlierSummary = await memory?.latestSummary(kind: "rolling")?.text ?? ""
    }

    /// Folds exchanges that left the word-for-word window into the rolling summary. Incremental: only rounds newer
    /// than the last summary's are read, so it costs one short model pass after a conversation.
    func summarizeEarlier(now: Date) async {
        guard let memory else { return }
        let window = await memory.rounds(from: now.addingTimeInterval(-Self.earlierWindow), to: now)
        let earlier = Array(window.dropLast(SessionContext.historyLimit))
        guard let newest = earlier.last else { return }
        let previous = await memory.latestSummary(kind: "rolling")
        let covered = Int64(previous?.period ?? "") ?? 0
        let fresh = earlier.filter { $0.id > covered }
        guard !fresh.isEmpty else { return }
        var summary = previous?.text ?? ""
        for chunk in Consolidation.chunks(fresh.map(Self.timedLine), limit: 1500) {
            guard let text = await brain.digest(
                system: Self.rollingSystem, key: "digest.rolling",
                text: "Now: \(Self.stamp(now))\nSUMMARY SO FAR: \(summary.isEmpty ? "(none)" : summary)\nNEW:\n\(chunk)",
                maxTokens: 150)
            else { return }  // cancelled (the user is talking) or no model: next pause tries again
            summary = text
        }
        await memory.replaceSummary(.init(kind: "rolling", period: String(newest.id), text: summary))
        earlierSummary = summary
        Log.assistant.notice("rolling summary updated (\(fresh.count) exchanges)")
    }

    nonisolated static func timedLine(_ r: MemoryStore.Round) -> String {
        "[\(stamp(r.date))] USER: \(r.user.prefix(300)) / AETHERA: \(r.reply.prefix(300))"
    }

    nonisolated static func stamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "d MMM HH:mm"
        return f.string(from: date)
    }

    /// Exchanges from the archive that touch the question but are no longer in the live window — "what did we say
    /// about the invoice this morning?" reaches back past the last eight.
    func relatedEarlier(to question: String, meaning: [Float]? = nil) async -> String {
        guard let memory else { return "" }
        let live = Set(context.history.map(\.user))
        // Words first, then meaning (M3: "where did I park?" ↔ "the car is on level 2" share no words).
        var near: [Int64] = []
        if let meaning { near = await memory.nearest(meaning, kind: "round", limit: 2).map(\.ref) }
        let byMeaning = await memory.rounds(ids: near)
        let byWords = await memory.searchRounds(question, limit: 4)
        let found = (byWords + byMeaning).reduce(into: [MemoryStore.Round]()) { acc, r in
            if !acc.contains(where: { $0.id == r.id }) { acc.append(r) }
        }.filter { !live.contains($0.user) }.prefix(2)
        return found.map { "[\(Self.stamp($0.date))] user: \"\($0.user.prefix(160))\" / you: \"\($0.reply.prefix(160))\"" }
            .joined(separator: "; ")
    }
}
