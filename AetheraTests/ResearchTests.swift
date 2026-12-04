import Foundation
import Testing
@testable import Aethera

/// Research mode: the local 4B only reads and words; these checks in code decide what reaches the owner.
struct ResearchSearchTests {
    @Test("DuckDuckGo results: titles, links and snippets read; ads skipped; redirect links unwrapped")
    func duckDuckGo() {
        let html = """
        <div class="result results_links results_links_deep result--ad "><a rel="nofollow" class="result__a" href="https://ads.example/x">Buy now</a></div>
        <div class="result results_links results_links_deep web-result "><a rel="nofollow" class="result__a" href="https://bridgell.uz/faq">Bridge II &amp; FAQ</a>
        <a class="result__snippet" href="https://bridgell.uz/faq">Minimum <b>$1,100</b> investment</a></div>
        <div class="result results_links results_links_deep web-result "><a rel="nofollow" class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fspot.uz%2Fru%2F2026%2F04%2F29%2Fbridge-ii-sandbox%2F&rut=x">Sandbox</a></div>
        """
        let hits = WebSearch.parseDuckDuckGo(html)
        #expect(hits.map(\.url.absoluteString) == ["https://bridgell.uz/faq", "https://spot.uz/ru/2026/04/29/bridge-ii-sandbox/"])
        #expect(hits.first?.title == "Bridge II & FAQ")
        #expect(hits.first?.snippet == "Minimum $1,100 investment")
    }

    @Test("Brave API JSON: web results become hits; non-web links dropped")
    func brave() {
        let json = #"{"web":{"results":[{"title":"Bridge <strong>II</strong>","url":"https://bridgell.uz","description":"Invest"},{"title":"x","url":"ftp://bad"}]}}"#
        let hits = WebSearch.parseBrave(Data(json.utf8))
        #expect(hits.count == 1)
        #expect(hits.first?.title == "Bridge II")
    }

    @Test("A page's words only: scripts, styles and menus out; the article kept; entities decoded")
    func pageText() {
        let html = """
        <html><head><title>Bridge II &mdash; FAQ</title><style>p{}</style></head><body>
        <nav><a>Home</a><a>About</a></nav><script>track()</script>
        <article><h1>How it works</h1><p>The minimum is $1,100 and dividends are paid twice a year. \(String(repeating: "More text here. ", count: 30))</p></article>
        <footer>© 2026</footer></body></html>
        """
        let page = PageText.extract(html)
        #expect(page.title == "Bridge II — FAQ")
        #expect(page.text.contains("dividends are paid twice a year"))
        #expect(!page.text.contains("track()"))
        #expect(!page.text.contains("Home"))
        #expect(!page.text.contains("© 2026"))
    }

    @Test("Never reads private addresses — a result pointing at the owner's router must not be fetched")
    func publicOnly() {
        #expect(PageReader.isPublic(URL(string: "https://bridgell.uz/faq")!))
        for bad in ["http://192.168.1.1/admin", "http://10.0.0.5", "http://127.0.0.1:8080", "http://localhost/x",
                    "http://printer.local", "http://172.20.1.1", "http://169.254.1.1", "file:///etc/passwd"] {
            #expect(!PageReader.isPublic(URL(string: bad)!), "\(bad)")
        }
    }
}

struct ResearchFactTests {
    @Test("Numbered fact lines parse; NONE, filler and out-of-range numbers are dropped")
    func parse() {
        let out = """
        1: Bridge II Management LLC was registered on 26.01.2024.
        - 3: The minimum investment is $1,100.
        2: NONE
        4: Not mentioned in the page.
        9: Some fact for a question that does not exist.
        junk line
        """
        let facts = ResearchFacts.parse(out, questions: 4)
        #expect(facts.map(\.question) == [1, 3])
    }

    @Test("A fact counts only if the page says it — an invented number is rejected")
    func grounded() {
        let page = "BRIDGE II MANAGEMENT MChJ. Ro'yxatdan o'tgan sana: 26.01.2024. Minimal investitsiya 1 100 dollar."
        #expect(ResearchFacts.isGrounded("BRIDGE II MANAGEMENT MChJ ro'yxatdan o'tgan sana 26.01.2024", in: page))
        #expect(!ResearchFacts.isGrounded("BRIDGE II MANAGEMENT MChJ ro'yxatdan o'tgan sana 26.01.2019", in: page))
        #expect(!ResearchFacts.isGrounded("The company has 5,000 employees and offices in Dubai", in: page))
    }

