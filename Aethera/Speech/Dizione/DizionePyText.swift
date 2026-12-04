// Python string and `re` semantics the dizione port depends on (helpers for the port; no single dizione source file).
// Adapted from dizione (https://github.com/n4ze3m/dizione), Apache License 2.0,
// Copyright (c) 2026 Muhammed Nazeem — the behaviour of Python's str methods and re module as dizione uses them.
import Foundation

/// Python `str` predicates on Unicode code points (`"A7".isupper()` is true, `"".isalpha()` is false).
enum Py {
    static func isLetter(_ s: Unicode.Scalar) -> Bool {
        switch s.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: return true
        default: return false
        }
    }
    static func isDecimal(_ s: Unicode.Scalar) -> Bool { s.properties.numericType == .decimal }
    static func isDigitChar(_ s: Unicode.Scalar) -> Bool {
        let t = s.properties.numericType
        return t == .decimal || t == .digit
    }
    static func isAlnumChar(_ s: Unicode.Scalar) -> Bool { isLetter(s) || s.properties.numericType != nil }
    static func isSpaceChar(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x09...0x0D, 0x1C...0x1F, 0x20, 0x85, 0xA0: return true
        default:
            switch s.properties.generalCategory {
            case .spaceSeparator, .lineSeparator, .paragraphSeparator: return true
            default: return false
            }
        }
    }

    static func isAlpha(_ t: some StringProtocol) -> Bool { !t.isEmpty && t.unicodeScalars.allSatisfy(isLetter) }
    static func isDigit(_ t: some StringProtocol) -> Bool { !t.isEmpty && t.unicodeScalars.allSatisfy(isDigitChar) }
    static func isAlnum(_ t: some StringProtocol) -> Bool { !t.isEmpty && t.unicodeScalars.allSatisfy(isAlnumChar) }
    static func isSpace(_ t: some StringProtocol) -> Bool { !t.isEmpty && t.unicodeScalars.allSatisfy(isSpaceChar) }
    static func isASCII(_ t: some StringProtocol) -> Bool { t.unicodeScalars.allSatisfy { $0.isASCII } }

    static func isUpper(_ t: some StringProtocol) -> Bool {
        var cased = false
        for s in t.unicodeScalars {
            let p = s.properties
            if p.isLowercase || p.generalCategory == .titlecaseLetter { return false }
            if p.isUppercase { cased = true }
        }
        return cased
    }

    static func isLower(_ t: some StringProtocol) -> Bool {
        var cased = false
        for s in t.unicodeScalars {
            let p = s.properties
            if p.isUppercase || p.generalCategory == .titlecaseLetter { return false }
            if p.isLowercase { cased = true }
        }
        return cased
    }

    /// `int(text)` for a run of decimal digits (any script, as Python accepts them). Saturates at Int.max, which
    /// only the comparisons with small limits see; spoken numbers of any length go through `DZ.cardinal(text:)`.
    static func int(_ t: some StringProtocol) -> Int {
        var value = 0
        for s in t.unicodeScalars {
            guard let d = s.properties.numericValue, isDecimal(s) else { continue }
            value = value > (Int.max - Int(d)) / 10 ? Int.max : value * 10 + Int(d)
        }
        return value
    }

    /// Value of one decimal digit character.
    static func digitValue(_ s: Unicode.Scalar) -> Int { Int(s.properties.numericValue ?? 0) }

    /// `str.strip()` / `lstrip()` / `rstrip()` with Python's whitespace (or the given characters).
    static func strip(_ t: String, _ chars: Set<Unicode.Scalar>? = nil, left: Bool = true, right: Bool = true) -> String {
        var scalars = Array(t.unicodeScalars)
        let drop: (Unicode.Scalar) -> Bool = { chars?.contains($0) ?? isSpaceChar($0) }
        if right { while let last = scalars.last, drop(last) { scalars.removeLast() } }
        var start = 0
        if left { while start < scalars.count, drop(scalars[start]) { start += 1 } }
        return String(String.UnicodeScalarView(scalars[start...]))
    }

    static func codePointLess(_ a: String, _ b: String) -> Bool {
        a.unicodeScalars.map(\.value).lexicographicallyPrecedes(b.unicodeScalars.map(\.value))
    }
}

