import Foundation

/// Numbers from a spreadsheet are computed here, in code — never by the model (it invented counts before): per numeric
/// column the total, average, smallest and largest; per text column how many different values.
struct TableStats: Sendable, Equatable {
    struct Column: Sendable, Equatable {
        let name: String
        let numeric: Bool
        let count: Int
        let sum: Double
        let min: Double
        let max: Double
        /// Different values (for text columns: "12 different clients").
        let distinct: Int
        /// Dates ("2026-11-01", "01.11.2026") or named as a date ("Sana", "Дата") — a time line, never a group to chart
        /// (the 2026-12-14 sample chart was drawn by date, not by branch).
        let dated: Bool
        var average: Double { count > 0 ? sum / Double(count) : 0 }
        /// Numbers worth adding up — an ID, year, phone or code column is numeric but its total means nothing.
        var summable: Bool {
            numeric && !dated
                && name.range(of: #"^(id|no\.?|#|№|n|year|год|код|code|phone|телефон|tel|zip|index|индекс|inn|инн|stir)$|\b(id|year|phone)\b"#,
                              options: [.regularExpression, .caseInsensitive]) == nil
        }
    }

    let header: [String]
    let rows: [[String]]
    let columns: [Column]

    init(_ table: [[String]]) {
        let head = table.first ?? [], body = Array(table.dropFirst())
        header = head
        rows = body
        columns = head.indices.map { i in
            let cells = body.compactMap { $0.indices.contains(i) ? $0[i] : nil }
            let values = cells.compactMap(TableStats.number)
            let filled = cells.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
            let numeric = !values.isEmpty && Double(values.count) >= 0.8 * Double(max(filled, 1))
            let dates = cells.filter { $0.range(of: Self.datePattern, options: .regularExpression) != nil }.count
            let dated = (filled > 0 && Double(dates) >= 0.8 * Double(filled))
                || head[i].range(of: Self.dateName, options: [.regularExpression, .caseInsensitive]) != nil
            return Column(name: head[i].isEmpty ? "Column \(i + 1)" : head[i], numeric: numeric,
                          count: values.count, sum: values.reduce(0, +), min: values.min() ?? 0, max: values.max() ?? 0,
                          distinct: Set(cells).count, dated: dated)
        }
    }

    /// 2026-11-01, 2026/11/01, 01.11.2026, 1/11/26 — optionally with a time after.
    static let datePattern = #"^\s*(\d{4}[-./]\d{1,2}[-./]\d{1,2}|\d{1,2}[-./]\d{1,2}[-./]\d{2,4})([ T]\d{1,2}:\d{2}.*)?\s*$"#
    /// Excel keeps dates as day numbers (45962), so the name has to say it.
    static let dateName = #"^\s*(date|дата|sana|datum|time|время|vaqt|sana va vaqt|дата и время)\s*$"#

    /// "1 200 000", "1,200.50", "12%", "$300" → a number; text → nil.
    static func number(_ s: String) -> Double? {
        var t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\u{00A0}", with: "")
        guard !t.isEmpty else { return nil }
        t = t.replacingOccurrences(of: #"^[$€£₽]|\s?(so'm|сум|uzs|usd|руб|%)$"#, with: "",
                                   options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: " ", with: "")
        if t.contains(","), t.contains(".") { t = t.replacingOccurrences(of: ",", with: "") }
        else if t.filter({ $0 == "," }).count == 1, t.split(separator: ",").last?.count ?? 0 <= 2 {
            t = t.replacingOccurrences(of: ",", with: ".")
        } else { t = t.replacingOccurrences(of: ",", with: "") }
        return Double(t)
    }

    /// The facts the speaking model gets: size, every column with its computed numbers, the first rows.
    var facts: String {
        let cols = columns.map { c in
            c.summable ? "\(c.name): total \(Self.fmt(c.sum)), average \(Self.fmt(c.average)), from \(Self.fmt(c.min)) to \(Self.fmt(c.max))"
                : c.numeric ? "\(c.name): from \(Self.fmt(c.min)) to \(Self.fmt(c.max))"
                : "\(c.name): \(c.distinct) different values"
        }
        let sample = rows.prefix(8).map { $0.joined(separator: " | ") }.joined(separator: "; ")
        // "Who is the biggest client", "what sold most" need per-group totals — computed here, or the model guesses
        // from 8 sample rows.
        let by = categories.prefix(2).flatMap { c in
            values.prefix(2).map { v in
                ". \(columns[v].name) by \(columns[c].name), biggest first: "
                    + grouped(label: c, value: v, limit: 5).map { "\($0.0) \(Self.fmt($0.1))" }.joined(separator: ", ")
            }
        }.joined()
        return "\(rows.count) rows, columns: " + cols.joined(separator: "; ") + by + ". First rows: \(sample)"
    }

    /// A text column against a number column, summed per value, biggest first ("Amount by Client").
    func grouped(label: Int, value: Int, limit: Int = 12) -> [(String, Double)] {
        var sums: [String: Double] = [:]
        for r in rows where r.indices.contains(label) && r.indices.contains(value) {
            sums[r[label].isEmpty ? "—" : r[label], default: 0] += Self.number(r[value]) ?? 0
        }
        return sums.sorted { $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key) }
            .prefix(limit).map { ($0.key, $0.value) }
    }

    /// Number columns worth adding up, money first: "the biggest client" means by money — with quantity first the
    /// model named Anvar Savdo (65 units) instead of Zafar Opt (19.95M) (live test 2026-11-13).
    var values: [Int] {
        let money = #"(sum|сумм|amount|total|price|narx|цен|cost|revenue|выручк|tushum|sales|savdo|продаж|итог|jami|pul|деньг|usd|uzs|so'?m|\$)"#
        let all = columns.indices.filter { columns[$0].summable }
        let isMoney = { (i: Int) in columns[i].name.range(of: money, options: [.regularExpression, .caseInsensitive]) != nil }
        return all.filter(isMoney) + all.filter { !isMoney($0) }
    }

    /// Text columns whose values repeat (branch, product, client) — a date or a name per row is not a group. Fewest
    /// groups first (5 branches before 40 clients); a two-value column (yes/no) only after the others.
    var categories: [Int] {
        columns.indices
            .filter { !columns[$0].numeric && !columns[$0].dated && columns[$0].distinct > 1 && columns[$0].distinct < rows.count }
            .sorted { a, b in
                let ka = (columns[a].distinct < 3 ? 1 : 0, columns[a].distinct, a)
                let kb = (columns[b].distinct < 3 ? 1 : 0, columns[b].distinct, b)
                return ka < kb
            }
    }

    /// The main chart: money (or the first number) by the first group column.
    var breakdown: (label: Int, value: Int)? {
        guard let v = values.first, let c = categories.first else { return nil }
        return (c, v)
    }

    static func fmt(_ x: Double) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US")  // "18.57", not the Mac's "18,57"; 1 500 grouped like 47 100 000
        f.numberStyle = .decimal
        f.usesGroupingSeparator = true
        f.maximumFractionDigits = abs(x) < 100 ? 2 : 0
        f.groupingSeparator = " "
        return f.string(from: NSNumber(value: x)) ?? String(x)
    }
}
