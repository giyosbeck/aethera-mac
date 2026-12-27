import Foundation
import PDFKit

/// Word, Excel, PowerPoint, PDF, CSV and text files read on this Mac — no Office needed (owner 2026-11-13: "work with
/// Word and Excel files, make dashboards"). Office files are zip archives of XML: the parts are read with
/// /usr/bin/unzip and Foundation's XMLParser. Nothing is uploaded anywhere.
enum DocumentReader {
    enum Kind: String, Sendable { case word, excel, powerpoint, pdf, csv, text }

    struct Document: Sendable {
        let name: String
        let kind: Kind
        /// Plain text (Word, PDF, slides, text files).
        let text: String
        /// Rows of cells (Excel's first sheet, CSV); the first row is the header.
        let table: [[String]]
    }

    /// Same size as a screen read: the answer context is fitted to ~2,600 characters in all.
    static let textBudget = 1800

    /// What the speaking model gets: computed table facts, or the start of the text (the answer context is small).
    static func facts(_ doc: Document) -> String {
        doc.table.count > 1 ? TableStats(doc.table).facts : String(doc.text.prefix(textBudget))
    }

    static func context(_ doc: Document) -> String {
        "From the file \(doc.name) (\(doc.kind.rawValue)) — answer from this, numbers exactly as given, don't invent "
            + "what isn't there: \(facts(doc))"
    }

    static let extensions: [String: Kind] = [
        "docx": .word, "xlsx": .excel, "pptx": .powerpoint, "pdf": .pdf, "csv": .csv, "txt": .text, "md": .text,
    ]

    static func read(_ url: URL) -> Document? {
        guard let kind = extensions[url.pathExtension.lowercased()] else { return nil }
        let name = url.lastPathComponent
        switch kind {
        case .word:
            guard let xml = unzip(url, "word/document.xml") else { return nil }
            return Document(name: name, kind: kind, text: OfficeXML.text(xml, paragraph: "w:p", run: "w:t"), table: [])
        case .powerpoint:
            let slides = (1...60).compactMap { unzip(url, "ppt/slides/slide\($0).xml") }
            let text = slides.enumerated().map { "Slide \($0.offset + 1): " + OfficeXML.text($0.element, paragraph: "a:p", run: "a:t") }
            return Document(name: name, kind: kind, text: text.joined(separator: "\n"), table: [])
        case .excel:
            let shared = unzip(url, "xl/sharedStrings.xml").map(OfficeXML.sharedStrings) ?? []
            guard let sheet = unzip(url, "xl/worksheets/sheet1.xml") else { return nil }
            return Document(name: name, kind: kind, text: "", table: OfficeXML.sheet(sheet, shared: shared))
        case .csv:
            guard let s = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            return Document(name: name, kind: kind, text: "", table: CSV.parse(s))
        case .pdf:
            return PDFDocument(url: url)?.string.map { Document(name: name, kind: kind, text: $0, table: []) }
        case .text:
            return (try? String(contentsOf: url, encoding: .utf8)).map { Document(name: name, kind: kind, text: $0, table: []) }
        }
    }

    /// One member of a zip archive (Office files), or nil.
    static func unzip(_ url: URL, _ member: String) -> Data? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = ["-p", url.path, member]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        let exit = ProcessExit(p)
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        exit.wait()
        return p.terminationStatus == 0 && !data.isEmpty ? data : nil
    }
}

/// Just enough of Office's XML: text runs grouped in paragraphs; Excel's shared strings and cells.
enum OfficeXML {
    static func text(_ xml: Data, paragraph: String, run: String) -> String {
        let d = TextCollector(paragraph: paragraph, run: run)
        let p = XMLParser(data: xml)
        p.delegate = d
        p.parse()
        return d.paragraphs.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: "\n")
    }

    static func sharedStrings(_ xml: Data) -> [String] {
        let d = SharedStrings()
        let p = XMLParser(data: xml)
        p.delegate = d
        p.parse()
        return d.items
    }

    /// Cells by their reference ("C7") into rows; shared-string cells (t="s") resolved.
    static func sheet(_ xml: Data, shared: [String]) -> [[String]] {
        let d = SheetCells(shared: shared)
        let p = XMLParser(data: xml)
        p.delegate = d
        p.parse()
        let width = (d.rows.values.flatMap(\.keys).max() ?? -1) + 1
        return d.rows.keys.sorted().map { r in (0..<width).map { d.rows[r]?[$0] ?? "" } }
    }

    /// "C" → 2, "AB" → 27.
    static func column(_ ref: String) -> Int {
        ref.prefix { $0.isLetter }.uppercased().unicodeScalars.reduce(0) { $0 * 26 + Int($1.value) - 64 } - 1
    }

    private final class TextCollector: NSObject, XMLParserDelegate {
        let paragraph: String, run: String
        var paragraphs: [String] = []
        private var current = "", inRun = false
        init(paragraph: String, run: String) { self.paragraph = paragraph; self.run = run }
        func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) { if e == run { inRun = true } }
        func parser(_ p: XMLParser, foundCharacters s: String) { if inRun { current += s } }
        func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            if e == run { inRun = false }
            if e == paragraph { paragraphs.append(current); current = "" }
        }
    }

    private final class SharedStrings: NSObject, XMLParserDelegate {
        var items: [String] = []
        private var current = "", inText = false
        func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            if e == "si" { current = "" }
            if e == "t" { inText = true }
        }
        func parser(_ p: XMLParser, foundCharacters s: String) { if inText { current += s } }
        func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            if e == "t" { inText = false }
            if e == "si" { items.append(current) }
        }
    }

    private final class SheetCells: NSObject, XMLParserDelegate {
        let shared: [String]
        var rows: [Int: [Int: String]] = [:]
        private var ref = "", type = "", value = "", inValue = false
        init(shared: [String]) { self.shared = shared }
        func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            if e == "c" { ref = attributes["r"] ?? ""; type = attributes["t"] ?? ""; value = "" }
            if e == "v" || e == "t" { inValue = true }
        }
        func parser(_ p: XMLParser, foundCharacters s: String) { if inValue { value += s } }
        func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            if e == "v" || e == "t" { inValue = false }
            guard e == "c", !ref.isEmpty else { return }
            let row = Int(ref.drop { $0.isLetter }) ?? 0
            let text = type == "s" ? (Int(value).flatMap { shared.indices.contains($0) ? shared[$0] : nil } ?? "") : value
            rows[row, default: [:]][OfficeXML.column(ref)] = text
        }
    }
}

/// CSV with quoted fields ("a, b" and "" inside quotes), comma or semicolon separated.
enum CSV {
    static func parse(_ s: String) -> [[String]] {
        let sep: Character = s.prefix(2000).filter { $0 == ";" }.count > s.prefix(2000).filter { $0 == "," }.count ? ";" : ","
        var rows: [[String]] = [], row: [String] = [], field = "", quoted = false
        func handle(_ c: Character) {
            if c == "\"" { quoted = true } else if c == sep { row.append(field); field = "" }
            else if c == "\n" || c == "\r\n" { row.append(field); rows.append(row); row = []; field = "" }
            else if c != "\r" { field.append(c) }
        }
        var it = s.makeIterator()
        while let c = it.next() {
            if quoted {
                if c == "\"" {
                    if let n = it.next() {
                        if n == "\"" { field.append("\"") } else { quoted = false; handle(n) }
                    } else { quoted = false }
                } else { field.append(c) }
            } else { handle(c) }
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows.filter { !$0.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } }
    }
}