/// Code-point (Python) indexing on strings: `word[:-2]`, `word[i]`, `len(word)`.
extension String {
    var pyLen: Int { unicodeScalars.count }

    func py(_ from: Int?, _ to: Int? = nil) -> String {
        let s = Array(unicodeScalars)
        func clamp(_ i: Int?, _ d: Int) -> Int {
            guard let i else { return d }
            return i < 0 ? Swift.max(0, s.count + i) : Swift.min(i, s.count)
        }
        let a = clamp(from, 0), b = clamp(to, s.count)
        return a < b ? String(String.UnicodeScalarView(s[a..<b])) : ""
    }

    /// The code point at `i` as a string ("" outside the word), Python `word[i]` with negative indices.
    func pyAt(_ i: Int) -> String {
        let n = pyLen
        let k = i < 0 ? n + i : i
        return k >= 0 && k < n ? py(k, k + 1) : ""
    }

    var u16: Int { utf16.count }

    /// UTF-16 slice (NSString offsets — the regex layer works in these).
    func u(_ from: Int?, _ to: Int? = nil) -> String {
        let ns = self as NSString
        func clamp(_ i: Int?, _ d: Int) -> Int {
            guard let i else { return d }
            return i < 0 ? Swift.max(0, ns.length + i) : Swift.min(i, ns.length)
        }
        let a = clamp(from, 0), b = clamp(to, ns.length)
        return a < b ? ns.substring(with: NSRange(location: a, length: b - a)) : ""
    }

    /// The UTF-16 unit at `i` as a string, "" outside.
    func uAt(_ i: Int) -> String { i >= 0 && i < u16 ? u(i, i + 1) : "" }

    /// `str.replace(old, new, 1)`.
    func replacingFirst(_ old: String, with new: String) -> String {
        guard let r = range(of: old, options: .literal) else { return self }
        return replacingCharacters(in: r, with: new)
    }

    func pyReplace(_ old: String, _ new: String) -> String { replacingOccurrences(of: old, with: new, options: .literal) }
}

// MARK: - Regular expressions

/// A match, with Python's accessors. Offsets are UTF-16 (NSString) offsets into `string`.
struct PyMatch {
    let string: String
    let result: NSTextCheckingResult
    private let ns: NSString
    /// Group names of the pattern: asking NSTextCheckingResult for an unknown name raises.
    private let names: Set<String>

    init(string: String, result: NSTextCheckingResult, names: Set<String>) {
        self.string = string
        self.result = result
        self.names = names
        ns = string as NSString
    }

    func group(_ i: Int = 0) -> String? {
        let r = result.range(at: i)
        return r.location == NSNotFound ? nil : ns.substring(with: r)
    }
    func group(_ name: String) -> String? {
        guard names.contains(name) else { return nil }
        let r = result.range(withName: name)
        return r.location == NSNotFound ? nil : ns.substring(with: r)
    }
    func g(_ i: Int) -> String { group(i) ?? "" }
    func g(_ name: String) -> String { group(name) ?? "" }
    func start(_ i: Int = 0) -> Int { let r = result.range(at: i); return r.location == NSNotFound ? -1 : r.location }
    func end(_ i: Int = 0) -> Int { let r = result.range(at: i); return r.location == NSNotFound ? -1 : NSMaxRange(r) }
    func start(_ name: String) -> Int {
        guard names.contains(name) else { return -1 }
        let r = result.range(withName: name); return r.location == NSNotFound ? -1 : r.location
    }
    func end(_ name: String) -> Int {
        guard names.contains(name) else { return -1 }
        let r = result.range(withName: name); return r.location == NSNotFound ? -1 : NSMaxRange(r)
    }
    /// `match.groups()`: every group, nil where it did not take part.
    var groups: [String?] { (1..<result.numberOfRanges).map { group($0) } }
}

enum PyRegexError: Error { case unsupported(String), compile(String) }

/// A Python `re` pattern run by ICU (NSRegularExpression). The pattern is translated so that `\w`, `\s` and `\b`
/// mean what they mean in Python 3 (`\w` = letters, numbers and "_"), classes are written the way ICU reads them,
/// and `(?P<x>…)` / `(?P=x)` become ICU's named groups.
final class PyRegex: @unchecked Sendable {
    let pattern: String
    let names: Set<String>
    private let re: NSRegularExpression
    private let full: NSRegularExpression

