import Foundation

/// One research job (research mode, owner 2026-11-14: "exactly like Claude" — on the local 4B + direct web search).
/// Code runs the method; the model only plans questions, reads pages and words the report:
/// plan → search → pick sources → read pages → extract facts (each checked against its page) → search again for
/// unanswered questions → write sections with [n] sources → summary. Limits: time, pages, and "stop".
@MainActor
final class ResearchRun {
    typealias Depth = ResearchPrompts.Depth

    struct Source: Sendable, Equatable {
        let n: Int
        let url: URL
        let title: String
        /// On the topic's own site: what it says there is the company's own claim.
        var official = false
    }

    struct Section: Sendable {
        let question: String
        let text: String
        let facts: [ResearchFact]
    }

    struct Result: Sendable {
        let topic: String
        let depth: Depth
        let language: SpokenLanguage
        let summary: String
        let sections: [Section]
        /// Every checked fact (the summary-mode report lists them).
        let facts: [ResearchFact]
        let missing: [String]
        let sources: [Source]
        let queries: [String]
        let pagesSkipped: Int
        /// Facts the model proposed vs kept after the page check (how much the check threw away).
        let factsProposed: Int
        let seconds: Int
        let engine: String
        let started: Date
        let stoppedEarly: Bool
        /// The search engine refused part of the searches (fewer sources than planned).
        var searchLimited = false
    }

    enum Outcome: Sendable {
        case done(Result)
        case failed(String)
    }

    let topic: String
    let request: String
    let depth: Depth
    let language: SpokenLanguage
    /// Progress for the notch: what is happening now, and how far (0…1) the job is.
    var onStep: ((String, Double) -> Void)?
    private(set) var progress: Double = 0

    private var cancelled = false
    private let started = Date.now
    private var sources: [Source] = []
    private var facts: [ResearchFact] = []
    private var skipped = 0
    private var proposed = 0
    /// Start of each read page's text — the same page under another address (/ru vs /uz/ copies) is read once.
    private var seenTexts = Set<String>()
    /// Pages of the topic's own site linked from what was read (FAQ, about, prices, team…), best first.
    private var officialLinks: [PageText.Link] = []

    /// The research job's own model (the speaking 4B, loaded from the same file): a page read never holds up a
    /// spoken answer, and a replaced job can't unload the model the next job is using (code review 2026-11-14).
    private let engine = LlamaEngine()
    private let modelPath: String
    private var modelCalls = 0
    private var modelFailures = 0
    /// Self-test only: these pages stand in for the search results (re-measuring reading and writing while the
    /// search engine is limited).
    var presetPages: [URL]?
    /// Self-test only: every proposed fact with the page check's verdict.
    var onFact: ((_ text: String, _ kept: Bool, _ host: String) -> Void)?

    init(topic: String, request: String, depth: Depth, language: SpokenLanguage,
         modelPath: String = ResearchRun.defaultModelPath, search: AppSettings.ResearchSearch = .automatic) {
        self.topic = topic
        self.request = request
        self.depth = depth
        self.language = language
        self.modelPath = modelPath
        self.searchChoice = search
    }

    private let searchChoice: AppSettings.ResearchSearch
    /// Picked when the job starts (`WebSearch.resolve`); SearXNG falls back to the next engine if it won't start.
    private var searchEngine = WebSearch.Engine.duckDuckGo
    private var searchNote = ""

    /// The 4B when installed (research needs it), else the router 2B.
    nonisolated static var defaultModelPath: String {
        FileManager.default.fileExists(atPath: ModelPaths.talkLLM4B.path) ? ModelPaths.talkLLM4B.path
            : ModelPaths.routerLLM.path
    }

    func cancel() { cancelled = true }
    /// Stopped by the owner or replaced (flag), or its task was cancelled.
    var isCancelled: Bool { cancelled || Task.isCancelled }

    var timeLimit: TimeInterval { depth == .detailed ? 20 * 60 : 5 * 60 }
    private var maxSources: Int { depth == .detailed ? 14 : 4 }
    private var officialPages: Int { depth == .detailed ? 4 : 1 }
    private var factsPerChunk: Int { depth == .detailed ? 8 : 5 }
    private var chunksPerPage: Int { depth == .detailed ? 2 : 1 }
    private var overTime: Bool { Date.now.timeIntervalSince(started) > timeLimit }
    private var goOn: Bool { !isCancelled && !overTime }