    @Test("The page must name the topic — 'Bridge 2' and 'BRIDGE II' count, 'on the bridge into' does not")
    func mentions() {
        #expect(ResearchFacts.mentions("Investitsiya platformasi BRIDGE II haqida", topic: "Bridge II"))
        #expect(ResearchFacts.mentions("Платформа Bridge 2 привлекла", topic: "Bridge II"))
        #expect(!ResearchFacts.mentions("on the bridge into the city", topic: "Bridge II"))
    }

    @Test("The same fact from two pages is one fact with both sources")
    func merged() {
        let a = ResearchFact(question: 1, text: "Bridge II raised 171 billion soums from investors", sources: [1])
        let b = ResearchFact(question: 1, text: "Bridge II raised 171 billion soums from its investors", sources: [3])
        let c = ResearchFact(question: 2, text: "The director is Dilnoza Tursunova", sources: [2])
        let m = ResearchFacts.merged([a, b, c])
        #expect(m.count == 2)
        #expect(m.first?.sources == [1, 3])
    }
}

struct ResearchFlowTests {
    @Test("The model's plan: Q lines become questions, S lines queries")
    func plan() {
        let p = ResearchPrompts.parsePlan("Q: What is Bridge II?\nQ2: Who owns Bridge II?\nS: Bridge II Uzbekistan\nS: \"Bridge II отзывы\"\nnoise")
        #expect(p.questions == ["What is Bridge II?", "Who owns Bridge II?"])
        #expect(p.queries == ["Bridge II Uzbekistan", "Bridge II отзывы"])
    }

    @Test("Only real source numbers survive in the text — the model can't cite a page that wasn't read")
    func citations() {
        let t = ResearchPrompts.keepingValidCitations("It was founded in 2024 [1][9]. Fees are 10% [2] .", valid: [1, 2])
        #expect(t == "It was founded in 2024 [1]. Fees are 10% [2].")
    }

    @Test("Ranking: login walls out, the topic's own site first, at most two pages per site")
    func rank() {
        func h(_ u: String, _ t: String = "") -> WebSearch.Hit { .init(title: t, url: URL(string: u)!, snippet: "") }
        let ranked = ResearchRun.rank([
            (h("https://news.uz/a", "Bridge II"), 10), (h("https://www.instagram.com/bridgell"), 10),
            (h("https://bridgell.uz/"), 3), (h("https://news.uz/b"), 9), (h("https://news.uz/c"), 8),
        ], topic: "Bridgell")
        #expect(ranked.first?.url.host == "bridgell.uz")
        #expect(!ranked.contains { $0.url.host?.contains("instagram") == true })
        #expect(ranked.filter { $0.url.host == "news.uz" }.count == 2)
    }

    @Test("Pages split at line ends into pieces that fit the model")
    func chunks() {
        let text = (1...50).map { "Line \($0) " + String(repeating: "x", count: 90) }.joined(separator: "\n")
        let parts = ResearchRun.chunks(text, max: 1000)
        #expect(parts.allSatisfy { $0.count <= 1000 })
        #expect(parts.joined(separator: "\n") == text)
    }

    @Test("The summary takes facts question by question, so one question can't fill it")
    func roundRobin() {
        let f = (1...6).map { ResearchFact(question: 1, text: "fact \($0) about one thing", sources: [1]) }
            + [ResearchFact(question: 2, text: "the only fact about owners", sources: [2])]
        let picked = ResearchRun.roundRobin(f, questions: 2, limit: 3)
        #expect(picked.contains { $0.question == 2 })
    }
}

struct ResearchRoutingTests {
    @Test("Research requests in English and Russian give the topic without wrapper words")
    func topics() {
        let cases = [
            "Research the company Bridge II": "Bridge II",
            "Do a detailed research on Bridge II company": "Bridge II",
            "Give me all information about Bridge II and tell me": "Bridge II",
            "find information about AKFA Aluminium in detail": "AKFA Aluminium",
            "Tell me everything about the company Uzum": "Uzum",
            "Найди всю информацию о компании Bridge II": "Bridge II",
            "Сделай подробное исследование про Artel": "Artel",
            "исследуй Asaxiy Invest пожалуйста": "Asaxiy Invest",
            "What do you know about the company Artel?": "Artel",
        ]
        for (said, topic) in cases {
            #expect(RuleRouter.research(said) == topic, "\(said)")
            #expect(RuleRouter.route(said)?.tool == .research, "\(said)")
        }
    }

    @Test("The owner's own things and general questions are not research")
    func notResearch() {
        for said in ["Give me information about my battery", "Find information about this file",
                     "Tell me about Napoleon", "What's the weather tomorrow", "Расскажи о погоде",
                     "What do you know about me?", "Give me information about budget.xlsx",
                     "show me the details on report.pdf", "give me information about yourself", "Расскажи всё о себе",
                     "Найди всю информацию о моей компании", "дай всю информацию о моей батарее",
                     "покажи данные по моим задачам", "show me details on the screen"] {
            #expect(RuleRouter.research(said) == nil, "\(said)")
        }
    }

