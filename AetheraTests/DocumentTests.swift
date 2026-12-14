import Foundation
import Testing
@testable import Aethera

/// Files feature: every number Aethera says about a spreadsheet comes from this code, so the parsing and the totals
/// must be right — the speaking model invented counts before ("32 images", 2026-11-13).
struct TableStatsTests {
    @Test("Spoken-style money formats parse as numbers; words stay text", arguments: [
        ("1 200 000", 1_200_000.0), ("1,200.50", 1200.5), ("12,5", 12.5), ("$300", 300), ("12%", 12),
        ("450 000 so'm", 450_000), ("1,200", 1200),
    ])
    func parsesNumbers(_ input: String, _ expected: Double) {
        #expect(TableStats.number(input) == expected)
    }

    @Test("Text and empty cells are not numbers (a client name must not be summed)")
    func textIsNotANumber() {
        #expect(TableStats.number("Ali") == nil)
        #expect(TableStats.number("") == nil)
    }

    @Test("Totals and averages are computed per column; an ID column is numeric but never summed")
    func columnStats() {
        let s = TableStats([["ID", "Client", "Amount"], ["1", "Ali", "100"], ["2", "Vali", "300"], ["3", "Ali", "200"]])
        let amount = s.columns[2]
        #expect(amount.summable && amount.sum == 600 && amount.average == 200 && amount.min == 100 && amount.max == 300)
        #expect(s.columns[0].numeric && !s.columns[0].summable)
        #expect(!s.columns[1].numeric && s.columns[1].distinct == 2)
        #expect(s.facts.contains("Amount: total 600") && !s.facts.contains("ID: total"))
        // "Who is the biggest client?" is answered from code-summed groups, not guessed from sample rows.
        #expect(s.facts.contains("Amount by Client, biggest first: Ali 300, Vali 300"))
    }

    @Test("Money comes before quantity: 'biggest client' is by sum, not by units (live test: 65 units beat 19.95M)")
    func moneyFirst() {
        let s = TableStats([["Mijoz", "Soni", "Summa"], ["Anvar", "40", "4 800 000"], ["Zafar", "35", "15 750 000"],
                            ["Anvar", "25", "9 000 000"]])
        #expect(s.values == [2, 1])
        #expect(s.facts.contains("Summa by Mijoz, biggest first: Zafar 15,750,000") == false)  // grouping is a space
        #expect(s.facts.contains("Summa by Mijoz, biggest first: Zafar 15 750 000, Anvar 13 800 000"))
        #expect(TableStats.fmt(18.571) == "18.57")
    }

    @Test("A mostly-number column with one note cell still counts as numbers")
    func toleratesOneNote() {
        let s = TableStats([["Sum"], ["10"], ["20"], ["30"], ["40"], ["n/a"]])
        #expect(s.columns[0].numeric && s.columns[0].sum == 100)
    }
}

struct DocumentReaderTests {
    @Test("CSV: quoted commas stay in one cell; semicolon files (Russian Excel export) split on ;")
    func csv() {
        #expect(CSV.parse("name,note\nAli,\"a, b\"\n") == [["name", "note"], ["Ali", "a, b"]])
        #expect(CSV.parse("товар;сумма\nхлеб;5000\n") == [["товар", "сумма"], ["хлеб", "5000"]])
    }

    @Test("Excel column letters map to indices (AA after Z), so cells land under the right header")
    func columns() {
        #expect(OfficeXML.column("A") == 0 && OfficeXML.column("Z") == 25 && OfficeXML.column("AB") == 27)
    }

    @Test("A real .docx and .xlsx (zip of XML) are read without Office")
    func officeRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-doc-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        func zip(_ name: String, _ parts: [String: String]) throws -> URL {
            let src = dir.appendingPathComponent(name + ".src")
            for (path, body) in parts {
                let f = src.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
                try body.write(to: f, atomically: true, encoding: .utf8)
            }
            let out = dir.appendingPathComponent(name)
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            p.currentDirectoryURL = src
            p.arguments = ["-qr", out.path, "."]
            try p.run()
            p.waitUntilExit()
            return out
        }
        let docx = try zip("plan.docx", ["word/document.xml": """
            <w:document xmlns:w="w"><w:body><w:p><w:r><w:t>Sales plan</w:t></w:r></w:p>\
            <w:p><w:r><w:t>Grow </w:t></w:r><w:r><w:t>by 20%</w:t></w:r></w:p></w:body></w:document>
            """])
        let word = try #require(DocumentReader.read(docx))
        #expect(word.kind == .word && word.text.contains("Sales plan") && word.text.contains("Grow by 20%"))

