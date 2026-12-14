import Foundation

/// The research report as a page: summary, sections with [n] links to their sources, what was not found, every fact
/// with its sources, and the source list. Built by code from the run's result — the model's text is escaped like any
/// other untrusted string (pages it read can contain anything). Light and dark, works on a phone.
enum ResearchReport {
    static var folder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Aethera/Research", isDirectory: true)
    }

    /// Writes the page and returns where it is.
    static func save(_ r: ResearchRun.Result, in folder: URL = folder) -> URL? {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HHmm"
        let url = folder.appendingPathComponent("\(slug(r.topic)) — research \(f.string(from: r.started)).html")
        guard (try? html(r).write(to: url, atomically: true, encoding: .utf8)) != nil else { return nil }
        return url
    }

    /// What Aethera says when the job ends (no source numbers — they are for reading).
    nonisolated static func spoken(_ r: ResearchRun.Result) -> String {
        let summary = r.summary.replacingOccurrences(of: #"\s*\[\d{1,3}\]"#, with: "", options: .regularExpression)
        guard !summary.isEmpty else {
            return r.language == .russian ? "Про \(r.topic) в открытых источниках ничего не нашлось."
                : "I found nothing about \(r.topic) in public sources."
        }
        return summary
    }

    nonisolated static func slug(_ s: String) -> String {
        let cleaned = s.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return String(cleaned.prefix(60)).isEmpty ? "Research" : String(cleaned.prefix(60))
    }

    // MARK: - Page

    nonisolated static func html(_ r: ResearchRun.Result) -> String {
        let ru = r.language == .russian
        func t(_ en: String, _ rus: String) -> String { ru ? rus : en }
        let f = DateFormatter()
        f.locale = Locale(identifier: ru ? "ru_RU" : "en_US")
        f.dateFormat = "d MMMM yyyy, HH:mm"
        let pairs: [(String, String)] = [
            (String(r.sources.count), t("sources read", "источников прочитано")),
            (String(r.facts.count), t("facts checked", "фактов проверено")),
            (String(max(1, r.seconds / 60)), t("minutes", "минут")),
            (String(r.queries.count), t("searches", "поисков")),
        ]
        let stats: String = pairs.map { (p: (String, String)) -> String in
            "<div class=k><b>\(esc(p.0))</b><span>\(esc(p.1))</span></div>"
        }.joined()

        var body: String = "<header><p class=eyebrow>\(esc(t("Research", "Исследование"))) · \(esc(f.string(from: r.started)))</p>"
            + "<h1>\(esc(r.topic))</h1><div class=kpis>\(stats)</div></header>"
        body += "<section class=card><h2>\(esc(t("Summary", "Кратко")))</h2><p>\(cited(r.summary))</p></section>"
        let factsLabel = esc(t("Facts from the sources", "Факты из источников"))
        for (i, s) in r.sections.enumerated() {
            let head: String = "<section class=card><h2><span class=num>\(i + 1)</span>\(esc(s.question))</h2>"
            let text: String = "<p>\(cited(s.text))</p>"
            let items: String = s.facts.map { (f: ResearchFact) -> String in "<li>\(esc(f.text)) \(links(f.sources))</li>" }.joined()
            let details: String = "<details><summary>\(factsLabel) (\(s.facts.count))</summary><ul>\(items)</ul></details>"
            body += head + text + details + "</section>"
        }
        if r.sections.isEmpty, !r.facts.isEmpty {
            let items: String = r.facts.prefix(30).map { (f: ResearchFact) -> String in
                "<li>\(esc(f.text)) \(links(f.sources))</li>"
            }.joined()
            body += "<section class=card><h2>\(factsLabel)</h2><ul>\(items)</ul></section>"
        }
        if !r.missing.isEmpty {
            let items: String = r.missing.map { (q: String) -> String in "<li>\(esc(q))</li>" }.joined()
            let title: String = esc(t("Not found in public sources", "Не найдено в открытых источниках"))
            body += "<section class='card warn'><h2>\(title)</h2><ul>\(items)</ul></section>"
        }
        let sourceItems: String = r.sources.map { (s: ResearchRun.Source) -> String in
            let link: String = "<a href=\"\(esc(s.url.absoluteString))\">\(esc(s.title))</a>"
            let own: String = s.official ? " · " + esc(t("the company's own site", "сайт самой компании")) : ""
            return "<li id=s\(s.n)>\(link)<small>\(esc(s.url.host ?? ""))\(own)</small></li>"
        }.joined()
        body += "<section class=card><h2>\(esc(t("Sources", "Источники")))</h2><ol class=src>\(sourceItems)</ol></section>"
        var notes = [t("Written by the AI connected in Aethera's settings; web search: ",
                        "Написано ИИ, подключённым в настройках Aethera; поиск: ") + r.engine + "."]
        notes.append(t("Every fact was checked against the page it came from. Check important facts at the source.",
                       "Каждый факт сверен со страницей, откуда он взят. Важное проверьте по источнику."))
        if r.searchLimited {
            notes.append(t("The search engine limited the number of searches — fewer sources than planned. Settings → Research: pick Tavily or SearXNG.",
                           "Поисковик ограничил число запросов — источников меньше, чем планировалось. Настройки → Research: выберите Tavily или SearXNG."))
        }
        if r.stoppedEarly { notes.append(t("Stopped at the time limit — some pages were not read.", "Остановлено по времени — часть страниц не прочитана.")) }
        notes.append(t("Searches: ", "Поиски: ") + r.queries.joined(separator: " · "))
        let noteItems: String = notes.map { (n: String) -> String in "<p>\(esc(n))</p>" }.joined()
        body += "<footer>\(noteItems)</footer>"

        return """
        <!doctype html><html lang="\(ru ? "ru" : "en")"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1"><title>\(esc(r.topic))</title><style>
        :root{--bg:#f6f7f9;--card:#fff;--ink:#14171c;--muted:#5d6673;--line:#e3e6eb;--accent:#2f5bea;--warn:#b26a00;--warnbg:#fff7e8}
        @media (prefers-color-scheme:dark){:root{--bg:#0e1013;--card:#171a1f;--ink:#e9ecf1;--muted:#98a1ad;--line:#272b33;--accent:#7c9cff;--warn:#f0b35a;--warnbg:#241c10}}
        *{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font:16px/1.6 -apple-system,BlinkMacSystemFont,"SF Pro Text",sans-serif}
        main{max-width:860px;margin:0 auto;padding:40px 20px 64px}
        .eyebrow{margin:0;color:var(--muted);font-size:13px;letter-spacing:.06em;text-transform:uppercase}
        h1{font-size:40px;line-height:1.1;margin:8px 0 24px}
        .kpis{display:grid;grid-template-columns:repeat(4,1fr);gap:12px;margin-bottom:24px}
        .k{background:var(--card);border:1px solid var(--line);border-radius:14px;padding:14px 16px}
        .k b{display:block;font-size:28px}.k span{color:var(--muted);font-size:13px}
        .card{background:var(--card);border:1px solid var(--line);border-radius:16px;padding:22px 24px;margin:0 0 16px}
        .card h2{font-size:19px;margin:0 0 10px;display:flex;gap:10px;align-items:baseline}
        .num{color:var(--accent);font-variant-numeric:tabular-nums}
        .warn{background:var(--warnbg);border-color:var(--warn)}.warn h2{color:var(--warn)}
        a{color:var(--accent);text-decoration:none}a:hover{text-decoration:underline}
        a.c{font-size:12px;vertical-align:super;margin-left:1px;padding:0 3px;border-radius:4px;background:color-mix(in srgb,var(--accent) 14%,transparent)}
        details{margin-top:12px;color:var(--muted)}summary{cursor:pointer;font-size:14px}details li{margin:6px 0}
        .src li{margin:8px 0;word-break:break-word}.src small{display:block;color:var(--muted)}
        footer{color:var(--muted);font-size:13px;margin-top:24px}
        @media (max-width:640px){h1{font-size:30px}.kpis{grid-template-columns:repeat(2,1fr)}.card{padding:18px}}
        </style></head><body><main>\(body)</main></body></html>
        """
    }

    /// Escaped text with each "[n]" turned into a link to source n.
    nonisolated static func cited(_ text: String) -> String {
        esc(text).replacing(#/\[(\d{1,3})\]/#) { m in "<a class=c href=\"#s\(m.output.1)\">\(m.output.1)</a>" }
    }

    nonisolated static func links(_ sources: [Int]) -> String {
        sources.map { "<a class=c href=\"#s\($0)\">\($0)</a>" }.joined()
    }

    nonisolated static func esc(_ s: String) -> String { DashboardMaker.esc(s) }
}