    /// Login walls and pages without readable text.
    nonisolated static let unreadableHosts = ["facebook.com", "instagram.com", "x.com", "twitter.com", "linkedin.com",
                                              "tiktok.com", "youtube.com", "pinterest.com", "vk.com", "ok.ru"]

    func run() async -> Outcome {
        step("Planning the research", at: 0.02)
        guard (try? await engine.load(path: modelPath, contextSize: 512)) != nil else {
            return .failed("The local model couldn't load for the research — memory may be full.")
        }
        let usesSearXNG = await pickSearchEngine()
        let outcome = await work()
        await engine.unload()  // always, also after stop or failure
        if usesSearXNG { await LocalSearXNG.shared.stop() }
        return outcome
    }

    /// The owner's engine if it can run, else the next one; SearXNG is started here. True when SearXNG was started
    /// (the caller stops it). Preset pages (self-test) need no search.
    private func pickSearchEngine() async -> Bool {
        guard presetPages == nil else { return false }
        var available = WebSearch.availability
        searchEngine = WebSearch.resolve(searchChoice, available)
        if searchEngine == .searxng {
            step("Starting SearXNG", at: 0.04)
            if await LocalSearXNG.shared.start() { return true }
            await LocalSearXNG.shared.stop()
            available.searxng = false
            searchEngine = WebSearch.resolve(searchChoice, available)
            searchNote = " (SearXNG didn't start)"
        } else if let wanted = searchChoice.engine, wanted != searchEngine {
            searchNote = " (\(wanted.title) isn't set up on this Mac)"
        }
        Log.assistant.notice("research search: \(self.searchEngine.rawValue)")
        return false
    }

    private func work() async -> Outcome {
        let (questions, queries) = await plan()
        guard !isCancelled else { return .failed("Research stopped.") }

        var hits: [(hit: WebSearch.Hit, score: Int)] = (presetPages ?? []).enumerated().map {
            (WebSearch.Hit(title: "", url: $0.element, snippet: ""), 100 - $0.offset)
        }
        for (i, q) in queries.enumerated() where presetPages == nil && !isCancelled && !limited {
            step("Searching \(i + 1) of \(queries.count): \(q)", at: 0.05 + 0.2 * Double(i) / Double(max(queries.count, 1)))
            hits += await search(q, count: 8).enumerated().map { ($0.element, 10 - $0.offset) }
        }
        let ranked = Self.rank(hits, topic: topic)
        guard !ranked.isEmpty else {
            return .failed(limited
                ? "The free search engines are refusing searches right now. Add a Tavily key (free, Settings → Research) for reliable research, or try again later."
                : "The web search found nothing for \(topic) — check the internet connection.")
        }
        await readAndExtract(ranked, want: maxSources, questions: questions)
        guard !isCancelled else { return .failed("Research stopped.") }

        // The topic's own site says most about it: its FAQ, about, prices and team pages (what a person opens next).
        let ownPages = Self.bestOwnLinks(officialLinks, read: Set(sources.map { Self.canonical($0.url) }),
                                         limit: officialPages)
        if !ownPages.isEmpty, goOn {
            step("Reading \(topic)'s own site", at: 0.27)
            await readAndExtract(ownPages.map { WebSearch.Hit(title: $0.text, url: $0.url, snippet: "") },
                                 want: ownPages.count, questions: questions)
        }

        // Second round for questions nothing answered (what a careful researcher does next).
        if depth == .detailed, goOn {
            let open = questions.indices.filter { q in !facts.contains { $0.question == q + 1 } }.prefix(2)
            for q in open where goOn && !limited {
                step("Searching again: \(questions[q])")
                let more = await search("\(topic) \(Self.keywords(questions[q]))", count: 6)
                let fresh = Self.rank(more.enumerated().map { ($0.element, 10 - $0.offset) }, topic: topic)
                await readAndExtract(fresh, want: 2, questions: questions)
            }
        }
        guard !isCancelled else { return .failed("Research stopped.") }
        guard !sources.isEmpty else {
            return .failed("None of the pages found for \(topic) could be read or were about it.")
        }
        // Every model call failed: say so — "found nothing" would be a false statement about the web.
        if modelCalls > 0, modelFailures == modelCalls {
            return .failed("The local model couldn't run the research — memory may be full. Try again later.")
        }
        facts = ResearchFacts.merged(facts)
        guard let result = await write(questions: questions, queries: queries) else {
            return .failed("Research stopped.")
        }
        return .done(result)
    }

