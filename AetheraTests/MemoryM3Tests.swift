import Foundation
import Testing
@testable import Aethera

/// Memory M3: facts stay current (a changed fact replaces the old one) and the local 4B's output variants are not lost.
struct MemoryM3Tests {
    @Test("FACT and QUOTE on one line or on two lines are both read (two lines silently lost the office move)")
    func parsesBothForms() {
        let one = Consolidation.parseFacts("FACT: The user's office is in Yunusobod | QUOTE: our office is in Yunusobod")
        let two = Consolidation.parseFacts("FACT: The user's office is in Yunusobod\nQUOTE: our office is in Yunusobod")
        #expect(one == two && one.count == 1 && one[0].quote == "our office is in Yunusobod")
        #expect(Consolidation.parseFacts("NONE").isEmpty)
    }

    @Test("Reconcile verdicts per old fact; anything unreadable counts as OTHER so nothing is replaced by mistake")
    func verdicts() {
        #expect(Consolidation.parseVerdicts("1: REPLACED\n2: OTHER\n3: SAME", count: 3) == [.replaced, .other, .same])
        #expect(Consolidation.parseVerdicts("garbage\n9: SAME", count: 2) == [.other, .other])
    }

    @Test("A replaced fact is kept (history) but no longer recalled or searched")
    func superseded() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-m3-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let memory = try MemoryStore(url: dir.appendingPathComponent("m.sqlite"))
        let old = try await memory.save("The user's office is on Chilonzor", kind: "extracted")
        let new = try await memory.save("The user's office moved to Yunusobod", kind: "extracted")
        await memory.supersede([old], by: new)
        #expect(await memory.recent(limit: 10).map(\.id) == [new])
        #expect(await memory.search("office", limit: 10).map(\.id) == [new])
    }
}

/// The profile in every answer is balanced across what matters, not the six newest facts.
struct MemoryProfileTests {
    private func m(_ id: Int64, _ text: String, ago: Double) -> MemoryStore.Memory {
        .init(id: id, text: text, created: Date.now.addingTimeInterval(-ago))
    }

    @Test("Facts land in the right topic", arguments: [
        ("The user's brother Anvar lives in Samarkand.", MemoryProfile.Topic.people),
        ("The user usually drinks green tea in the morning.", .preferences),
        ("The user's company Aethera sells ERP to wholesalers.", .work),
        ("The user's car is parked on level 2.", .places),
        ("The user is meeting the investor on Friday.", .plans),
        ("Мой брат живёт в Самарканде", .people),
    ])
    func topics(_ text: String, _ topic: MemoryProfile.Topic) {
        #expect(MemoryProfile.topic(of: text) == topic)
    }

    @Test("Ten new preferences don't push the people and work facts out of the profile")
    func balanced() {
        let prefs = (0..<10).map { m(Int64($0), "The user likes thing \($0)", ago: Double($0)) }
        let all = prefs + [m(100, "The user's wife is Malika", ago: 9_000), m(101, "The user's company is Aethera", ago: 9_500)]
        let core = MemoryProfile.core(all, limit: 8).map(\.id)
        #expect(core.count == 8 && core.contains(100) && core.contains(101))
    }
}

/// Month and year layers: the periods they cover must be exactly right, or a summary lands under the wrong month.
struct MemoryLayerTests {
    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        Consolidation.calendar().date(from: DateComponents(year: y, month: m, day: d, hour: 12)) ?? .distantPast
    }

    @Test("Past months are whole months before this one, across a year boundary")
    func pastMonths() {
        let months = Consolidation.pastMonths(before: date(2027, 1, 15), count: 2).map(Consolidation.monthKey)
        #expect(months == ["2026-12", "2026-11"])
        #expect(Consolidation.yearKey(date(2026, 11, 13)) == "2026")
    }
}

/// Recall by meaning: vectors are stored per fact/exchange, replaced facts are never returned, weak matches are cut.
struct MeaningStoreTests {
    @Test("Nearest returns current facts above the cut-off, best first; a replaced fact is never returned")
    func nearest() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-vec-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let memory = try MemoryStore(url: dir.appendingPathComponent("m.sqlite"))
        let a = try await memory.save("A"), b = try await memory.save("B"), c = try await memory.save("C")
        await memory.setVector(Embedder.normalized([1, 0, 0]), kind: "memory", ref: a)
        await memory.setVector(Embedder.normalized([0.8, 0.6, 0]), kind: "memory", ref: b)
        await memory.setVector(Embedder.normalized([0, 0, 1]), kind: "memory", ref: c)
        let q = Embedder.normalized([1, 0.1, 0])
        #expect(await memory.nearest(q, kind: "memory").map(\.ref) == [a, b])  // c is below the cut-off
        await memory.supersede([a], by: b)
        #expect(await memory.nearest(q, kind: "memory").map(\.ref) == [b])
        #expect(await memory.unvectored().isEmpty)
    }
}

/// The meaning index is built after a conversation — the mic is closed then (`.off`) since the wake word went.
@MainActor
struct MeaningIndexTests {
    @Test("Memory work runs whenever no conversation is open: .off is the normal quiet state, not only .idle")
    func quietPhases() {
        #expect(AssistantController.quiet(.off))
        #expect(AssistantController.quiet(.idle))
        #expect(!AssistantController.quiet(.session))
    }

    @Test("Facts without a meaning get one; nothing is indexed while a conversation is open")
    func indexes() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-idx-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let memory = try MemoryStore(url: dir.appendingPathComponent("m.sqlite"))
        for fact in ["Works on Aethera", "Prefers short answers", "Lives in Tashkent"] { _ = try await memory.save(fact) }
        let vector: (String) async throws -> [Float] = { _ in Embedder.normalized([1, 0, 0]) }
        #expect(await AssistantController.indexMeanings(in: memory, keepGoing: { false }, embed: vector) == 0)
        #expect(await memory.unvectored().count == 3)
        #expect(await AssistantController.indexMeanings(in: memory, keepGoing: { true }, embed: vector) == 3)
        #expect(await memory.unvectored().isEmpty)
    }
}

/// Dictation punctuation: the model may add marks and capitals, never change a word.
struct PunctuationTests {
    @Test("Same words in the same order pass; a changed, dropped or added word fails")
    func sameWords() {
        let raw = "so I think we should meet on friday"
        #expect(CommandBrain.sameWords("So, I think we should meet on Friday.", raw))
        #expect(!CommandBrain.sameWords("So I think we should meet on Monday.", raw))
        #expect(!CommandBrain.sameWords("I think we should meet on Friday.", raw))
        #expect(!CommandBrain.sameWords("So I think we really should meet on Friday.", raw))
    }
}