    /// Patterns that failed to compile (the port's constants are fixed, so this stays empty unless ICU changes);
    /// the phonemizer refuses to load when it is not.
    private static let failureLock = NSLock()
    nonisolated(unsafe) private static var failedPatterns: [String] = []
    static var failures: [String] { failureLock.lock(); defer { failureLock.unlock() }; return failedPatterns }

    /// A constant pattern of the port: never traps; a failure is recorded and the regex matches nothing.
    static func make(_ pattern: String, ignoreCase: Bool = false) -> PyRegex {
        if let re = try? PyRegex(pattern, ignoreCase: ignoreCase) { return re }
        failureLock.lock()
        failedPatterns.append(pattern)
        failureLock.unlock()
        return try! PyRegex("(?!)")
    }

    init(_ pattern: String, ignoreCase: Bool = false) throws {
        self.pattern = pattern
        var names = Set<String>()
        var rest = Substring(pattern)
        while let r = rest.range(of: "(?P<") {
            rest = rest[r.upperBound...]
            if let close = rest.firstIndex(of: ">") { names.insert(String(rest[..<close])) }
        }
        self.names = names
        let translated = try Self.translate(pattern)
        let options: NSRegularExpression.Options = ignoreCase ? [.caseInsensitive] : []
        do {
            re = try NSRegularExpression(pattern: translated, options: options)
            full = try NSRegularExpression(pattern: "(?:" + translated + ")\\z", options: options)
        } catch {
            throw PyRegexError.compile(pattern)
        }
    }

    // Python \w and \s as ICU set contents (to go inside [...]).
    static let wordSet = "\\p{L}\\p{N}_"
    static let spaceSet = "\\t-\\r\\x{1C}-\\x{1F}\\x{85}\\p{Z}"

    static func translate(_ p: String) throws -> String {
        let c = Array(p.unicodeScalars)
        var out = ""
        var i = 0
        let w = "[" + wordSet + "]"
        let boundary = "(?:(?<=\(w))(?!\(w))|(?<!\(w))(?=\(w)))"
        let notBoundary = "(?:(?<=\(w))(?=\(w))|(?<!\(w))(?!\(w)))"
        func isQuantifier(_ at: Int) -> Int? {   // index after "}" when c[at] == "{" opens {m}, {m,}, {m,n}
            var j = at + 1
            var digits = 0
            while j < c.count, ("0"..."9").contains(c[j]) { j += 1; digits += 1 }
            guard digits > 0 else { return nil }
            if j < c.count, c[j] == "," {
                j += 1
                while j < c.count, ("0"..."9").contains(c[j]) { j += 1 }
            }
            return j < c.count && c[j] == "}" ? j + 1 : nil
        }
        while i < c.count {
            let ch = c[i]
            if ch == "\\" {
                guard i + 1 < c.count else { throw PyRegexError.unsupported(p) }
                let e = c[i + 1]
                switch e {
                case "w": out += w
                case "W": out += "[^" + wordSet + "]"
                case "s": out += "[" + spaceSet + "]"
                case "S": out += "[^" + spaceSet + "]"
                case "b": out += boundary
                case "B": out += notBoundary
                default: out += "\\" + String(e)
                }
                i += 2
                continue
            }
            if ch == "[" {
                i += 1
                out += "["
                if i < c.count, c[i] == "^" { out += "^"; i += 1 }
                var first = true
                var previousWasSet = false
                while i < c.count, !(c[i] == "]" && !first) {
                    let x = c[i]
                    if x == "\\" {
                        guard i + 1 < c.count else { throw PyRegexError.unsupported(p) }
                        let e = c[i + 1]
                        switch e {
                        case "w": out += wordSet; previousWasSet = true
                        case "s": out += spaceSet; previousWasSet = true
                        case "d": out += "\\p{Nd}"; previousWasSet = true
                        case "W", "S", "D", "b": throw PyRegexError.unsupported(p)
                        default: out += "\\" + String(e); previousWasSet = false
                        }
                        i += 2
                        first = false
                        continue
                    }
                    if x == "-" {
                        let next: Unicode.Scalar? = i + 1 < c.count ? c[i + 1] : nil
                        let nextIsSet = next == "\\" && i + 2 < c.count && "wsdWSD".unicodeScalars.contains(c[i + 2])
                        if first || next == "]" || previousWasSet || nextIsSet {
                            out += "\\-"
                        } else {
                            out += "-"
                        }
                        i += 1
                        first = false
                        previousWasSet = false
                        continue
                    }
                    if "[]{}&^~:".unicodeScalars.contains(x) {
                        out += "\\" + String(x)
                    } else {
                        out.unicodeScalars.append(x)
                    }
                    previousWasSet = false
                    first = false
                    i += 1
                }
                guard i < c.count else { throw PyRegexError.unsupported(p) }
                out += "]"
                i += 1
                continue
            }
            if ch == "(", i + 2 < c.count, c[i + 1] == "?" {
                if c[i + 2] == "P", i + 3 < c.count {
                    if c[i + 3] == "<" { out += "(?<"; i += 4; continue }
                    if c[i + 3] == "=" {
                        var j = i + 4
                        var name = ""
                        while j < c.count, c[j] != ")" { name.unicodeScalars.append(c[j]); j += 1 }
                        out += "\\k<\(name)>"
                        i = j + 1
                        continue
                    }
                }
                if c[i + 2] == "(" { throw PyRegexError.unsupported(p) }   // (?(group)yes|no): rewrite by hand
            }
            if ch == "{" {
                if let after = isQuantifier(i) {
                    out += String(String.UnicodeScalarView(c[i..<after]))
                    i = after
                } else {
                    out += "\\{"
                    i += 1
                }
                continue
            }
            if ch == "}" { out += "\\}"; i += 1; continue }
            out.unicodeScalars.append(ch)
            i += 1
        }
        return out
    }