    // MARK: - Steps

    /// One prompt on the job's model; nil (counted) when it fails, so a failing model is told apart from a quiet web.
    private func ask(system: String, user: String, maxTokens: Int, temperature: Float = 0) async -> String? {
        guard !isCancelled else { return nil }
        modelCalls += 1
        let prompt = RouterPrompt.prefix(system: system) + RouterPrompt.suffix(user: user)
        guard let r = try? await engine.complete(prompt, grammar: nil, maxTokens: maxTokens, temperature: temperature) else {
            modelFailures += 1
            return nil
        }
        return r.text
    }

    private func plan() async -> (questions: [String], queries: [String]) {
        let out = await ask(system: ResearchPrompts.planSystem,
                            user: ResearchPrompts.plan(topic: topic, request: request, depth: depth), maxTokens: 320) ?? ""
        let parsed = ResearchPrompts.parsePlan(out)
        let qCount = depth == .detailed ? 6 : 3
        let questions = parsed.questions.count >= 2 ? Array(parsed.questions.prefix(qCount))
            : ResearchPrompts.fallbackQuestions(topic, depth: depth)
        var queries = [topic]
        for q in parsed.queries.prefix(depth == .detailed ? 5 : 2)
        where !queries.contains(where: { $0.lowercased() == q.lowercased() }) {
            queries.append(q)
        }
        Log.assistant.notice("research plan: \(questions.count) questions, \(queries.count) queries")
        return (questions, queries)
    }

    /// Reads candidates in order until `want` new pages about the topic are in, extracting facts from each.
    private func readAndExtract(_ candidates: [WebSearch.Hit], want: Int, questions: [String]) async {
        var added = 0
        var queue = candidates.filter { h in !sources.contains { Self.canonical($0.url) == Self.canonical(h.url) } }[...]
        while added < want, !queue.isEmpty, goOn {
            let batch = Array(queue.prefix(4))
            queue = queue.dropFirst(4)
            step("Reading \(batch.count) pages (\(sources.count) read so far)",
                 at: 0.3 + 0.45 * Double(sources.count) / Double(max(maxSources, 1)))
            let pages = await withTaskGroup(of: (Int, PageReader.Page?).self) { group in
                for (i, hit) in batch.enumerated() { group.addTask { (i, await PageReader.read(hit.url)) } }
                var out: [(Int, PageReader.Page?)] = []
                for await r in group { out.append(r) }
                return out.sorted { $0.0 < $1.0 }.map(\.1)
            }
            for (hit, page) in zip(batch, pages) where added < want && goOn {
                // Same page under another address (redirects, "/" or not) counts once.
                guard let page, !sources.contains(where: { Self.canonical($0.url) == Self.canonical(page.url) }),
                      !seenTexts.contains(String(page.text.prefix(1500))),
                      ResearchFacts.mentions(page.title + "\n" + page.text, topic: topic) else {
                    skipped += 1
                    continue
                }
                seenTexts.insert(String(page.text.prefix(1500)))
                let n = sources.count + 1
                let official = ResearchFacts.isOfficial(page.url.host ?? "", topic: topic)
                sources.append(Source(n: n, url: page.url, title: page.title.isEmpty ? hit.title : page.title,
                                      official: official))
                if official { officialLinks += page.links }
                added += 1
                for (c, chunk) in Self.chunks(page.text, max: 4500).prefix(chunksPerPage).enumerated() where goOn {
                    step("Reading source \(n): \(page.url.host ?? "")" + (c > 0 ? " (part 2)" : ""),
                         at: 0.3 + 0.45 * Double(n - 1) / Double(max(maxSources, 1)))
                    guard let out = await ask(
                        system: ResearchPrompts.extractSystem,
                        user: ResearchPrompts.extract(topic: topic, questions: questions, title: page.title,
                                                      host: page.url.host ?? "", text: chunk, lines: factsPerChunk),
                        maxTokens: 400) else { continue }
                    let found = ResearchFacts.parse(out, questions: questions.count)
                    let kept = found.filter { ResearchFacts.isGrounded($0.text, in: chunk) }
                    for f in found { onFact?(f.text, kept.contains { $0.text == f.text }, page.url.host ?? "") }
                    proposed += found.count
                    facts += kept.map { ResearchFact(question: $0.question, text: $0.text, sources: [n]) }
                    Log.assistant.notice("research source \(n): \(found.count) facts, \(kept.count) grounded")
                }
            }
        }
    }

