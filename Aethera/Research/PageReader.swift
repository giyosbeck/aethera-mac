import Foundation
import PDFKit

/// Reads one web page for research: plain HTTP (no browser, no cookies), size and time limits, never a private
/// address (a search result pointing at 192.168.1.1 must not reach the owner's router), HTML or PDF → plain text.
enum PageReader {
    struct Page: Sendable {
        let url: URL
        let title: String
        let text: String
        /// Links on the page (HTML only) — research follows the official site's own FAQ / about / pricing pages.
        var links: [PageText.Link] = []
    }

    static let maxBytes = 3_000_000
    static let maxChars = 24_000

    static func read(_ url: URL) async -> Page? {
        guard isPublic(url), let host = url.host, await resolvesPublic(host) else { return nil }
        var req = URLRequest(url: url)
        req.setValue(WebSearch.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml,application/pdf,text/plain;q=0.9,*/*;q=0.5", forHTTPHeaderField: "Accept")
        req.setValue("ru,en;q=0.8,uz;q=0.7", forHTTPHeaderField: "Accept-Language")
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20  // a page trickling one byte at a time can't hold the job
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        guard let (stream, resp) = try? await session.bytes(for: req, delegate: RedirectGuard()),
              let http = resp as? HTTPURLResponse, http.statusCode == 200 else { return nil }
        var data = Data()
        do {
            for try await byte in stream {
                data.append(byte)
                if data.count >= maxBytes || Task.isCancelled { break }
            }
        } catch { return nil }
        guard !Task.isCancelled else { return nil }
        let type = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let final = http.url ?? url
        if type.contains("pdf") || final.pathExtension.lowercased() == "pdf" {
            guard let doc = PDFDocument(data: data), let text = doc.string, !text.isEmpty else { return nil }
            return Page(url: final, title: doc.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String
                        ?? final.lastPathComponent, text: String(PageText.collapse(text).prefix(maxChars)))
        }
        guard type.isEmpty || type.contains("html") || type.contains("text/plain") else { return nil }
        let html = PageText.decode(data, contentType: type)
        if type.contains("text/plain") {
            return Page(url: final, title: final.host ?? "", text: String(PageText.collapse(html).prefix(maxChars)))
        }
        let extracted = PageText.extract(html)
        guard extracted.text.count >= 200 else { return nil }
        return Page(url: final, title: extracted.title.isEmpty ? (final.host ?? "") : extracted.title,
                    text: String(extracted.text.prefix(maxChars)), links: PageText.links(html, base: final))
    }

    /// http(s) to a normal public host name or dotted-quad address: no localhost, .local, private or link-local
    /// addresses, and no numeric spellings like 2130706433 or 0x7f.1 (they also mean 127.0.0.1).
    nonisolated static func isPublic(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              var host = url.host?.lowercased(), !host.isEmpty else { return false }
        while host.hasSuffix(".") { host.removeLast() }
        if host == "localhost" || host.isEmpty
            || [".local", ".localhost", ".internal", ".lan", ".home", ".arpa"].contains(where: { host.hasSuffix($0) }) {
            return false
        }
        if host.contains(":") || host.contains("[") { return false }  // IPv6 literal — never needed for research
        guard host.range(of: #"^[0-9a-fx.]+$"#, options: .regularExpression) != nil, host.contains(where: \.isNumber) else {
            return true  // a name; where it points is checked by `resolvesPublic`
        }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4, parts.allSatisfy({ $0.range(of: #"^(0|[1-9]\d{0,2})$"#, options: .regularExpression) != nil }),
              let octets = Optional(parts.compactMap { Int($0) }), octets.count == 4, octets.allSatisfy({ $0 <= 255 })
        else { return false }
        return isPublicIPv4(octets[0], octets[1])
    }

    nonisolated static func isPublicIPv4(_ a: Int, _ b: Int) -> Bool {
        switch (a, b) {
        case (10, _), (127, _), (0, _), (169, 254), (192, 168): return false
        case (172, 16...31), (100, 64...127): return false
        case (224..., _): return false  // multicast and reserved
        default: return true
        }
    }

    /// Every address the name resolves to is public (a domain can point at 192.168.1.1 too).
    nonisolated static func resolvesPublic(_ host: String) async -> Bool {
        await Task.detached(priority: .utility) { () -> Bool in
            var hints = addrinfo()
            hints.ai_socktype = SOCK_STREAM
            var res: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(host, nil, &hints, &res) == 0, let first = res else { return false }
            defer { freeaddrinfo(first) }
            var node: UnsafeMutablePointer<addrinfo>? = first
            var any = false
            while let ai = node {
                if ai.pointee.ai_family == AF_INET, let sa = ai.pointee.ai_addr {
                    let v = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
                    guard isPublicIPv4(Int(v >> 24), Int((v >> 16) & 0xff)) else { return false }
                    any = true
                } else if ai.pointee.ai_family == AF_INET6, let sa = ai.pointee.ai_addr {
                    let bytes = sa.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { p in
                        withUnsafeBytes(of: p.pointee.sin6_addr) { Array($0) }
                    }
                    guard isPublicIPv6(bytes) else { return false }
                    any = true
                }
                node = ai.pointee.ai_next
            }
            return any
        }.value
    }

    nonisolated static func isPublicIPv6(_ b: [UInt8]) -> Bool {
        guard b.count == 16 else { return false }
        if b.allSatisfy({ $0 == 0 }) || (b[0..<15].allSatisfy({ $0 == 0 }) && b[15] == 1) { return false }  // :: and ::1
        if b[0] & 0xfe == 0xfc { return false }                     // fc00::/7 unique local
        if b[0] == 0xfe && b[1] & 0xc0 == 0x80 { return false }    // fe80::/10 link-local
        if b[0] == 0xff { return false }                            // multicast
        if b[0..<10].allSatisfy({ $0 == 0 }) && b[10] == 0xff && b[11] == 0xff {
            return isPublicIPv4(Int(b[12]), Int(b[13]))             // ::ffff:a.b.c.d
        }
        return true
    }

    /// Redirects are checked like the first address (a public page may redirect to a private one).
    private final class RedirectGuard: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            guard let url = request.url, PageReader.isPublic(url), let host = url.host,
                  await PageReader.resolvesPublic(host) else { return nil }
            return request
        }
    }
}

/// HTML → readable text (pure, tested). Regex-level, not a full parser: enough to give the model the words of a page
/// without menus, scripts and cookie banners.
enum PageText {
    struct Link: Sendable, Equatable {
        let text: String
        let url: URL
    }

    /// Page bytes as text in the page's own charset (windows-1251 Russian sites are common), UTF-8 otherwise.
    nonisolated static func decode(_ data: Data, contentType: String) -> String {
        let head = String(decoding: data.prefix(4096), as: UTF8.self).lowercased()
        let name = contentType.firstMatch(of: #/charset=["']?([\w-]+)/#).map { String($0.output.1) }
            ?? head.firstMatch(of: #/<meta[^>]+charset=["']?([\w-]+)/#).map { String($0.output.1) }
        if let name, !["utf-8", "utf8"].contains(name.lowercased()) {
            let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            if cf != kCFStringEncodingInvalidId,
               let text = String(data: data, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))) {
                return text
            }
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// Links to other pages of the same site (fragments, files and mail links out), first occurrence kept.
    nonisolated static func links(_ html: String, base: URL) -> [Link] {
        let host = base.host?.lowercased() ?? ""
        let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        var seen = Set<String>()
        var out: [Link] = []
        for m in html.matches(of: #/(?is)<a\b[^>]*href\s*=\s*["']([^"'#]+)["'][^>]*>(.*?)</a>/#) {
            guard let url = URL(string: entities(String(m.output.1)), relativeTo: base)?.absoluteURL,
                  url.scheme == "https" || url.scheme == "http",
                  let h = url.host?.lowercased(), h == host || h == bare || h.hasSuffix("." + bare),
                  !["pdf", "jpg", "jpeg", "png", "zip", "doc", "docx", "xls", "xlsx", "mp4"].contains(url.pathExtension.lowercased())
            else { continue }
            var c = URLComponents(url: url, resolvingAgainstBaseURL: false)
            c?.fragment = nil
            guard let clean = c?.url, clean != base, !seen.contains(clean.absoluteString) else { continue }
            seen.insert(clean.absoluteString)
            out.append(Link(text: plain(String(m.output.2)), url: clean))
        }
        return out
    }

    nonisolated static func extract(_ html: String) -> (title: String, text: String) {
        let title = html.firstMatch(of: #/(?is)<title[^>]*>(.*?)</title>/#).map { plain(String($0.output.1)) } ?? ""
        var h = html
        for tag in ["script", "style", "noscript", "svg", "template", "iframe", "head"] {
            h = h.replacingOccurrences(of: "(?is)<\(tag)\\b.*?</\(tag)\\s*>", with: " ", options: .regularExpression)
        }
        h = h.replacingOccurrences(of: "(?s)<!--.*?-->", with: " ", options: .regularExpression)
        // The page's own content when it says where it is; else the whole body.
        for tag in ["article", "main"] {
            if let r = h.range(of: "(?is)<\(tag)\\b[^>]*>.*</\(tag)\\s*>", options: .regularExpression),
               collapse(strip(String(h[r]))).count >= 400 {
                h = String(h[r])
                break
            }
        }
        for tag in ["nav", "footer", "header", "aside", "form", "button", "select"] {
            h = h.replacingOccurrences(of: "(?is)<\(tag)\\b.*?</\(tag)\\s*>", with: " ", options: .regularExpression)
        }
        return (title, collapse(strip(h)))
    }

    /// Tags out: block tags become line breaks so sentences don't run into each other.
    nonisolated static func strip(_ html: String) -> String {
        var h = html.replacingOccurrences(
            of: "(?i)<(br|/p|/div|/li|/h[1-6]|/tr|/section|/table|/ul|/ol|/blockquote|p|li|h[1-6]|tr)\\b[^>]*>",
            with: "\n", options: .regularExpression)
        h = h.replacingOccurrences(of: "(?i)</t[dh]\\s*>", with: " | ", options: .regularExpression)
        h = h.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        return entities(h)
    }

    /// One-line text from an HTML fragment (titles, snippets).
    nonisolated static func plain(_ fragment: String) -> String {
        entities(fragment.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression))
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated static func entities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = s
        for (k, v) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"),
                       ("&laquo;", "«"), ("&raquo;", "»"), ("&mdash;", "—"), ("&ndash;", "–"), ("&hellip;", "…"),
                       ("&rsquo;", "’"), ("&lsquo;", "‘"), ("&ldquo;", "“"), ("&rdquo;", "”")] {
            out = out.replacingOccurrences(of: k, with: v)
        }
        out = out.replacing(#/&#(x?)([0-9a-fA-F]+);/#) { m in
            let n = UInt32(m.output.2, radix: m.output.1.isEmpty ? 10 : 16)
            return n.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? ""
        }
        return out.replacingOccurrences(of: "&amp;", with: "&")
    }

    /// Whitespace collapsed, empty and repeated lines (menus, "Share", "Read more") dropped.
    nonisolated static func collapse(_ text: String) -> String {
        var seen = Set<String>()
        var lines: [String] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.replacingOccurrences(of: "[ \\t\\u{00A0}]+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            guard line.count >= 3, !seen.contains(line) else { continue }
            if line.count < 40 { seen.insert(line) }  // short lines repeat as navigation; long ones are content
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }
}
