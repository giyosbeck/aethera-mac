import Foundation
import Testing
@testable import Aethera

/// Auto memory like Claude's (owner 2026-11-14): his 9 real conversations saved nothing — the pass only looked for
/// personal-life facts and never ran once the mic closed after a Talk. These pin the three kinds, where each shows up,
/// and the switch.
@Suite("Auto memory")
struct AutoMemoryTests {
    @Test("The model's lines carry their kind; old lines without one still read as facts about him")
    func kinds() {
        let raw = """
        ABOUT | FACT: The user's brother Anvar lives in Samarkand. | QUOTE: my brother Anvar lives in Samarkand
        PREFERS | FACT: The user wants short answers. | QUOTE: отвечай короче
        ONGOING | FACT: The user meets Bridge II on Friday. | QUOTE: Bridge II bilan juma kuni uchrashamiz
        FACT: The user drinks green tea. | QUOTE: I drink green tea
        """
        let facts = Consolidation.parseFacts(raw)
        #expect(facts.map(\.kind) == [.about, .prefers, .ongoing, .about])
        #expect(facts[1].text == "The user wants short answers.")
        #expect(facts[1].kind.stored == "learned.prefers")
    }

    @Test("How he wants Aethera to behave gets its own group and its own line in every answer, not the profile")
    func preferencesGroup() {
        let pref = MemoryStore.Memory(id: 1, text: "The user wants short answers.", created: .now, kind: "learned.prefers")
        let deal = MemoryStore.Memory(id: 2, text: "Bridge II is a lead.", created: .now, kind: "learned.ongoing")
        let told = MemoryStore.Memory(id: 3, text: "My brother Anvar lives in Samarkand", created: .now)
        #expect(MemoryProfile.topic(of: pref) == .aethera)
        #expect(MemoryProfile.topic(of: deal) == .plans)
        #expect(MemoryProfile.topic(of: told) == .people)
        #expect(!MemoryProfile.core([pref, deal, told]).contains(pref))
        #expect(MemoryPage.source(of: pref) == "Learned")
        #expect(MemoryPage.source(of: told) == "You told me")
    }

    @Test("A fact still needs his own words as proof — a quote from the prompt's examples is not in his lines")
    func evidence() {
        let round = MemoryStore.Round(id: 1, date: .now, user: "Отвечай короче, без лишних слов.", reply: "OK.")
        #expect(Consolidation.verify(.init(text: "The user wants short answers.", quote: "Отвечай короче, без лишних слов",
                                           kind: .prefers), in: [round]) != nil)
        #expect(Consolidation.verify(.init(text: "The user's brother Anvar lives in Samarkand.",
                                           quote: "my brother Anvar lives in Samarkand"), in: [round]) == nil)
    }

    @Test("On by default; the switch persists")
    @MainActor func setting() throws {
        let suite = "aethera.tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(AppSettings(defaults: defaults).autoMemory)
        AppSettings(defaults: defaults).autoMemory = false
        #expect(!AppSettings(defaults: defaults).autoMemory)
    }

    @Test("What it remembered shows on the closed notch with Aethera's mark")
    @MainActor func peek() {
        let m = NotchModel()
        m.collapsedSize = CGSize(width: 185, height: 32)
        m.showPeek(.init(symbol: "brain", text: "Remembered", detail: "The user wants short answers.", mark: true), for: 60)
        #expect(m.peek?.mark == true)
        #expect(m.visibleSize.height == 32 + Tokens.Size.peekTwoLines)
    }
}

/// The eval's two false memories (2026-11-14) were commands; preferences that sound like orders must survive.
@Suite("Commands are not memories")
struct CommandsAreNotMemoriesTests {
    @Test("Orders in English, Russian and Uzbek are refused as evidence")
    func commands() {
        for line in ["Research Bridge II company in Uzbekistan.", "Switch to Russian.", "Открой Telegram.",
                     "Поставь таймер на 5 минут.", "YouTube'ni och.", "Menga Alining raqamini top"] {
            #expect(Consolidation.isCommand(line), "\(line)")
        }
    }

    @Test("Preferences and facts are not orders")
    func preferences() {
        for line in ["Answer me shorter, no long explanations.", "Отвечай короче, без лишних слов.",
                     "Javoblaringni qisqa qil, ortiqcha gapirma.", "Don't call me sir.", "Никогда не открывай Safari, только Chrome.",
                     "Speak a bit slower please, from now on.", "My brother Anvar lives in Samarkand.",
                     "Ertaga soat 3 da Bridge II bilan uchrashuvimiz bor."] {
            #expect(!Consolidation.isCommand(line), "\(line)")
        }
        let round = MemoryStore.Round(id: 1, date: .now, user: "Switch to Russian.", reply: "OK.")
        #expect(Consolidation.verify(.init(text: "The user prefers Russian.", quote: "Switch to Russian"), in: [round]) == nil)
    }
}
