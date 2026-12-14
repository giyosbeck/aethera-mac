// Python `re` and `str` behaviour the Russian frontend port depends on (helpers; no single tiny-voca-ru file).
// Adapted from tiny-voca-ru (https://github.com/yilbegan/tiny-voca-ru @ ce5da76), Apache License 2.0 —
// tiny-voca-ru by Evgeniy Chetvertkov (its LICENSE/NOTICE carry no separate copyright line), based on tiny-voca,
// Copyright 2026 Muhammed Nazeem. Stress data from ruaccent (MIT), Copyright 2026 Denis Petrov.
import Foundation

/// A Python `re` pattern of the Russian frontend. `PyRegex.translate` gives Python's `\w`, `\s`, `\b` and named
/// groups; on top of that `$` means Python's end (`\n?` then the end, not ICU's "before any line break") and
/// `match(_:at:)` is `pattern.match(text, pos)`. Offsets are UTF-16 (NSString), as `PyMatch` reports them.
final class RuRegex: @unchecked Sendable {   // NSRegularExpression is immutable and thread-safe
    let pattern: String
    private let names: Set<String>
    private let re: NSRegularExpression

    /// Patterns that failed to compile (constants of the port, so this stays empty unless ICU changes);
    /// `RussianFrontend` refuses to load when it is not.
    static let failures = RuFailureLog()

    init(_ pattern: String, ignoreCase: Bool = false) {
        self.pattern = pattern
        var names = Set<String>()
        var rest = Substring(pattern)
        while let r = rest.range(of: "(?P<") {
            rest = rest[r.upperBound...]
            if let close = rest.firstIndex(of: ">") { names.insert(String(rest[..<close])) }
        }
        self.names = names
        let options: NSRegularExpression.Options = ignoreCase ? [.caseInsensitive] : []
        if let translated = try? PyRegex.translate(Self.pythonEnd(pattern)),
           let re = try? NSRegularExpression(pattern: translated, options: options) {
            self.re = re
        } else {
            Self.failures.add(pattern)
            re = try! NSRegularExpression(pattern: "(?!)")   // a constant that always compiles; matches nothing
        }
    }

    /// Python's `$` (no MULTILINE) is "at the end, or before a final \n"; ICU's also stops before \r, U+2028….
    static func pythonEnd(_ p: String) -> String {
        var out = ""
        var inClass = false, classStart = false, escaped = false
        for c in p.unicodeScalars {
            if escaped { out.unicodeScalars.append(c); escaped = false; classStart = false; continue }
            if c == "\\" { out.unicodeScalars.append(c); escaped = true; continue }
            if inClass {
                if c == "]" && !classStart { inClass = false }
                classStart = classStart && c == "^"
                out.unicodeScalars.append(c)
                continue
            }
            if c == "[" { inClass = true; classStart = true; out.unicodeScalars.append(c); continue }
            if c == "$" { out += #"(?=\n?\z)"#; continue }
            out.unicodeScalars.append(c)
        }
        return out
    }

    private func whole(_ s: String) -> NSRange { NSRange(location: 0, length: (s as NSString).length) }
    private func wrap(_ s: String, _ r: NSTextCheckingResult) -> PyMatch { PyMatch(string: s, result: r, names: names) }

    /// `pattern.search(string)`.
    func search(_ s: String) -> PyMatch? { re.firstMatch(in: s, options: [], range: whole(s)).map { wrap(s, $0) } }

    /// `pattern.match(string, pos)`: anchored at `pos` (UTF-16), lookbehind still sees the text before it.
    func match(_ s: String, at pos: Int = 0) -> PyMatch? {
        let length = (s as NSString).length
        guard pos <= length else { return nil }
        let range = NSRange(location: pos, length: length - pos)
        return re.firstMatch(in: s, options: [.anchored, .withTransparentBounds, .withoutAnchoringBounds], range: range)
            .map { wrap(s, $0) }
    }

    func finditer(_ s: String) -> [PyMatch] { re.matches(in: s, options: [], range: whole(s)).map { wrap(s, $0) } }

    /// `re.findall` for a pattern without groups.
    func findall(_ s: String) -> [String] { finditer(s).map { $0.g(0) } }

    /// `re.sub` with a function.
    func sub(_ s: String, _ replace: (PyMatch) throws -> String) rethrows -> String {
        let ms = finditer(s)
        guard !ms.isEmpty else { return s }
        let text = s as NSString
        var out = ""
        var last = 0
        for m in ms {
            let r = m.result.range
            out += text.substring(with: NSRange(location: last, length: r.location - last))
            out += try replace(m)
            last = NSMaxRange(r)
        }
        out += text.substring(from: last)
        return out
    }

    /// `re.sub` with a template: `\1`…`\9` are groups, everything else is literal.
    func sub(_ s: String, template: String) -> String {
        let t = Array(template.unicodeScalars)
        return sub(s) { m in
            var out = ""
            var i = 0
            while i < t.count {
                if t[i] == "\\", i + 1 < t.count, let d = Int(String(t[i + 1])) {
                    out += m.g(d)
                    i += 2
                } else {
                    out.unicodeScalars.append(t[i])
                    i += 1
                }
            }
            return out
        }
    }

    /// `re.split` for a pattern without groups.
    func split(_ s: String) -> [String] {
        let text = s as NSString
        var out: [String] = []
        var last = 0
        for m in finditer(s) {
            let r = m.result.range
            out.append(text.substring(with: NSRange(location: last, length: r.location - last)))
            last = NSMaxRange(r)
        }
        out.append(text.substring(from: last))
        return out
    }
}

/// Thread-safe list of pattern failures (an immutable `static let` holding a locked box).
final class RuFailureLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    func add(_ s: String) { lock.lock(); items.append(s); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return items }
}

