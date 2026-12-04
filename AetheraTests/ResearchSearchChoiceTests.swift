import Foundation
import Testing
@testable import Aethera

/// Research search engines as a Settings choice (owner 2026-11-14: Tavily and SearXNG both). The choice must never
/// stop research (a missing key falls through to an engine that runs) and a refusal must stop the searching.
@Suite("Research search choice")
struct ResearchSearchChoiceTests {
    private let nothing = WebSearch.Availability(tavily: false, brave: false, searxng: false)

    @Test("The owner's pick wins when it can run")
    func pickWins() {
        let all = WebSearch.Availability(tavily: true, brave: true, searxng: true)
        #expect(WebSearch.resolve(.searxng, all) == .searxng)
        #expect(WebSearch.resolve(.tavily, all) == .tavily)
        #expect(WebSearch.resolve(.duckDuckGo, all) == .duckDuckGo)
    }

    @Test("A pick that can't run falls through Tavily → Brave → Aethera's browser instead of failing research")
    func fallsThrough() {
        #expect(WebSearch.resolve(.tavily, nothing) == .browser)  // the app's own browser is always there
        #expect(WebSearch.resolve(.tavily, .init(tavily: false, brave: false, searxng: true)) == .browser)
        #expect(WebSearch.resolve(.searxng, .init(tavily: false, brave: false, searxng: true)) == .searxng)
        #expect(WebSearch.resolve(.automatic, .init(tavily: true, brave: true, searxng: true)) == .tavily)
        #expect(WebSearch.resolve(.automatic, .init(tavily: false, brave: true, searxng: true)) == .brave)
    }

    @Test("Automatic is the default, and the choice persists")
    @MainActor func setting() throws {
        let suite = "aethera.tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(AppSettings(defaults: defaults).researchSearch == .automatic)
        AppSettings(defaults: defaults).researchSearch = .searxng
        #expect(AppSettings(defaults: defaults).researchSearch == .searxng)
    }

    @Test("Tavily results: title, link and snippet; non-web links dropped")
    func tavily() {
        let json = #"{"query":"Bridge II","results":[{"title":"Bridge II — FAQ","url":"https://bridgell.uz/faq","content":"Minimum $1,100","score":0.9},{"title":"x","url":"ftp://a/b","content":""}]}"#
        let hits = WebSearch.parseTavily(Data(json.utf8))
        #expect(hits.map(\.url.absoluteString) == ["https://bridgell.uz/faq"])
        #expect(hits.first?.title == "Bridge II — FAQ")
        #expect(hits.first?.snippet == "Minimum $1,100")
    }

    @Test("SearXNG results read and de-duplicated; empty results with engines refusing = limited (stop, don't press on)")
    func searxng() {
        let ok = #"{"results":[{"url":"https://orginfo.uz/x","title":"BRIDGE II MANAGEMENT","content":"STIR"},{"url":"https://orginfo.uz/x","title":"dup"}],"unresponsive_engines":[["brave","timeout"]]}"#
        let r = WebSearch.parseSearXNG(Data(ok.utf8))
        #expect(r.hits.count == 1)
        #expect(!r.limited)
        let blocked = #"{"results":[],"unresponsive_engines":[["duckduckgo","CAPTCHA"],["brave","too many requests"]]}"#
        #expect(WebSearch.parseSearXNG(Data(blocked.utf8)).limited)
        let quiet = #"{"results":[],"unresponsive_engines":[["brave","timeout"]]}"#
        #expect(!WebSearch.parseSearXNG(Data(quiet.utf8)).limited)  // a timeout is not a refusal
    }

    @Test("Settings says what is ready, what research uses, and how to add what's missing")
    func status() {
        let s = WebSearch.status(.tavily, .init(tavily: false, brave: false, searxng: true))
        #expect(s.contains("Research uses Aethera's browser"))
        #expect(s.contains("TAVILY_API_KEY"))
        #expect(!s.contains("install-searxng"))
    }

    @Test("Each engine paces its own searches; DuckDuckGo slowest (it bot-checks after ~10 quick queries)")
    func pacing() {
        let slowest = WebSearch.Engine.allCases.max { $0.pause < $1.pause }
        #expect(slowest == .duckDuckGo)
    }
}

/// Talking about a running research (owner's 2026-11-14 session): "are you researching?" became a new research on the
/// tool's own description, "you can continue" replaced the running one, "stop, стоп, research" didn't stop it.
@Suite("Talking about a running research")
struct ResearchTalkTests {
    @Test("Stop words + research words stop it, in any of his languages; a plain 'stop' doesn't")
    func stop() {
        #expect(AssistantController.researchTalk("No, no, no, stop, стоп, стоп, стоп, research, police.") == .stop)
        #expect(AssistantController.researchTalk("Останови исследование") == .stop)
        #expect(AssistantController.researchTalk("Tadqiqotni to'xtat") == .stop)
        #expect(AssistantController.researchTalk("stop") == nil)  // only silences the voice
    }

    @Test("A question about it gets the status, not a new research")
    func status() {
        #expect(AssistantController.researchTalk("Are you researching something?") == .status)
        #expect(AssistantController.researchTalk("Как там исследование, сколько ещё?") == .status)
        #expect(AssistantController.researchTalk("Research Bridge II") == nil)  // a request: the router decides
    }

    @Test("'Continue' or the router's own tool description is not a new topic")
    func sameTopic() {
        #expect(AssistantController.sameOrNoTopic("research a company, person, product or market on the web and report back with sources",
                                               running: "Way2 company in Uzbekistan"))
        #expect(AssistantController.sameOrNoTopic("Way2", running: "Way2 company in Uzbekistan"))
        #expect(!AssistantController.sameOrNoTopic("Uzum Market", running: "Way2 company in Uzbekistan"))
    }

    @Test("Failure reasons reach the log without the topic")
    func failureCodes() {
        #expect(AssistantController.failureCode("The free search engines are refusing searches right now.") == "search-refused")
        #expect(AssistantController.failureCode("The web search found nothing for Bridge II — check the internet connection.") == "no-results")
        #expect(AssistantController.failureCode("Research stopped.") == "stopped")
    }

    @Test("The closed notch shows a running research; the Research tab title reads the report's file name")
    @MainActor func notch() {
        let m = NotchModel()
        #expect(!m.hasLiveActivity)
        m.research = .init(topic: "Bridge II", step: "Searching 2 of 6", progress: 0.12, started: .now)
        #expect(m.hasLiveActivity)
        #expect(NotchResearchView.title(of: URL(fileURLWithPath: "/x/Bridge II — research 2026-11-14 1206.html")) == "Bridge II")
    }
}

@Suite("Research in Aethera's browser")
struct BrowserSearchTests {
    @Test("Google results read from the page: title, link, snippet; repeats and non-web links dropped")
    func parse() {
        let json = #"[{"title":"Bridge II — investitsiya","url":"https://bridgell.uz/","snippet":"Halol investitsiya"},{"title":"dup","url":"https://bridgell.uz/","snippet":""},{"title":"x","url":"javascript:void(0)","snippet":""}]"#
        let hits = BrowserSearch.parseGoogle(Data(json.utf8))
        #expect(hits.map(\.url.absoluteString) == ["https://bridgell.uz/"])
        #expect(hits.first?.snippet == "Halol investitsiya")
    }
}
