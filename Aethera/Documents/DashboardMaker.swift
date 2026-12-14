import AppKit

/// "Make a dashboard from sales.xlsx": an HTML page with the key numbers, a bar chart and the table — every number
/// computed in code (TableStats), charts drawn as inline SVG (no internet, no libraries), light and dark. Saved in
/// ~/Documents/Aethera/Dashboards and opened in the owner's browser.
enum DashboardMaker {
    static var folder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Aethera/Dashboards", isDirectory: true)
    }

    struct Result: Sendable {
        let url: URL
        let facts: String
    }

    /// The page's words follow the user (owner 2026-12-14): Uzbek when the request was heard or typed in Uzbek (Uzbek
    /// is fine in texts), otherwise the language Aethera answers in. Column names stay as they are in the file.
    enum Language: String, Sendable {
        case english = "en", russian = "ru", uzbek = "uz"

        static func of(request: String, reply: SpokenLanguage, heardUzbek: Bool = false) -> Language {
            heardUzbek || reply == .uzbek || UzbekText.mostlyUzbek(request) ? .uzbek : reply == .russian ? .russian : .english
        }

        var rows: String { self == .uzbek ? "qator" : self == .russian ? "всего строк" : "rows" }
        func total(_ column: String) -> String {
            self == .uzbek ? "\(column) — jami" : self == .russian ? "\(column) — итого" : "\(column) — total"
        }
        func average(_ value: String) -> String {
            self == .uzbek ? "oʻrtacha \(value)" : self == .russian ? "в среднем \(value)" : "average \(value)"
        }
        func by(_ value: String, _ label: String) -> String {
            self == .uzbek ? "\(label) boʻyicha \(value)" : self == .russian ? "\(value) по «\(label)»" : "\(value) by \(label)"
        }
        var data: String { self == .uzbek ? "Maʼlumotlar" : self == .russian ? "Данные" : "Data" }
        var first100: String {
            self == .uzbek ? " (birinchi 100 qator)" : self == .russian ? " (первые 100 строк)" : " (first 100 rows)"
        }
        func madeFrom(_ file: String, rows: Int) -> String {
            self == .uzbek ? "Aethera \(file) faylidan yasadi — \(rows) qator"
                : self == .russian ? "Сделано Aethera из \(file) — строк: \(rows)"
                : "Made by Aethera from \(file) — \(rows) rows"
        }
        var dashboard: String { self == .russian ? "дашборд" : "dashboard" }
    }

    static func make(_ doc: DocumentReader.Document, language: Language = .english, in folder: URL = folder) -> Result? {
        guard doc.table.count > 1 else { return nil }
        let stats = TableStats(doc.table)
        let numeric = stats.values
        let category = stats.breakdown?.label
        let html = page(doc.name, stats, numeric: numeric, category: category, language: language)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = (doc.name as NSString).deletingPathExtension
        let url = folder.appendingPathComponent("\(base) — dashboard.html")
        guard (try? html.write(to: url, atomically: true, encoding: .utf8)) != nil else { return nil }
        let chart = chartSpec(stats, numeric: numeric, category: category)
        let facts = "Made a dashboard from \(doc.name): \(stats.rows.count) rows"
            + (chart.map { ", a chart of \($0.value) by \($0.label)" } ?? "")
            + "; saved in \(folder.path.replacingOccurrences(of: NSHomeDirectory() + "/", with: ""))."
        return Result(url: url, facts: facts)
    }

    private static func chartSpec(_ s: TableStats, numeric: [Int], category: Int?) -> (label: String, value: String)? {
        guard let c = category, let v = numeric.first else { return nil }
        return (s.columns[c].name, s.columns[v].name)
    }

    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func page(_ name: String, _ s: TableStats, numeric: [Int], category: Int?, language l: Language) -> String {
        let kpis = ["<div class=k><b>\(s.rows.count)</b><span>\(l.rows)</span></div>"]
            + numeric.prefix(4).map { i in
                let c = s.columns[i]
                return "<div class=k><b>\(esc(TableStats.fmt(c.sum)))</b><span>\(esc(l.total(c.name)))</span>"
                    + "<small>\(esc(l.average(TableStats.fmt(c.average))))</small></div>"
            }
        var chart = ""
        if let c = category, let v = numeric.first {
            let data = s.grouped(label: c, value: v)
            let top = max(data.map(\.1).max() ?? 1, 1)
            let rows = data.enumerated().map { i, d in
                let w = Int(560 * d.1 / top), y = i * 30
                return "<text x=0 y=\(y + 19) class=l>\(esc(String(d.0.prefix(22))))</text>"
                    + "<rect x=170 y=\(y + 4) width=\(max(w, 2)) height=20 rx=5 class=bar></rect>"
                    + "<text x=\(178 + w) y=\(y + 19) class=v>\(esc(TableStats.fmt(d.1)))</text>"
            }.joined()
            chart = "<section><h2>\(esc(l.by(s.columns[v].name, s.columns[c].name)))</h2>"
                + "<svg viewBox='0 0 820 \(data.count * 30 + 8)' role=img>\(rows)</svg></section>"
        }
        let head = s.header.map { "<th>\(esc($0))</th>" }.joined()
        let body = s.rows.prefix(100).map { r in "<tr>" + r.map { "<td>\(esc($0))</td>" }.joined() + "</tr>" }.joined()
        return """
        <!doctype html><html lang=\(l.rawValue)><head><meta charset=utf-8><meta name=viewport content="width=device-width, initial-scale=1">
        <title>\(esc(name)) — \(l.dashboard)</title><style>
        :root{--bg:#f6f7fb;--card:#fff;--ink:#11152a;--mute:#5b6075;--line:#e3e6ef;--accent:#14319F}
        @media(prefers-color-scheme:dark){:root{--bg:#0d0f18;--card:#161a28;--ink:#eef0f7;--mute:#9aa0b5;--line:#262b3d;--accent:#8fa8ff}}
        body{margin:0;background:var(--bg);color:var(--ink);font:15px/1.45 -apple-system,system-ui,sans-serif}
        main{max-width:1100px;margin:auto;padding:32px 20px}h1{font-size:28px;margin:0 0 4px}p.s{color:var(--mute);margin:0 0 24px}
        .ks{display:grid;grid-template-columns:repeat(auto-fit,minmax(190px,1fr));gap:14px;margin-bottom:22px}
        .k,section{background:var(--card);border:1px solid var(--line);border-radius:16px;padding:18px}
        .k b{display:block;font-size:30px;color:var(--accent)}.k span{color:var(--mute)}.k small{display:block;color:var(--mute);margin-top:4px}
        section{margin-bottom:22px;overflow:auto}h2{font-size:17px;margin:0 0 12px}
        svg .bar{fill:var(--accent)}svg text{fill:var(--ink);font-size:13px}svg .v{fill:var(--mute)}
        table{border-collapse:collapse;width:100%;font-size:13px}th,td{text-align:left;padding:7px 10px;border-bottom:1px solid var(--line);white-space:nowrap}
        th{position:sticky;top:0;background:var(--card)}</style></head><body><main>
        <h1>\(esc((name as NSString).deletingPathExtension))</h1><p class=s>\(esc(l.madeFrom(name, rows: s.rows.count)))</p>
        <div class=ks>\(kpis.joined())</div>\(chart)
        <section><h2>\(l.data)\(s.rows.count > 100 ? l.first100 : "")</h2><table><thead><tr>\(head)</tr></thead><tbody>\(body)</tbody></table></section>
        </main></body></html>
        """
    }
}