    @Test("Depth: 'detailed', 'file', 'подробно' → full report; 'short', 'кратко' → summary; else ask")
    func depth() {
        #expect(AssistantController.researchDepth("I need detailed research") == .detailed)
        #expect(AssistantController.researchDepth("give me a file about it") == .detailed)
        #expect(AssistantController.researchDepth("подробно") == .detailed)
        #expect(AssistantController.researchDepth("just a short summary") == .summary)
        #expect(AssistantController.researchDepth("кратко") == .summary)
        #expect(AssistantController.researchDepth("Research Bridge II") == nil)
    }
}

struct ResearchReportTests {
    @Test("Text from the web is escaped in the report; [n] become links to the sources")
    func escaped() {
        let r = ResearchRun.Result(
            topic: "Bridge <II>", depth: .detailed, language: .english,
            summary: "It works <script>alert(1)</script> fine [1].",
            sections: [.init(question: "What is it?", text: "A platform [1].",
                             facts: [ResearchFact(question: 1, text: "A <b>platform</b>", sources: [1])])],
            facts: [], missing: ["Who owns it?"], sources: [.init(n: 1, url: URL(string: "https://bridgell.uz/faq")!, title: "FAQ")],
            queries: ["Bridge II"], pagesSkipped: 0, factsProposed: 1, seconds: 300, engine: "DuckDuckGo", started: .now, stoppedEarly: false)
        let html = ResearchReport.html(r)
        #expect(!html.contains("<script>alert"))
        #expect(html.contains("&lt;script&gt;"))
        #expect(html.contains("<a class=c href=\"#s1\">1</a>"))
        #expect(html.contains("Not found in public sources"))
        #expect(ResearchReport.spoken(r) == "It works <script>alert(1)</script> fine.")
    }
}

struct ResearchOwnSiteTests {
    @Test("The topic's own site is recognised even when the domain spells the name differently")
    func official() {
        #expect(ResearchFacts.isOfficial("bridgell.uz", topic: "Bridge II"))
        #expect(ResearchFacts.isOfficial("www.asaxiy.uz", topic: "Asaxiy"))
        #expect(ResearchFacts.isOfficial("akfa-aluminium.com", topic: "AKFA Aluminium"))
        #expect(!ResearchFacts.isOfficial("uzex.uz", topic: "Uzum"))
        #expect(!ResearchFacts.isOfficial("spot.uz", topic: "Bridge II"))
    }

    @Test("From the own site, the FAQ / how-it-works / prices pages are read first; other sites' links never")
    func ownLinks() {
        let base = URL(string: "https://bridgell.uz/")!
        let html = """
        <a href="/blog/post-1">Blog</a><a href="/faq">FAQ</a><a href="https://facebook.com/bridgell">FB</a>
        <a href="/uz/how-it-works">Qanday ishlaydi</a><a href="/doc.pdf">PDF</a><a href="#top">Top</a>
        <a href="/uz/investment-packages">Paketlar</a>
        """
        let links = PageText.links(html, base: base)
        #expect(!links.contains { $0.url.host == "facebook.com" })
        #expect(!links.contains { $0.url.pathExtension == "pdf" })
        let best = Set(ResearchRun.bestOwnLinks(links, read: [], limit: 3).map(\.url.path))
        #expect(best == ["/faq", "/uz/how-it-works", "/uz/investment-packages"])  // the blog post is not worth a read
    }

    @Test("Masked registry values are not facts")
    func masked() {
        #expect(ResearchFacts.parse("1: The TIN is 31106**** and the phone is 555-XX-XX.", questions: 2).isEmpty)
    }
}


/// Findings of the 2026-11-14 code review, kept as tests so they stay fixed.
struct ResearchReviewTests {
    @Test("The depth question doesn't take over the next utterance unless it is an answer")
    func reply() {
        typealias C = AssistantController
        #expect(C.researchReply("full report please", topic: "Bridge II", request: "r") == .start(topic: "Bridge II", request: "r", depth: .detailed))
        #expect(C.researchReply("коротко", topic: "Bridge II", request: "r") == .start(topic: "Bridge II", request: "r", depth: .summary))
        #expect(C.researchReply("the second one", topic: "Bridge II", request: "r") == .start(topic: "Bridge II", request: "r", depth: .detailed))
        #expect(C.researchReply("what time is it?", topic: "Bridge II", request: "r") == .other)
        #expect(C.researchReply("open the report folder", topic: "Bridge II", request: "r") == .other)
        #expect(C.researchReply("research Artel instead", topic: "Bridge II", request: "r") == .other)
        #expect(C.researchReply("cancel the research", topic: "Bridge II", request: "r") == .cancelled)
        #expect(C.researchReply("forget it", topic: "Bridge II", request: "r") == .cancelled)
        #expect(C.researchReply("не надо", topic: "Bridge II", request: "r") == .cancelled)
    }