    /// nil when stopped while writing (nothing half-written is spoken or saved).
    private func write(questions: [String], queries: [String]) async -> Result? {
        var sections: [Section] = []
        if depth == .detailed {
            let answered = questions.indices.filter { q in facts.contains { $0.question == q + 1 } }
            for (i, q) in answered.enumerated() {
                guard !isCancelled else { return nil }
                step("Writing section \(i + 1) of \(answered.count)", at: 0.75 + 0.2 * Double(i) / Double(max(answered.count, 1)))
                let own = Array(facts.filter { $0.question == q + 1 }.prefix(12))
                let text = await worded(ResearchPrompts.section(topic: topic, question: questions[q], facts: own), facts: own)
                sections.append(Section(question: questions[q], text: text, facts: own))
            }
        }
        guard !isCancelled else { return nil }
        step("Writing the summary", at: 0.96)
        let top = Self.roundRobin(facts, questions: questions.count, limit: 14)
        let summary = top.isEmpty ? "" : await worded(ResearchPrompts.summary(topic: topic, facts: top, sentences: 4),
                                                      facts: top)
        guard !isCancelled else { return nil }
        let missing = questions.enumerated().filter { q in !facts.contains { $0.question == q.offset + 1 } }.map(\.element)
        return Result(topic: topic, depth: depth, language: language, summary: summary, sections: sections,
                      facts: facts, missing: missing, sources: sources, queries: queries, pagesSkipped: skipped,
                      factsProposed: proposed, seconds: Int(Date.now.timeIntervalSince(started)), engine: searchEngine.title + searchNote,
                      started: started, stoppedEarly: overTime, searchLimited: limited)
    }

    /// The model's wording, checked: only real source numbers kept, and a sentence whose numbers are not in the facts
    /// it stands on is dropped (the 4B can invent "5,000 investors [2]"). The facts themselves if nothing is left.
    private func worded(_ user: String, facts own: [ResearchFact]) async -> String {
        let valid = Set(own.flatMap(\.sources))
        if let out = await ask(system: ResearchPrompts.writeSystem(language), user: user, maxTokens: 380, temperature: 0.2) {
            let clean = ResearchPrompts.checkedProse(ResearchPrompts.keepingValidCitations(out, valid: valid), facts: own)
            if clean.count >= 40 { return clean }
        }
        return own.map { $0.text + " " + $0.sources.map { "[\($0)]" }.joined() }.joined(separator: " ")
    }

    /// `at`: the job's stage as a fraction — plan 0–5%, search to 25%, reading to 75%, writing to 100%.
    private func step(_ what: String, at p: Double? = nil) {
        if let p { progress = max(progress, min(p, 0.99)) }
        onStep?(what, progress)
    }

    /// The engine said "too many": no more searching in this job, and none for 10 minutes in the next ones —
    /// a bot check is never pushed past.
    private var limited = false
    /// Per engine: DuckDuckGo's bot check says nothing about Tavily's quota.
    private static var limitedAt: [WebSearch.Engine: Date] = [:]

    private func search(_ query: String, count: Int) async -> [WebSearch.Hit] {
        if let at = Self.limitedAt[searchEngine], Date.now.timeIntervalSince(at) < 600 { limited = true; return [] }
        if searches > 0 { try? await Task.sleep(for: searchEngine.pause) }
        guard !isCancelled else { return [] }
        searches += 1
        let r = await WebSearch.search(query, count: count, engine: searchEngine)
        if r.limited {
            limited = true
            Self.limitedAt[searchEngine] = .now
            Log.assistant.notice("research: search engine limited")
        }
        return r.hits
    }
    private var searches = 0

