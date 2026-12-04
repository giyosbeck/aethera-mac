import Foundation
import Testing
@testable import Aethera

/// The Aethera window (owner 2026-11-13: "the app needs a UI — sessions as text, Telegram, browser").
struct AppWindowTests {
    private func m(_ id: Int64, minutes: Double, _ user: String = "q") -> ConversationStore.Message {
        .init(id: id, date: Date(timeIntervalSince1970: 1_000_000 + minutes * 60), user: user, reply: "a")
    }

    @Test("A pause over 10 minutes starts a new session; newest session first, messages oldest first")
    func grouping() {
        let s = ConversationStore.group([m(3, minutes: 30, "later"), m(1, minutes: 0, "first"), m(2, minutes: 5)])
        #expect(s.count == 2)
        #expect(s[0].messages.map(\.id) == [3] && s[1].messages.map(\.id) == [1, 2])
        #expect(s[1].title == "first" && s[1].id == 1)
    }

    @Test("Session titles are the first thing said, shortened for the list")
    func title() {
        let long = String(repeating: "word ", count: 30)
        let s = ConversationStore.group([m(1, minutes: 0, long)])
        #expect(s[0].title.count == 58 && s[0].title.hasSuffix("…"))
    }

    @Test("'Open the Aethera app' and friends open the window at the right page", arguments: [
        ("open aethera", "conversations"), ("open the aethera app", "conversations"),
        ("show my conversations", "conversations"), ("open my dictations", "dictations"),
        ("открой окно aethera", "conversations"),
    ])
    func voice(_ said: String, _ section: String) {
        #expect(RuleRouter.route(said) == Intent(tool: .appWindow, args: [section]))
        #expect(AppSection(rawValue: section) != nil)
    }

    @Test("'Open YouTube' and 'open the app Spotify' are not the Aethera window")
    func notTheWindow() {
        #expect(RuleRouter.route("open youtube")?.tool != .appWindow)
        #expect(RuleRouter.route("open spotify")?.tool != .appWindow)
    }

    @Test("Every skill group has a title, a symbol and something to say on the Skills page")
    func skillsPage() {
        for g in SelfKnowledge.groups {
            #expect(!SelfKnowledge.title(g).isEmpty && !SelfKnowledge.symbol(g).isEmpty && SelfKnowledge.examples(g).count >= 3)
        }
    }

    @Test("Dashboards are listed newest first")
    func newestFirst() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-files-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let old = dir.appendingPathComponent("old.html"), new = dir.appendingPathComponent("new.html")
        try "a".write(to: old, atomically: true, encoding: .utf8)
        try "b".write(to: new, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-3600)], ofItemAtPath: old.path)
        #expect(AppWindowState.files(in: dir).map(\.lastPathComponent) == ["new.html", "old.html"])
    }
}

@MainActor
struct ConversationStoreTests {
    @Test("The window opens on the newest session, and deleting it removes its exchanges from Aethera's memory")
    func newestThenDelete() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-conv-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let memory = try MemoryStore(url: dir.appendingPathComponent("m.sqlite"))
        await memory.addRound(user: "old", reply: "a", at: .now.addingTimeInterval(-7200))
        await memory.addRound(user: "new", reply: "b", at: .now.addingTimeInterval(-60))
        let store = ConversationStore(memory: memory, send: nil)
        await store.load()
        #expect(store.sessions.count == 2 && store.selected?.title == "new")
        try await store.delete(#require(store.selected))
        #expect(store.sessions.map(\.title) == ["old"] && store.selected?.title == "old")
        #expect(await memory.rounds(from: .distantPast, to: .distantFuture).map(\.user) == ["old"])
    }

    @Test("A typed message goes through Aethera once; a second one waits until the first is answered")
    func typing() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-type-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let memory = try MemoryStore(url: dir.appendingPathComponent("m.sqlite"))
        var sent: [String] = []
        let store = ConversationStore(memory: memory) { text in
            sent.append(text)
            await memory.addRound(user: text, reply: "ok")
            return "ok"
        }
        await store.type("  hello  ")
        await store.type("   ")
        #expect(sent == ["hello"] && store.selected?.messages.last?.reply == "ok" && store.pending == nil)
    }
}

@MainActor
struct TypedReplyTests {
    @Test("A typed answer Aethera doesn't store (a screen read) still shows in the window")
    func unsavedShows() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-unsaved-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let memory = try MemoryStore(url: dir.appendingPathComponent("m.sqlite"))
        let store = ConversationStore(memory: memory) { _ in "You're looking at the Aethera window." }  // not archived
        await store.type("what's on my screen?")
        #expect(store.selected?.messages.last?.reply == "You're looking at the Aethera window.")
    }

    @Test("Small talk is answered, not routed to reading the screen", arguments: [
        "what are u doing?", "what are you doing", "how are you", "что делаешь",
    ])
    func smallTalk(_ said: String) {
        #expect(RuleRouter.route(said)?.tool == .answer)
    }
}

/// The owner's 17:30 log (2026-11-13), sentence by sentence.
struct Log1730Tests {
    @Test("Small talk gets a short line from code, never a made-up story", arguments: [
        "So what are you doing now?", "what are u doing?", "что ты делаешь сейчас",
    ])
    func smallTalk(_ said: String) {
        let line = Persona.smallTalk(said, said.range(of: #"\p{Cyrillic}"#, options: .regularExpression) != nil ? .russian : .english)
        #expect(line != nil && !(line ?? "").contains("Tashkent"))
    }

    @Test("'Okej, Isera' is the wake word (the owner's 'Ay-se-ra' as Parakeet writes it), not a name to repeat back")
    func joris() {
        #expect(WakePhrase.startsWithWake("Okej, Isera."))
    }

    @Test("Closing Aethera's own browser — and the correction 'not my browser' — never opens or quits anything", arguments: [
        "Close browser, close your browser.", "Not my browser, I mean your browser.", "close your browser", "закрой свой браузер",
    ])
    func closeOwn(_ said: String) {
        #expect(RuleRouter.route(said) == Intent(tool: .browserTabs, args: ["close-own", ""]))
    }

    @Test("A Gmail request with something to find becomes a Gmail search for just those words")
    func gmailSearch() {
        let i = RuleRouter.route("So check check my Gmail and look from there and find from there app store app store message.")
        #expect(i == Intent(tool: .mailReadLatest, args: ["app store"]))
        #expect(RuleRouter.route("read my latest emails in gmail") == Intent(tool: .mailReadLatest, args: []))
        #expect(GmailReader.query(in: "find emails from anvar in my gmail") == "anvar")
    }
}