    @Test("Numeric spellings of private addresses are refused too")
    func numericHosts() {
        for bad in ["http://2130706433/", "http://127.1:8080/", "http://0x7f.0.0.1/", "http://0x7f000001/",
                    "http://localhost./", "http://010.0.0.1/", "http://224.0.0.1/"] {
            #expect(!PageReader.isPublic(URL(string: bad)!), "\(bad)")
        }
        #expect(PageReader.isPublic(URL(string: "http://8.8.8.8/")!))
        #expect(!PageReader.isPublicIPv6([0xfe, 0x80] + Array(repeating: 0, count: 14)))
        #expect(!PageReader.isPublicIPv6(Array(repeating: 0, count: 10) + [0xff, 0xff, 192, 168, 1, 1]))
    }

    @Test("A sentence with a number the facts don't have is dropped from the written text")
    func prose() {
        let facts = [ResearchFact(question: 1, text: "Bridge II has more than 1,100 investors", sources: [2])]
        let text = "Bridge II has over 1,100 investors [2]. It has 5,000 staff [2]. It is popular."
        #expect(ResearchPrompts.checkedProse(text, facts: facts) == "Bridge II has over 1,100 investors [2]. It is popular.")
    }

    @Test("Pages in windows-1251 are read as Russian, not mojibake")
    func charset() {
        let cp1251 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.windowsCyrillic.rawValue)))
        let data = "<html><head><meta charset=\"windows-1251\"></head><body>Инвестиции</body></html>".data(using: cp1251)!
        #expect(PageText.decode(data, contentType: "text/html").contains("Инвестиции"))
    }

    @Test("The same page under two addresses is one source")
    func canonical() {
        #expect(ResearchRun.canonical(URL(string: "http://www.bridgell.uz/")!) == ResearchRun.canonical(URL(string: "https://bridgell.uz")!))
    }
}

/// The page check after the first Bridge II runs: right facts were thrown away, wrong ones must still be.
struct ResearchGroundingTests {
    @Test("A fact translated from a Russian page is kept when its names and numbers are in the page")
    func crossLanguage() {
        let page = "Минимальная сумма — 1 100 долларов, срок — 1 год. Управлять инвестициями можно в приложении Bridge Invest."
        #expect(ResearchFacts.isGrounded("Bridge II offers packages with an entry price of $1,100 and a lock-up of 1 year.", in: page))
        #expect(ResearchFacts.isGrounded("Investments are managed online via the Bridge Invest app.", in: page))
        #expect(!ResearchFacts.isGrounded("Bridge II has 5,000 investors in the Bridge Invest app.", in: page))
        #expect(!ResearchFacts.isGrounded("Payments go through Payme and Click.", in: page))
    }

    @Test("Paraphrased registry facts are kept; '100.00%' matches a page saying '100%'")
    func paraphrase() {
        let page = "Founders: KARIMOV SANJAR BAXTIYOROVICH — 100%. Charter capital: 42 750 136 600,00 UZS."
        #expect(ResearchFacts.isGrounded("The organization is owned by KARIMOV SANJAR BAXTIYOROVICH who holds 100.00% of the shares.", in: page))
        #expect(ResearchFacts.isGrounded("The company's charter capital is 42,750,136,600.00 UZS.", in: page))
        #expect(!ResearchFacts.isGrounded("The organization is owned by TURSUNOVA DILNOZA who holds 100% of the shares.", in: page))
    }

    @Test("'The page does not mention…' is not a fact")
    func notMentioned() {
        #expect(ResearchFacts.parse("6: The page does not mention Bridge II's main competitors in the market.", questions: 6).isEmpty)
    }
}


struct ResearchOwnSiteLanguageTests {
    @Test("Language copies of one page are read once — /en/packages and /ru/packages leave room for the FAQ")
    func languageCopies() {
        let base = URL(string: "https://bridgell.uz/en")!
        let html = #"<a href="/en/investment-packages">Packages</a><a href="/ru/investment-packages">Пакеты</a><a href="/en/faq">FAQ</a>"#
        let best = ResearchRun.bestOwnLinks(PageText.links(html, base: base), read: ["https://bridgell.uz/ru"], limit: 2)
        #expect(Set(best.map(\.url.path)) == ["/en/investment-packages", "/en/faq"])
    }
}