        let xlsx = try zip("sales.xlsx", [
            "xl/sharedStrings.xml": "<sst><si><t>Client</t></si><si><t>Amount</t></si><si><t>Ali</t></si><si><t>Vali</t></si></sst>",
            "xl/worksheets/sheet1.xml": """
                <worksheet><sheetData><row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c></row>\
                <row r="2"><c r="A2" t="s"><v>2</v></c><c r="B2"><v>1000</v></c></row>\
                <row r="3"><c r="A3" t="s"><v>3</v></c><c r="B3"><v>300</v></c></row>\
                <row r="4"><c r="A4" t="s"><v>2</v></c><c r="B4"><v>200</v></c></row></sheetData></worksheet>
                """,
        ])
        let excel = try #require(DocumentReader.read(xlsx))
        #expect(excel.table == [["Client", "Amount"], ["Ali", "1000"], ["Vali", "300"], ["Ali", "200"]])

        let made = try #require(DashboardMaker.make(excel, in: dir))
        let html = try String(contentsOf: made.url, encoding: .utf8)
        #expect(html.contains("1 500") && html.contains("<svg") && !html.contains("<script"))
    }

    @Test("Dashboard bars: one per category, summed, biggest first")
    func bars() {
        let s = TableStats([["Client", "Amount"], ["Ali", "100"], ["Vali", "300"], ["Ali", "250"]])
        let b = s.grouped(label: 0, value: 1)
        #expect(b.map(\.0) == ["Ali", "Vali"] && b.map(\.1) == [350, 300])
    }

    /// Owner 2026-12-14 (Q1): the sample sales chart was drawn by date; it has to be by branch.
    @Test("The chart groups by branch or product, never by date — and Excel day numbers aren't added up")
    func chartColumn() {
        let rows = (0..<20).map { i in
            ["2026-11-\(String(format: "%02d", i + 1))", ["Chilonzor", "Sergeli", "Yunusobod"][i % 3],
             ["Choy", "Shokolad", "Sharbat", "Non"][i % 4], "\(10 + i)", "\(100_000 * (i + 1))"]
        }
        let s = TableStats([["Sana", "Filial", "Mahsulot", "Soni", "Summa"]] + rows)
        #expect(s.columns[0].dated && !s.categories.contains(0))
        #expect(s.breakdown?.label == 1 && s.breakdown?.value == 4)  // Summa by Filial, the first group after the date
        let excel = TableStats([["Sana", "Mijoz", "Summa"], ["45962", "Ali", "100"], ["45963", "Vali", "200"],
                                ["45963", "Ali", "300"]])
        #expect(!excel.columns[0].summable && excel.values == [2])
    }

    /// "Who is the biggest client" needs per-client totals in what the AI is told — a short status column must not
    /// push the client column out (it did while groups were sorted by size, caught in review 2026-12-15).
    @Test("File answers keep totals by client even when a small status column is there")
    func factsKeepClient() {
        let rows = (0..<12).map { i in ["Client \(i % 6)", ["North", "South"][i % 2], ["paid", "due", "late"][i % 3], "\(i * 10)"] }
        let s = TableStats([["Client", "Region", "Status", "Amount"]] + rows)
        #expect(s.facts.contains("Amount by Client") && s.breakdown?.label == 0)
    }

    @Test("The dashboard speaks the user's language: Uzbek when asked in Uzbek, else the reply language")
    func dashboardLanguage() throws {
        // Heard as Uzbek (the turn knows) — even when the words alone don't read as Uzbek.
        #expect(DashboardMaker.Language.of(request: "savdo faylidan dashboard yasab ber", reply: .russian, heardUzbek: true) == .uzbek)
        // Typed in the window in Uzbek mode: nothing was "heard", the mode says it.
        let typedInUzbekMode = AssistantController.requestInUzbek(heard: false, mode: .uzbek)
        #expect(DashboardMaker.Language.of(request: "sotuvlar haqidagi jadvaldan dashboard yasang", reply: .russian,
                                           heardUzbek: typedInUzbekMode) == .uzbek)
        #expect(!AssistantController.requestInUzbek(heard: false, mode: .automatic))
        #expect(DashboardMaker.Language.of(request: "Oʻsha jadvaldan menga dashboard yasab beringlar, rahmat", reply: .english) == .uzbek)
        #expect(DashboardMaker.Language.of(request: "сделай дашборд из продаж", reply: .russian) == .russian)
        #expect(DashboardMaker.Language.of(request: "make a dashboard from sales", reply: .english) == .english)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-dash-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let doc = DocumentReader.Document(name: "savdo.csv", kind: .csv, text: "",
                                          table: [["Filial", "Summa"], ["Chilonzor", "100"], ["Sergeli", "50"], ["Chilonzor", "20"]])
        let uz = try String(contentsOf: try #require(DashboardMaker.make(doc, language: .uzbek, in: dir)).url, encoding: .utf8)
        #expect(uz.contains("lang=uz") && uz.contains("Filial boʻyicha Summa") && uz.contains("Summa — jami"))
        #expect(!uz.contains("total") && !uz.contains("rows"))
        let ru = try String(contentsOf: try #require(DashboardMaker.make(doc, language: .russian, in: dir)).url, encoding: .utf8)
        #expect(ru.contains("lang=ru") && ru.contains("Summa по «Filial»") && ru.contains("Данные"))
    }

    @Test("Cell text is escaped in the dashboard (a file can't inject script into the page)")
    func escapes() {
        #expect(DashboardMaker.esc("<script>\"x\"&") == "&lt;script&gt;&quot;x&quot;&amp;")
    }
}