/// Python `str` operations on code points (no Character / grapheme semantics, no canonical equivalence).
enum RuText {
    static func scalars(_ s: String) -> [Unicode.Scalar] { Array(s.unicodeScalars) }

    static func same(_ a: String, _ b: String) -> Bool { a.unicodeScalars.elementsEqual(b.unicodeScalars) }

    static func contains(_ s: String, _ part: String) -> Bool {
        part.isEmpty || (s as NSString).range(of: part, options: .literal).location != NSNotFound
    }

    static func hasPrefix(_ s: String, _ prefix: String) -> Bool {
        let a = Array(s.unicodeScalars), p = Array(prefix.unicodeScalars)
        return p.count <= a.count && Array(a[0..<p.count]) == p
    }

    static func hasSuffix(_ s: String, _ suffix: String) -> Bool {
        let a = Array(s.unicodeScalars), p = Array(suffix.unicodeScalars)
        return p.count <= a.count && Array(a[(a.count - p.count)...]) == p
    }

    static func hasSuffix(_ s: String, anyOf suffixes: [String]) -> Bool { suffixes.contains { hasSuffix(s, $0) } }

    /// `s.startswith(prefix, i)` with `i` a code-point index.
    static func startsWith(_ s: [Unicode.Scalar], _ prefix: String, at i: Int) -> Bool {
        let p = Array(prefix.unicodeScalars)
        guard i >= 0, i + p.count <= s.count else { return false }
        return Array(s[i..<(i + p.count)]) == p
    }

    static func string(_ s: some Sequence<Unicode.Scalar>) -> String {
        var out = ""
        out.unicodeScalars.append(contentsOf: s)
        return out
    }

    /// `str.lower()` / `str.upper()` (full Unicode mappings, as Python's).
    static func lower(_ s: String) -> String { s.lowercased() }
    static func upper(_ s: String) -> String { s.uppercased() }

    /// `str.replace(old, new)` (all occurrences, exact code units).
    static func replace(_ s: String, _ old: String, _ new: String) -> String {
        s.replacingOccurrences(of: old, with: new, options: .literal)
    }

    /// `str.split(sep)` with an explicit separator (empty pieces kept).
    static func split(_ s: String, _ sep: String) -> [String] { s.components(separatedBy: sep) }

    /// `str.split()` with no argument: runs of whitespace, no empty pieces.
    static func splitWhitespace(_ s: String) -> [String] {
        var out: [String] = [], current = ""
        for c in s.unicodeScalars {
            if Py.isSpaceChar(c) {
                if !current.isEmpty { out.append(current); current = "" }
            } else {
                current.unicodeScalars.append(c)
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    /// `str.rstrip(chars)` / `str.lstrip(chars)`.
    static func rstrip(_ s: String, _ chars: String) -> String { Py.strip(s, Set(chars.unicodeScalars), left: false) }
    static func lstrip(_ s: String, _ chars: String) -> String { Py.strip(s, Set(chars.unicodeScalars), right: false) }

    /// `int(text)` for a run of decimal digits. Saturates at Int.max: Python's int has no limit, but every numeral
    /// of 2·10^15 or more raises in Python (`HUNDREDS[h]`, `UNITS[n]`), and a saturated value raises the same way
    /// in `RuNumbers`; comparisons with small limits (`n <= 100`) stay right.
    static func int(_ s: String) -> Int { Py.int(s) }

    /// `pattern.match(...)` on `text[from:]` (UTF-16 offsets).
    static func tail(_ s: String, _ from: Int) -> String { s.u(from) }
    static func head(_ s: String, _ to: Int) -> String { s.u(0, to) }
}
