import Foundation

/// Web search for research mode, called directly (no browser). Engines (owner 2026-11-14: Tavily and SearXNG as
/// choices in Settings): Tavily and Brave APIs (developer keys from `credentials` → Info.plist), SearXNG on this Mac
/// (scripts/install-searxng.sh, honest mode — no browser disguise), and DuckDuckGo's plain-HTML page, which needs
/// nothing and is always the last resort.
enum WebSearch {
    enum Engine: String, Sendable, CaseIterable {
        case tavily, brave, browser, searxng, duckDuckGo

        var title: String {
            switch self {
            case .tavily: "Tavily"
            case .brave: "Brave Search"
            case .browser: "Aethera's browser"
            case .searxng: "SearXNG (on this Mac)"
            case .duckDuckGo: "DuckDuckGo"
            }
        }

        /// The name in the interface language (Settings). `title` stays English: the research report names it.
        var displayTitle: String {
            switch self {
            case .browser: String(localized: "Aethera's browser")
            case .searxng: String(localized: "SearXNG (on this Mac)")
            case .tavily, .brave, .duckDuckGo: title
            }
        }

        /// Pause between searches of one job: DuckDuckGo bot-checks after ~10 quick queries (measured 2026-11-14);
        /// Brave's free plan allows 1 per second; Tavily's free plan 100 a minute; each SearXNG query fans out to
        /// several engines, so it goes gently too.
        var pause: Duration {
            switch self {
            case .tavily: .milliseconds(700)
            case .brave: .milliseconds(1100)
            case .browser: .milliseconds(2000)  // a person's pace in a real browser
            case .searxng: .milliseconds(1500)
            case .duckDuckGo: .milliseconds(2500)
            }
        }
    }

    /// What can run on this Mac right now.
    struct Availability: Sendable, Equatable {
        var tavily: Bool
        var brave: Bool
        var searxng: Bool

        func has(_ e: Engine) -> Bool {
            switch e {
            case .tavily: tavily
            case .brave: brave
            case .searxng: searxng
            case .browser, .duckDuckGo: true
            }
        }
    }

    nonisolated static var availability: Availability {
        Availability(tavily: tavilyKey != nil, brave: braveKey != nil, searxng: LocalSearXNG.isInstalled)
    }

    /// The engine a job uses: the owner's choice when it can run, else the first that can in the order Tavily, Brave,
    /// Aethera's browser, SearXNG, DuckDuckGo — a missing key never stops research; the report names the engine.
    nonisolated static func resolve(_ choice: AppSettings.ResearchSearch, _ a: Availability) -> Engine {
        if let wanted = choice.engine, a.has(wanted) { return wanted }
        return Engine.allCases.first(where: a.has) ?? .duckDuckGo
    }
    struct Hit: Sendable, Equatable {
        let title: String
        let url: URL
        let snippet: String
    }

    static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    /// The Settings line under the picker: what is ready, what research uses now, how to add the rest.
    nonisolated static func status(_ choice: AppSettings.ResearchSearch, _ a: Availability) -> String {
        let ready = Engine.allCases.filter(a.has).map(\.displayTitle).joined(separator: ", ")
        var lines = [String(localized: "Ready: \(ready). Research uses \(resolve(choice, a).displayTitle).")]
        if !a.tavily {
            lines.append(String(localized: "Tavily: add TAVILY_API_KEY to credentials and rebuild — free 1,000 searches a month, no card."))
        }
        if !a.searxng {
            lines.append(String(localized: "SearXNG: run scripts/install-searxng.sh — honest mode, no browser disguise."))
        }
        return lines.joined(separator: "\n")
    }

    nonisolated static var braveKey: String? { infoKey("AetheraBraveSearchKey") }
    nonisolated static var tavilyKey: String? { infoKey("AetheraTavilyKey") }

    private nonisolated static func infoKey(_ name: String) -> String? {
        let key = Bundle.main.object(forInfoDictionaryKey: name) as? String
        return key.flatMap { $0.isEmpty ? nil : $0 }
    }

    struct Results: Sendable {
        var hits: [Hit]
        /// The engine refused (DuckDuckGo's bot check, Brave's rate limit) — stop asking, don't push past it.
        var limited = false
    }

    /// Up to `count` results for `query` from `engine`; empty on any failure (the job carries on with the other
    /// queries). A refusal ("too many", plan used up, bot check) comes back as `limited` — never retried around.
    static func search(_ query: String, count: Int = 8, engine: Engine) async -> Results {
        var r: Results
        switch engine {
        case .tavily:
            guard let key = tavilyKey else { return Results(hits: []) }
            r = await tavily(query, count: count, key: key)
        case .brave:
            guard let key = braveKey else { return Results(hits: []) }
            r = await brave(query, count: count, key: key)
        case .browser: r = await BrowserSearch.search(query, count: count)
        case .searxng: r = await searxng(query)
        case .duckDuckGo: r = await duckDuckGo(query)
        }
        r.hits = Array(r.hits.prefix(count))
        return r
    }

    private static func tavily(_ query: String, count: Int, key: String) async -> Results {
        guard let url = URL(string: "https://api.tavily.com/search") else { return Results(hits: []) }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let body: [String: Any] = ["query": query, "max_results": min(max(count, 1), 20), "search_depth": "basic"]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let status = (resp as? HTTPURLResponse)?.statusCode else { return Results(hits: []) }
        // 429 too many requests; 432 plan limit (the free 1,000 credits used up); 433 pay-as-you-go limit.
        guard status == 200 else { return Results(hits: [], limited: [429, 432, 433].contains(status)) }
        return Results(hits: parseTavily(data))
    }