/// Which file the owner means: "this file" = the document in the front window, else the one selected in Finder;
/// otherwise its name words, newest match (all words first, then each word alone — "the total in the sales excel"
/// must still find sales.xlsx when "total" is not in the name).
@MainActor
enum DocumentLocator {
    nonisolated static let generic: Set = [
        "file", "files", "document", "doc", "docx", "excel", "xlsx", "spreadsheet", "sheet", "table", "word", "pdf",
        "csv", "powerpoint", "slides", "presentation", "deck", "dashboard", "chart", "graph", "make", "create", "build",
        "generate", "draw", "from", "of", "the", "my", "this", "that", "what", "whats", "read", "summarize", "summarise",
        "total", "sum", "average", "how", "many", "much", "rows", "is", "in", "inside", "show", "tell", "me", "about",
        "main", "key", "points", "biggest", "largest", "top", "explain", "overview", "jarvis", "please", "file's",
        "файл", "файле", "файла", "документ", "документе", "таблица", "таблице", "таблицу", "эксель", "экселе", "ворд",
        "пдф", "дашборд", "сделай", "создай", "построй", "из", "прочитай", "перескажи", "что", "в", "этот", "это",
        "этом", "мой", "моей", "моём", "моем", "по", "сколько", "итог", "сумма", "какая", "какой", "джарвис",
    ]

    static func locate(_ spoken: String) async -> URL? {
        let words = FileFinder.keywords(spoken).map { $0.lowercased() }
            .filter { !generic.contains($0) && $0.count >= 3 }
        let pointing = spoken.range(of: #"\b(this|selected|open|это|этот|этом|выделенн|открыт)"#,
                                    options: [.regularExpression, .caseInsensitive]) != nil
        if words.isEmpty || pointing, let here = await here() { return here }
        guard !words.isEmpty else { return nil }
        let kinds = Array(DocumentReader.extensions.keys)
        let scope = FileFinder.folder(in: spoken)
        if let all = await FileFinder.find(words, in: scope, extensions: kinds) { return all }
        for w in words.prefix(4) where words.count > 1 {
            if let one = await FileFinder.find([w], in: scope, extensions: kinds) { return one }
        }
        return nil
    }

    /// The readable file the owner is looking at: the front window's document, else Finder's selection.
    static func here() async -> URL? {
        let readable = { (u: URL) in DocumentReader.extensions[u.pathExtension.lowercased()] != nil }
        if let front = UIControl.frontDocument(), readable(front) { return front }
        return await finderSelection().flatMap { readable($0) ? $0 : nil }
    }

    /// The first item selected in Finder — osascript with a time limit (in-process AppleScript hung Aethera before).
    static func finderSelection() async -> URL? {
        let r = await ScriptActions.run("""
            tell application "Finder"
              set s to selection
              if (count of s) is 0 then return ""
              return POSIX path of (item 1 of s as alias)
            end tell
            """, timeout: 4)
        guard let path = r.output?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path)
    }
}