    /// One key per page: https, no "www.", no trailing "/", no fragment.
    nonisolated static func canonical(_ url: URL) -> String {
        var s = url.absoluteString.lowercased()
        if s.hasPrefix("http://") { s = "https://" + s.dropFirst(7) }
        s = s.replacingOccurrences(of: "https://www.", with: "https://")
        if let hash = s.firstIndex(of: "#") { s = String(s[..<hash]) }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    // MARK: - Pure helpers (tested)

    /// One list from all searches: a page found by several queries ranks higher, the topic's own site first, at most
    /// two pages per site, login walls out.
    nonisolated static func rank(_ hits: [(hit: WebSearch.Hit, score: Int)], topic: String) -> [WebSearch.Hit] {
        var score: [URL: Int] = [:]
        var first: [URL: WebSearch.Hit] = [:]
        let compact = ResearchFacts.variants(of: ResearchFacts.normalized(topic)).map { $0.replacingOccurrences(of: " ", with: "") }
        for (hit, s) in hits {
            let host = hit.url.host?.lowercased() ?? ""
            guard !unreadableHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { continue }
            var bonus = 0
            if ResearchFacts.isOfficial(host, topic: topic)
                || compact.contains(where: { host.replacingOccurrences(of: "-", with: "").contains($0) }) { bonus += 15 }
            if ResearchFacts.mentions(hit.title + " " + hit.snippet, topic: topic) { bonus += 5 }
            score[hit.url, default: 0] += s + (first[hit.url] == nil ? bonus : 0)
            if first[hit.url] == nil { first[hit.url] = hit }
        }
        var perHost: [String: Int] = [:]
        return score.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.absoluteString < $1.key.absoluteString }
            .compactMap { first[$0.key] }
            .filter { hit in
                let host = hit.url.host ?? ""
                perHost[host, default: 0] += 1
                return perHost[host, default: 0] <= 2
            }
    }

    /// The own-site pages worth reading, by what their link says: FAQ, how it works, about, prices, team, contacts.
    nonisolated static func bestOwnLinks(_ links: [PageText.Link], read: Set<String>, limit: Int) -> [PageText.Link] {
        let wanted: [(String, Int)] = [
            (#"faq|savol|вопрос|questions"#, 10), (#"how.?it.?works|как.?это|qanday"#, 9),
            (#"about|о.?нас|о.?компании|biz.?haqimizda|kompaniya"#, 8), (#"price|pricing|tarif|цен|narx|package|пакет"#, 8),
            (#"invest|инвест"#, 6), (#"team|команд|jamoa|management|руковод"#, 6), (#"contact|контакт|aloqa"#, 3),
            (#"compliance|license|лиценз|litsenz|document|документ"#, 5), (#"return|доход|daromad|dividend"#, 6),
        ]
        // The same page in another language (/en/faq, /ru/faq) is one page: read once.
        func page(_ key: String) -> String {
            key.replacingOccurrences(of: #"^(https://[^/]+)/(en|ru|uz|oz|kk|tj)(/|$)"#, with: "$1/", options: .regularExpression)
        }
        var seen = Set(read.map(page))
        let scored = links.compactMap { link -> (PageText.Link, Int)? in
            let key = page(canonical(link.url))
            guard !seen.contains(key) else { return nil }
            seen.insert(key)
            let hay = (link.text + " " + link.url.path).lowercased()
            let score = wanted.reduce(0) { $0 + (hay.range(of: $1.0, options: .regularExpression) != nil ? $1.1 : 0) }
            return score > 0 ? (link, score) : nil
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
    }

    /// Splits at line ends into pieces of at most `max` characters.
    nonisolated static func chunks(_ text: String, max: Int) -> [String] {
        var out: [String] = []
        var current = ""
        for line in text.components(separatedBy: "\n") {
            if current.count + line.count + 1 > max, !current.isEmpty {
                out.append(current)
                current = ""
            }
            current += (current.isEmpty ? "" : "\n") + String(line.prefix(max))
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    /// Facts for the summary: taken question by question in turn, so one question can't fill it.
    nonisolated static func roundRobin(_ facts: [ResearchFact], questions: Int, limit: Int) -> [ResearchFact] {
        let byQ = (1...max(questions, 1)).map { q in facts.filter { $0.question == q } }
        var out: [ResearchFact] = []
        var i = 0
        while out.count < limit, byQ.contains(where: { $0.count > i }) {
            for list in byQ where list.count > i && out.count < limit { out.append(list[i]) }
            i += 1
        }
        return out
    }

    /// A question as search words: "Who owns and runs Bridge II?" → "owns runs".
    nonisolated static func keywords(_ question: String) -> String {
        ResearchFacts.normalized(question).components(separatedBy: CharacterSet.letters.inverted)
            .filter { $0.count >= 4 && !ResearchFacts.stop.contains($0) && !["what", "does", "when", "where", "кто", "какие", "какой"].contains($0) }
            .prefix(5).joined(separator: " ")
    }
}
