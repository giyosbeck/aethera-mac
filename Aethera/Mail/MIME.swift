import Foundation

/// Just enough MIME to read a mail: encoded headers (=?UTF-8?B?…?=), multipart, base64 / quoted-printable, any
/// charset, HTML to text. The plain-text part is preferred.
enum MIME {
    /// Header name (lowercased) → value, folded lines joined.
    static func headers(_ block: String) -> [String: String] {
        var out: [String: String] = [:]
        var last: String?
        for line in block.components(separatedBy: "\r\n").flatMap({ $0.components(separatedBy: "\n") }) {
            if line.first == " " || line.first == "\t", let key = last {
                out[key, default: ""] += " " + line.trimmingCharacters(in: .whitespaces)
            } else if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].lowercased().trimmingCharacters(in: .whitespaces)
                out[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                last = key
            }
        }
        return out
    }

    /// "=?UTF-8?B?0J/RgNC40LLQtdGC?= world" → "Привет world".
    static func decodeWords(_ s: String) -> String {
        let pattern = #"=\?([^?]+)\?([BbQq])\?([^?]*)\?="#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return s }
        var out = s
        // Spaces between two encoded words are not part of the text.
        out = out.replacingOccurrences(of: #"\?=\s+=\?"#, with: "?==?", options: .regularExpression)
        for m in re.matches(in: out, range: NSRange(out.startIndex..., in: out)).reversed() {
            guard let all = Range(m.range, in: out), let cs = Range(m.range(at: 1), in: out),
                  let enc = Range(m.range(at: 2), in: out), let text = Range(m.range(at: 3), in: out) else { continue }
            let bytes = out[enc].uppercased() == "B" ? Data(base64Encoded: padded(String(out[text])))
                : quotedPrintable(String(out[text]).replacingOccurrences(of: "_", with: " "))
            if let bytes, let decoded = string(bytes, charset: String(out[cs])) { out.replaceSubrange(all, with: decoded) }
        }
        return out
    }

    /// A whole message (headers + body) → readable text, at most `limit` characters.
    static func text(ofMessage raw: String, limit: Int = 4000) -> String {
        let (head, body) = split(raw)
        return String(part(headers(head), body).prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func part(_ h: [String: String], _ body: String, depth: Int = 0) -> String {
        let type = (h["content-type"] ?? "text/plain").lowercased()
        if type.hasPrefix("multipart/"), depth < 4, let boundary = parameter("boundary", in: h["content-type"] ?? "") {
            let parts = body.components(separatedBy: "--" + boundary).dropFirst().filter { !$0.hasPrefix("--") }
                .map { split($0.trimmingCharacters(in: CharacterSet(charactersIn: "\r\n"))) }
            let decoded = parts.map { (headers($0.0), $0.1) }
            if let plain = decoded.first(where: { ($0.0["content-type"] ?? "text/plain").lowercased().hasPrefix("text/plain") }) {
                return part(plain.0, plain.1, depth: depth + 1)
            }
            for p in decoded {
                let t = part(p.0, p.1, depth: depth + 1)
                if !t.isEmpty { return t }
            }
            return ""
        }
        guard type.hasPrefix("text/") else { return "" }
        let cte = (h["content-transfer-encoding"] ?? "").lowercased()
        let charset = parameter("charset", in: h["content-type"] ?? "") ?? "utf-8"
        let bytes: Data? = cte.contains("base64") ? Data(base64Encoded: padded(body.filter { !$0.isWhitespace }))
            : cte.contains("quoted-printable") ? quotedPrintable(body) : body.data(using: .utf8)
        let text = bytes.flatMap { string($0, charset: charset) } ?? body
        return type.hasPrefix("text/html") ? stripHTML(text) : text
    }

    static func split(_ raw: String) -> (String, String) {
        for sep in ["\r\n\r\n", "\n\n"] {
            if let r = raw.range(of: sep) { return (String(raw[..<r.lowerBound]), String(raw[r.upperBound...])) }
        }
        return (raw, "")
    }

    static func parameter(_ name: String, in value: String) -> String? {
        guard let r = value.range(of: #"\#(name)\s*=\s*("[^"]*"|[^;\s]+)"#, options: [.regularExpression, .caseInsensitive])
        else { return nil }
        let v = value[r].split(separator: "=", maxSplits: 1).last.map(String.init) ?? ""
        return v.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
    }

    static func quotedPrintable(_ s: String) -> Data? {
        var out = Data()
        let bytes = Array(s.replacingOccurrences(of: "=\r\n", with: "").replacingOccurrences(of: "=\n", with: "").utf8)
        var i = 0
        while i < bytes.count {
            if bytes[i] == UInt8(ascii: "="), i + 2 < bytes.count,
               let v = UInt8(String(bytes: bytes[(i + 1)...(i + 2)], encoding: .ascii) ?? "", radix: 16) {
                out.append(v)
                i += 3
            } else {
                out.append(bytes[i])
                i += 1
            }
        }
        return out
    }

    static func stripHTML(_ html: String) -> String {
        html.replacingOccurrences(of: #"(?is)<(script|style)[^>]*>.*?</\1>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)<br\s*/?>|</p>|</div>|</tr>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\n\s*\n+"#, with: "\n", options: .regularExpression)
    }

    private static func padded(_ b64: String) -> String {
        let r = b64.count % 4
        return r == 0 ? b64 : b64 + String(repeating: "=", count: 4 - r)
    }

    static func string(_ data: Data, charset: String) -> String? {
        let cf = CFStringConvertIANACharSetNameToEncoding(charset.trimmingCharacters(in: .whitespaces) as CFString)
        let enc = cf == kCFStringEncodingInvalidId ? String.Encoding.utf8
            : String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
        return String(data: data, encoding: enc) ?? String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
    }
}