    private static func searxng(_ query: String) async -> Results {
        var c = URLComponents(url: LocalSearXNG.base.appendingPathComponent("search"), resolvingAgainstBaseURL: false)
        c?.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "format", value: "json")]
        guard let url = c?.url else { return Results(hits: []) }
        guard let (data, resp) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 20)),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return Results(hits: []) }
        return parseSearXNG(data)
    }

    private static func brave(_ query: String, count: Int, key: String) async -> Results {
        var c = URLComponents(string: "https://api.search.brave.com/res/v1/web/search")
        c?.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "count", value: String(min(count, 20)))]
        guard let url = c?.url else { return Results(hits: []) }
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(key, forHTTPHeaderField: "X-Subscription-Token")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let status = (resp as? HTTPURLResponse)?.statusCode else { return Results(hits: []) }
        guard status == 200 else { return Results(hits: [], limited: status == 429) }
        return Results(hits: parseBrave(data))
    }

    private static func duckDuckGo(_ query: String) async -> Results {
        guard let url = URL(string: "https://html.duckduckgo.com/html/") else { return Results(hits: []) }
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.httpMethod = "POST"
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [URLQueryItem(name: "q", value: query)]
        req.httpBody = form.percentEncodedQuery?.data(using: .utf8)
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let status = (resp as? HTTPURLResponse)?.statusCode else { return Results(hits: []) }
        let html = String(decoding: data, as: UTF8.self)
        if status == 202 || html.contains("anomaly-modal") || html.contains("anomaly.js") {
            return Results(hits: [], limited: true)
        }
        guard status == 200 else { return Results(hits: []) }
        return Results(hits: parseDuckDuckGo(html))
    }

    // MARK: - Parsing (pure, tested)

    nonisolated static func parseTavily(_ data: Data) -> [Hit] {
        struct Response: Decodable {
            struct Item: Decodable { let title: String?; let url: String?; let content: String? }
            let results: [Item]?
        }
        guard let r = try? JSONDecoder().decode(Response.self, from: data) else { return [] }
        return (r.results ?? []).compactMap { item in
            guard let s = item.url, let url = URL(string: s), url.scheme?.hasPrefix("http") == true else { return nil }
            return Hit(title: PageText.plain(item.title ?? ""), url: url, snippet: PageText.plain(item.content ?? ""))
        }
    }

    /// SearXNG's JSON. No results while engines report a block (CAPTCHA, "too many requests", access denied,
    /// suspended) = limited: the engines behind it refused, so the job stops searching instead of pressing on.
    nonisolated static func parseSearXNG(_ data: Data) -> Results {
        struct Response: Decodable {
            struct Item: Decodable { let title: String?; let url: String?; let content: String? }
            let results: [Item]?
            let unresponsive_engines: [[String]]?
        }
        guard let r = try? JSONDecoder().decode(Response.self, from: data) else { return Results(hits: []) }
        var seen = Set<String>()
        let hits: [Hit] = (r.results ?? []).compactMap { item in
            guard let s = item.url, let url = URL(string: s), url.scheme?.hasPrefix("http") == true,
                  seen.insert(url.absoluteString).inserted else { return nil }
            return Hit(title: PageText.plain(item.title ?? ""), url: url, snippet: PageText.plain(item.content ?? ""))
        }
        let refusals = (r.unresponsive_engines ?? []).compactMap { $0.last?.lowercased() }
            .filter { $0.contains("captcha") || $0.contains("too many") || $0.contains("access denied") || $0.contains("suspended") }
        return Results(hits: hits, limited: hits.isEmpty && !refusals.isEmpty)
    }

    nonisolated static func parseBrave(_ data: Data) -> [Hit] {
        struct Response: Decodable {
            struct Web: Decodable { let results: [Item]? }
            struct Item: Decodable { let title: String?; let url: String?; let description: String? }
            let web: Web?
        }
        guard let r = try? JSONDecoder().decode(Response.self, from: data) else { return [] }
        return (r.web?.results ?? []).compactMap { item in
            guard let s = item.url, let url = URL(string: s), url.scheme?.hasPrefix("http") == true else { return nil }
            return Hit(title: PageText.plain(item.title ?? ""), url: url, snippet: PageText.plain(item.description ?? ""))
        }
    }

    /// DuckDuckGo's no-JS page: each result is `a.result__a` (title + link) followed by `a.result__snippet`.
    /// Ads carry `result--ad` and are skipped; redirect links (`/l/?uddg=`) are unwrapped.
    nonisolated static func parseDuckDuckGo(_ html: String) -> [Hit] {
        let blocks = html.components(separatedBy: #"<div class="result "#).dropFirst()
        var seen = Set<String>()
        var hits: [Hit] = []
        for block in blocks where !block.prefix(200).contains("result--ad") {
            guard let link = block.firstMatch(of: #/class="result__a"[^>]*href="([^"]+)"[^>]*>(.*?)</a>/#),
                  let url = unwrap(String(link.output.1)) else { continue }
            let key = url.absoluteString
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            let snippet = block.firstMatch(of: #/class="result__snippet"[^>]*>(.*?)</a>/#).map { String($0.output.1) } ?? ""
            hits.append(Hit(title: PageText.plain(String(link.output.2)), url: url, snippet: PageText.plain(snippet)))
        }
        return hits
    }

    nonisolated static func unwrap(_ href: String) -> URL? {
        let h = PageText.entities(href)
        if h.contains("duckduckgo.com/l/"), let c = URLComponents(string: h.hasPrefix("//") ? "https:" + h : h),
           let target = c.queryItems?.first(where: { $0.name == "uddg" })?.value {
            return URL(string: target)
        }
        guard let url = URL(string: h), url.scheme == "https" || url.scheme == "http" else { return nil }
        return url
    }
}