    private func ns(_ s: String) -> NSRange { NSRange(location: 0, length: (s as NSString).length) }

    /// `pattern.search(string)`.
    func search(_ s: String) -> PyMatch? {
        re.firstMatch(in: s, options: [], range: ns(s)).map { PyMatch(string: s, result: $0, names: names) }
    }

    /// `pattern.match(string)`: anchored at the start.
    func match(_ s: String) -> PyMatch? {
        re.firstMatch(in: s, options: [.anchored], range: ns(s)).map { PyMatch(string: s, result: $0, names: names) }
    }

    func fullmatch(_ s: String) -> PyMatch? {
        full.firstMatch(in: s, options: [.anchored], range: ns(s)).map { PyMatch(string: s, result: $0, names: names) }
    }

    func finditer(_ s: String) -> [PyMatch] {
        re.matches(in: s, options: [], range: ns(s)).map { PyMatch(string: s, result: $0, names: names) }
    }

    /// `re.findall` with no group: the whole matches.
    func findall(_ s: String) -> [String] { finditer(s).map { $0.g(0) } }

    /// `re.findall` with groups: one array per match ("" for a group that did not take part).
    func findallGroups(_ s: String) -> [[String]] {
        finditer(s).map { m in (1..<m.result.numberOfRanges).map { m.group($0) ?? "" } }
    }

    func sub(_ s: String, _ replace: (PyMatch) -> String) -> String {
        let ms = finditer(s)
        guard !ms.isEmpty else { return s }
        let text = s as NSString
        var out = ""
        var last = 0
        for m in ms {
            let r = m.result.range
            out += text.substring(with: NSRange(location: last, length: r.location - last))
            out += replace(m)
            last = NSMaxRange(r)
        }
        out += text.substring(from: last)
        return out
    }

    /// `re.sub` with a template: `\1`…`\9` are groups, everything else literal.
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

    /// Python's `re.escape` (3.7+): the special characters get a backslash.
    static func escape(_ s: String) -> String {
        let special = Set("()[]{}?*+-|^$\\.&~# \t\n\r\u{0B}\u{0C}".unicodeScalars)
        var out = ""
        for c in s.unicodeScalars {
            if special.contains(c) { out += "\\" }
            out.unicodeScalars.append(c)
        }
        return out
    }
}