struct DocumentRouteTests {
    @Test("File questions and dashboards route to the file tools", arguments: [
        ("what's the total amount in the sales excel", Tool.documentRead),
        ("summarize the contract.pdf", .documentRead),
        ("what's in this file", .documentRead),
        ("сколько всего в таблице продажи", .documentRead),
        ("make a dashboard from sales", .dashboardMake),
        ("сделай дашборд из этого файла", .dashboardMake),
    ])
    func routes(_ said: String, _ tool: Tool) {
        #expect(RuleRouter.route(said)?.tool == tool)
    }

    @Test("Folder questions keep their own tool: 'how many files' is a count, not a document question")
    func foldersUnchanged() {
        #expect(RuleRouter.route("how many files are in downloads")?.tool == .fileQuery)
        #expect(RuleRouter.route("сколько файлов на рабочем столе")?.tool == .fileQuery)
        #expect(RuleRouter.route("summarize this document")?.tool != .fileQuery)
    }
}

/// From the owner's 16:04 / 14:56 logs.
struct LogFixTests {
    @Test("Time and date are answered from the clock, not routed to 'front app'", arguments: [
        ("So what is what's time for now?", "time"), ("what time is it", "time"), ("который час", "time"),
        ("what's the date today", "date"), ("какое сегодня число", "date"),
    ])
    func clock(_ said: String, _ arg: String) {
        #expect(RuleRouter.route(said) == Intent(tool: .systemInfo, args: [arg]))
    }

    @Test("Time of something else is not the clock")
    func notClock() {
        #expect(RuleRouter.route("what time is the meeting tomorrow")?.args.first != "time")
        #expect(RuleRouter.route("what time is it in London")?.args.first != "time")
    }

    @Test("'What did you say?' repeats; with a correction after it, it doesn't")
    func repeatVsCorrection() {
        #expect(Conversation.isRepeatRequest("What did you say?"))
        #expect(Conversation.isRepeatRequest("sorry, what did you say, Aethera?"))
        #expect(!Conversation.isRepeatRequest("What did you say? I I asked about time, like what is our"))
    }

    @Test("Skill questions get the list said from code, in every group")
    func skills() {
        #expect(Conversation.asksForSkillList("Do you know about your skills?"))
        #expect(Conversation.asksForSkillList("So which commands I can use?"))
        #expect(Conversation.asksForSkillList("что ты умеешь"))
        #expect(!Conversation.asksForSkillList("can you open youtube"))
        let said = SelfKnowledge.spokenSkills(.english)
        #expect(said.contains("Excel") && said.contains("timers") && said.contains("music"))
        #expect(SelfKnowledge.full.count < 1500)  // fits the 2,600-char answer context with room for the rest
    }
}
